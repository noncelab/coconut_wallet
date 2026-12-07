import Foundation
import YubiKit

private enum CTAPCommand: UInt8 {
  case makeCredential = 0x01, getAssertion = 0x02, getInfo = 0x04

  var optionalMap: UInt64? {
    switch self {
    case .makeCredential: return 3 // attStmt
    case .getInfo: return 4 // options
    case .getAssertion: return nil
    }
  }
}

// SDK 1.4.0 adds CBOR null to getInfo and requires two optional response maps.
// Normalize those fields at the card boundary. YubiKit handles SELECT, keepalive and ISO continuations.
actor YubikeyCTAPConnection: SmartCardConnection {
  private let card: any SmartCardConnection
  private var pendingCommand: CTAPCommand?
  private var fragments = Data()
  private static let sdkGetInfo = Data([0x80, 0x10, 0x80, 0, 2, 4, 0xf6])
  private static let getInfo = Data([0x80, 0x10, 0x80, 0, 1, 4])

  init(_ card: any SmartCardConnection) { self.card = card }
  init() async throws(SmartCardConnectionError) { throw .unsupported }
  static func makeConnection() async throws(SmartCardConnectionError) -> Self { throw .unsupported }
  func close(error: Error?) async { await card.close(error: error) }
  func waitUntilClosed() async -> Error? { await card.waitUntilClosed() }

  func send(data: Data) async throws(SmartCardConnectionError) -> Data {
    let request = data == Self.sdkGetInfo ? Self.getInfo : data
    if request.starts(with: [0x80, 0x10, 0x80, 0]), let length = request.dropFirst(4).first {
      // NFCCTAP_MSG carries the CTAP command after its short or extended Lc.
      let commandByte = request.dropFirst(length == 0 ? 7 : 5).first
      pendingCommand = commandByte.flatMap(CTAPCommand.init(rawValue:))
      fragments.removeAll()
    }
    let response = try await card.send(data: request)
    guard let command = pendingCommand else { return response }
    guard response.count >= 2, response.count - 2 <= 65_536 - fragments.count else { throw .malformedData() }
    let sw = response.suffix(2)
    fragments.append(contentsOf: response.dropLast(2))
    // Let the SDK request the remaining APDU bytes. Return the full CBOR at the final status.
    if sw.first == 0x61 { return Data(sw) }
    let payload = fragments
    fragments = Data()
    if sw.elementsEqual([0x91, 0]) { return payload + sw }
    pendingCommand = nil
    guard sw.elementsEqual([0x90, 0]), payload.first == 0 else { return payload + sw }
    var fields = CTAPResponseFields(Data(payload.dropFirst()))
    return try Data([0]) + fields.validated(for: command) + sw
  }
}

// Inspect definite-length CTAP CBOR before YubiKit decodes it.
private struct CTAPResponseFields {
  // Scalar unsigned fields in authenticatorGetInfo, in wire order.
  private static let unsignedInfoFields: Set<UInt64> = [
    0x05, 0x07, 0x08, 0x0b, 0x0d, 0x0e, 0x0f, 0x10, 0x11, 0x12, 0x14, 0x17, 0x1d,
  ]
  private let bytes: Data
  private var offset = 0

  init(_ bytes: Data) { self.bytes = bytes }

  mutating func validated(for command: CTAPCommand) throws(SmartCardConnectionError) -> Data {
    let optionalKey = command.optionalMap
    let (type, count) = try head()
    guard type == 5, count <= UInt64((bytes.count - offset) / 2) else { throw .malformedData() }
    let start = offset
    var insert = bytes.count
    var keys = Set<Item>()
    for _ in 0..<count {
      let field = offset
      let key = try read(depth: 0)
      guard keys.insert(key).inserted else { throw .malformedData() }
      let label = key.unsigned
      if let optionalKey, (label ?? .max) > optionalKey, insert == bytes.count { insert = field }
      if command == .getInfo, let label, Self.unsignedInfoFields.contains(label) {
        let (type, value) = try head()
        guard type == 0, value <= UInt64(Int64.max) else { throw .malformedData() }
      } else {
        _ = try read(depth: 0)
      }
    }
    guard offset == bytes.count else { throw .malformedData() }
    guard let optionalKey, !keys.contains(.scalar(0, optionalKey)) else { return bytes }
    // Preserve the integer-key ordering even at the CBOR map-header width boundary.
    let n = count + 1
    var result: Data
    if n < 24 { result = Data([0xa0 | UInt8(n)]) }
    else if n <= 255 { result = Data([0xb8, UInt8(n)]) }
    else { result = Data([0xb9, UInt8(n >> 8), UInt8(truncatingIfNeeded: n)]) }
    result.append(bytes[start..<insert])
    result.append(contentsOf: [UInt8(optionalKey), 0xa0])
    result.append(bytes[insert...])
    return result
  }

  private mutating func head() throws(SmartCardConnectionError) -> (UInt8, UInt64) {
    guard offset < bytes.count else { throw .malformedData() }
    let byte = bytes[offset]
    offset += 1
    let info = byte & 31
    if info < 24 { return (byte >> 5, UInt64(info)) }
    guard info <= 27 else { throw .malformedData() }
    let width = 1 << Int(info - 24)
    guard width <= bytes.count - offset else { throw .malformedData() }
    var number: UInt64 = 0
    for byte in bytes[offset..<(offset + width)] { number = (number << 8) | UInt64(byte) }
    offset += width
    return (byte >> 5, number)
  }

  // Compare CBOR keys by value before YubiKit turns maps into dictionaries and loses duplicates.
  private enum Item: Hashable {
    case scalar(UInt8, UInt64), string(UInt8, Data), array([Item]), map([Item: Item])

    var unsigned: UInt64? {
      if case .scalar(0, let number) = self { return number }
      return nil
    }
  }

  private mutating func read(depth: Int) throws(SmartCardConnectionError) -> Item {
    guard depth <= 16 else { throw .malformedData() }
    let (type, value) = try head()
    switch type {
    case 0, 1: return .scalar(type, value)
    case 2, 3:
      guard value <= UInt64(bytes.count - offset) else { throw .malformedData() }
      let start = offset
      offset += Int(value)
      return .string(type, bytes[start..<offset])
    case 4:
      guard value <= UInt64(bytes.count - offset) else { throw .malformedData() }
      var items = [Item]()
      for _ in 0..<value { items.append(try read(depth: depth + 1)) }
      return .array(items)
    case 5:
      guard value <= UInt64((bytes.count - offset) / 2) else { throw .malformedData() }
      var entries = [Item: Item]()
      for _ in 0..<value {
        let key = try read(depth: depth + 1)
        guard entries[key] == nil else { throw .malformedData() }
        entries[key] = try read(depth: depth + 1)
      }
      return .map(entries)
    case 7 where (20...22).contains(value): return .scalar(type, value)
    default: throw .malformedData()
    }
  }
}

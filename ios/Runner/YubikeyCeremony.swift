import Foundation
import YubiKit

struct YubikeyCeremony {
  struct Registration {
    let rpName: String
    let userId: Data
    let userName: String
    let confirmHash: Data
    let exclude: [Data]
  }

  enum Command {
    case register(Registration)
    case authenticate([YubikeyCredential])
  }

  let id: String
  let timeout: Duration
  let alertWaiting: String
  let alertReading: String
  let alertDone: String
  let alertFailed: String
  let clientDataHash: Data
  let command: Command

  init(method: String, arguments: [String: Any]) throws {
    func text(_ value: Any?) throws -> String {
      guard let value = value as? String, !value.isEmpty else { throw YubikeyFailure.invalidArgument }
      return value
    }
    func bytes(_ value: Any?, _ sizes: ClosedRange<Int>) throws -> Data {
      guard let value = value as? String, let data = Data(base64Encoded: value),
            sizes.contains(data.count), data.base64EncodedString() == value
      else { throw YubikeyFailure.invalidArgument }
      return data
    }

    id = try text(arguments["requestId"])
    let milliseconds = arguments["timeoutMs"] ?? 60_000
    guard arguments["rpId"] == nil || arguments["rpId"] as? String == YubikeyVerifier.rpId,
          let number = milliseconds as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
          let timeoutMs = milliseconds as? Int, timeoutMs > 0,
          let alerts = arguments["ios"] as? [String: String]
    else { throw YubikeyFailure.invalidArgument }
    timeout = .milliseconds(timeoutMs)
    alertWaiting = try text(alerts["alertWaiting"])
    alertReading = try text(alerts["alertReading"])
    alertDone = try text(alerts["alertDone"])
    alertFailed = try text(alerts["alertFailed"])
    clientDataHash = try bytes(arguments["clientDataHash"], 32...32)
    switch method {
    case "register":
      guard let ids = arguments["excludeCredentialIds"] as? [String] else { throw YubikeyFailure.invalidArgument }
      let exclude = try ids.map { try bytes($0, 1...1023) }
      let confirmHash = try bytes(arguments["confirmClientDataHash"], 32...32)
      guard Set(exclude).count == exclude.count, confirmHash != clientDataHash else {
        throw YubikeyFailure.invalidArgument
      }
      command = .register(Registration(rpName: try text(arguments["rpName"]),
                                       userId: try bytes(arguments["userId"], 16...16),
                                       userName: try text(arguments["userName"]),
                                       confirmHash: confirmHash, exclude: exclude))
    case "authenticate":
      guard let entries = arguments["allow"] as? [[String: String]], !entries.isEmpty else {
        throw YubikeyFailure.invalidArgument
      }
      let keys = try entries.map {
        let id = try bytes($0["credentialId"], 1...1023)
        let cose = try bytes($0["publicKeyCose"], YubikeyCredential.coseLength...YubikeyCredential.coseLength)
        guard let key = try? YubikeyCredential(id: id, cose: cose) else { throw YubikeyFailure.invalidArgument }
        return key
      }
      guard Set(keys.map(\.id)).count == keys.count else { throw YubikeyFailure.invalidArgument }
      command = .authenticate(keys)
    default: throw YubikeyFailure.invalidArgument
    }
  }

  /// FIDO SELECT·getInfo가 이 상태로 거절되면 그 연결로 FIDO를 쓸 수 없는 키예요(계약 11/18 밤, Android와 같은 목록).
  /// 6A81은 SDK의 상태 이름에 없어서 원래 값으로 비교해요. 그 밖의 상태는 INVALID_RESPONSE예요.
  static let noFidoStatus: Set<UInt16> = [0x6A81, 0x6A82, 0x6D00, 0x6E00]

  @MainActor
  func perform(on reader: YubikeyReader, check: () throws -> Void,
               onTouch: (@escaping @Sendable () async -> Void) -> Void) async throws -> [String: Any] {
    let connection = reader.card
    let registering: Bool
    switch command {
    case .register: registering = true
    case .authenticate: registering = false
    }
    if reader.transport == .usb {
      let management = try await Management.Session.makeSession(connection: connection)
      let version = await management.version
      try check()
      guard version.major > 5 || (version.major == 5 && version.minor >= 8) else {
        throw YubikeyFailure.unsupported("noFido2")
      }
    }

    // FIDO를 쓸 수 없는 키는 전송 방식·등록·인증과 관계없이 noFido2(계약 해석 확정, Android와 같은 판정).
    let nonFido = YubikeyFailure.unsupported("noFido2")
    let session: CTAP2.Session
    let info: CTAP2.GetInfo.Response
    do {
      session = try await CTAP2.Session.makeSession(connection: YubikeyCTAPConnection(connection))
      try check()
      info = try await session.getInfo()
    } catch let error as CTAP2.SessionError {
      switch error {
      case .connectionError, .timeout: throw error
      case .failedResponse(let response, _) where Self.noFidoStatus.contains(response.responseStatus.rawStatus):
        // FIDO SELECT or getInfo refused: no FIDO2 applet, or no CTAP2 instruction on a U2F-only card.
        throw nonFido
      case .featureNotSupported, .ctapError(.invalidCommand, _):
        throw nonFido
      default: throw YubikeyFailure.invalidResponse
      }
    }
    try check()
    let versions = info.versions.map(Self.versionString)
    guard versions.contains(where: { $0.hasPrefix("FIDO_2_") }) else { throw nonFido }

    func read<R>(_ stream: CTAP2.StatusStream<R>) async throws -> R {
      for try await status in stream {
        try check()
        switch status {
        case .processing: continue
        case .waitingForUser(let cancel): onTouch(cancel)
        case .finished(let response): return response
        }
      }
      throw YubikeyFailure.invalidResponse
    }

    func assertion(_ ids: [Data], hash: Data, up: Bool) async throws -> CTAP2.GetAssertion.Response {
      try check()
      let parameters = CTAP2.GetAssertion.Parameters(rpId: YubikeyVerifier.rpId, clientDataHash: hash,
                                                    allowList: ids.map { .init(id: $0) }, up: up)
      let response: CTAP2.GetAssertion.Response
      do {
        response = try await read(await session.getAssertion(parameters: parameters))
      } catch CTAP2.SessionError.ctapError(let status, _) where registering && !up &&
          (status == .unsupportedOption || status == .invalidOption) {
        // The exclude probe and the post-registration proof both require silent assertions.
        throw YubikeyFailure.unsupported("confirmFailed")
      }
      if let descriptor = response.credential {
        guard descriptor.type == "public-key", ids.contains(descriptor.id) else { throw YubikeyFailure.invalidResponse }
      } else if ids.count != 1 {
        throw YubikeyFailure.invalidResponse
      }
      return response
    }

    let limits = YubikeyListLimits(info)
    func split(_ group: [Data]) -> [[Data]] {
      let middle = group.count / 2
      return [Array(group[..<middle]), Array(group[middle...])]
    }

    // An actual 0x39 can be stricter than getInfo. Split only that group, in input order.
    func search<R>(_ groups: [[Data]], attempt: ([Data]) async throws -> R) async throws -> R? {
      var pending = Array(groups.reversed())
      var accepted = false
      while let group = pending.popLast() {
        try check()
        do {
          return try await attempt(group)
        } catch CTAP2.SessionError.ctapError(.noCredentials, _) {
          accepted = true
        } catch CTAP2.SessionError.ctapError(.requestTooLarge, _) {
          if group.count > 1 { pending.append(contentsOf: split(group).reversed()) }
        }
      }
      guard accepted else { throw YubikeyFailure.listLimit }
      return nil
    }

    func probe(_ group: [Data]) async throws -> Data {
      // The silent assertion selects an ID only. Authentication still requires a verified proof.
      let response = try await assertion(group, hash: Data(repeating: 0, count: 32), up: false)
      return response.credential?.id ?? group[0] // assertion permits omission only for a singleton.
    }

    func prove(_ keys: [YubikeyCredential], hash: Data, up: Bool) async throws -> [String: Any] {
      let response = try await assertion(keys.map(\.id), hash: hash, up: up)
      let key = try YubikeyVerifier.assertion(response.authenticatorData, credentialId: response.credential?.id,
                                              signature: response.signature, clientDataHash: hash,
                                              allow: keys, requirePresence: up)
      return ["credentialId": key.id.base64EncodedString(), "signCount": Int64(response.authenticatorData.signCount)]
    }

    switch command {
    case .authenticate(let keys):
      var groups = try limits.groups(keys.map(\.id), requestSize: YubikeyListLimits.assertionSize)
      if groups.count == 1, let group = groups.first {
        let ids = Set(group)
        do { return try await prove(keys.filter { ids.contains($0.id) }, hash: clientDataHash, up: true) }
        catch CTAP2.SessionError.ctapError(.requestTooLarge, _) {
          guard group.count > 1 else { throw YubikeyFailure.listLimit }
          groups = split(group)
        }
      }
      let keysById = Dictionary(uniqueKeysWithValues: keys.map { ($0.id, $0) })
      guard let result = try await search(groups, attempt: { group in
        let id = try await probe(group)
        guard let key = keysById[id] else { throw YubikeyFailure.invalidResponse }
        return try await prove([key], hash: clientDataHash, up: true)
      }) else { throw YubikeyFailure.noMatchingCredential }
      return result
    case .register(let request):
      let options = info.options
      try YubikeyVerifier.checkSupport(versions: versions, clientPin: options.clientPin, uv: options.userVerification,
                                       alwaysUv: options.alwaysUV, makeCredUvNotRqd: options.makeCredUVNotRequired)
      let groups = try limits.groups(request.exclude, requestSize: YubikeyListLimits.makeSize(request))
      var exclude = groups.first ?? []
      if groups.count > 1 || exclude.count > 1 {
        // Resolve a multi-ID exclude list before the single, state-changing makeCredential.
        exclude = try await search(groups, attempt: probe).map { [$0] } ?? []
      }
      try check()
      let parameters = CTAP2.MakeCredential.Parameters(
        clientDataHash: clientDataHash, rp: .init(id: YubikeyVerifier.rpId, name: request.rpName),
        user: .init(id: request.userId, name: request.userName, displayName: request.userName),
        pubKeyCredParams: [.es256], excludeList: exclude.isEmpty ? nil : exclude.map { .init(id: $0) }, rk: false)
      let response: CTAP2.MakeCredential.Response
      do {
        response = try await read(await session.makeCredential(parameters: parameters))
      } catch CTAP2.SessionError.ctapError(.credentialExcluded, _) { throw YubikeyFailure.alreadyRegistered }
      let key = try YubikeyVerifier.registration(response.authenticatorData, excluding: request.exclude)
      _ = try limits.groups([key.id], requestSize: YubikeyListLimits.assertionSize)
      var result = try await prove([key], hash: request.confirmHash, up: false)
      result["publicKeyCose"] = key.cose.base64EncodedString()
      return result
    }
  }

  private static func versionString(_ version: CTAP2.GetInfo.AuthenticatorVersion) -> String {
    switch version {
    case .u2fV2: return "U2F_V2"
    case .fido2_0: return "FIDO_2_0"
    case .fido2_1Pre: return "FIDO_2_1_PRE"
    case .fido2_1: return "FIDO_2_1"
    case .unknown(let value): return value
    }
  }
}

// YubiKit keeps its CBOR encoder internal. Count the actual command byte and definite-length
// CBOR fields it encodes, including the array header when a list grows past 23 descriptors.
struct YubikeyListLimits {
  let count: Int
  let idLength: Int
  let messageSize: Int

  init(_ info: CTAP2.GetInfo.Response) {
    count = Int(clamping: info.maxCredentialCountInList ?? 1)
    idLength = Int(clamping: info.maxCredentialIdLength ?? 1023)
    messageSize = Int(clamping: info.maxMsgSize)
  }

  private static func header(_ n: Int) -> Int {
    switch n {
    case 0..<24: return 1
    case 24...255: return 2
    case 256...65535: return 3
    case 65536...Int(UInt32.max): return 5
    default: return 9
    }
  }
  private static func bytes(_ n: Int) -> Int { header(n) + n }
  private static func text(_ s: String) -> Int { bytes(s.utf8.count) }

  // The size before adding the optional allowList/excludeList key and array.
  static let assertionSize = 2 + 3 + text(YubikeyVerifier.rpId) + bytes(32) + 1 + text("up") + 1
  static func makeSize(_ request: YubikeyCeremony.Registration) -> Int {
    let rp = 1 + text("id") + text(YubikeyVerifier.rpId) + text("name") + text(request.rpName)
    let user = 1 + text("id") + bytes(request.userId.count) + text("name") + text("displayName") + 2 * text(request.userName)
    let algorithms = 2 + text("alg") + 1 + text("type") + text("public-key")
    return 2 + 4 + bytes(32) + rp + user + algorithms
  }

  private static func descriptorSize(_ id: Data) -> Int {
    1 + text("id") + bytes(id.count) + text("type") + text("public-key")
  }

  private func fits(_ id: Data, requestSize: Int) -> Bool {
    count > 0 && id.count <= idLength && requestSize + 2 + Self.descriptorSize(id) <= messageSize
  }

  func groups(_ ids: [Data], requestSize: Int) throws -> [[Data]] {
    guard requestSize <= messageSize else { throw YubikeyFailure.listLimit }
    guard !ids.isEmpty else { return [] }
    let commandSize = max(requestSize, Self.assertionSize)
    let sendable = ids.filter { fits($0, requestSize: commandSize) }
    guard !sendable.isEmpty else { throw YubikeyFailure.listLimit }
    var groups = [[Data]]()
    var group = [Data]()
    var descriptors = 0
    let base = commandSize + 1
    for id in sendable {
      let size = Self.descriptorSize(id)
      if !group.isEmpty && (group.count == count || base + Self.header(group.count + 1) + descriptors + size > messageSize) {
        groups.append(group)
        group = []
        descriptors = 0
      }
      group.append(id)
      descriptors += size
    }
    if !group.isEmpty { groups.append(group) }
    return groups
  }
}

import CoreNFC
import CryptoKit
import Flutter
import XCTest
@_spi(YubiInternal) import YubiKit
@testable import Runner

private struct Vectors: Decodable {
  let userId, credentialId, otherId, publicKeyCose, otherPublicKeyCose: Data
  let createHash, confirmHash, authHash, registerAuthData, confirmAuthData, authData: Data
  let confirmSignature, authSignature, maxCountResponse: Data
  let getInfoRequest, getInfoResponse, makeRequest, makeResponse: Data
  let noFido2Info, alwaysUvInfo, uvRequiredInfo, uvExemptInfo: Data
  let confirmRequest, confirmResponse, authRequest, authResponse: Data
  struct GetInfoCheck: Decodable {
    let name, register: String
    let getInfo: Data
  }
  let getInfoChecks: [GetInfoCheck]

  static func load() throws -> Self {
    let url = try XCTUnwrap(Bundle(for: YubikeyTests.self).url(forResource: "ctap2-es256", withExtension: "json"))
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
  }

  func info(_ limits: [UInt8: UInt16]) -> Data {
    var data = getInfoResponse
    data[1] += UInt8(limits.count)
    for (key, value) in limits.sorted(by: { $0.key < $1.key }) {
      data.append(key)
      if value < 24 { data.append(UInt8(value)) }
      else if value <= 255 { data.append(contentsOf: [0x18, UInt8(value)]) }
      else { data.append(contentsOf: [0x19, UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]) }
    }
    return data
  }

  var fullListInfo: Data { info([7: 2]) }

  var arguments: [String: Any] {
    ["requestId": "A", "rpId": "coconut.onl", "timeoutMs": 10_000,
     "rpName": "Coconut Wallet", "userId": userId.base64EncodedString(), "userName": "Coconut",
     "clientDataHash": createHash.base64EncodedString(), "confirmClientDataHash": confirmHash.base64EncodedString(),
     "excludeCredentialIds": [otherId.base64EncodedString()],
     "ios": ["alertWaiting": "Wait", "alertReading": "Reading", "alertDone": "Done", "alertFailed": "Failed"]]
  }

  var authentication: [String: Any] {
    var args = arguments
    args["clientDataHash"] = authHash.base64EncodedString()
    args["allow"] = [
      ["credentialId": otherId.base64EncodedString(), "publicKeyCose": otherPublicKeyCose.base64EncodedString()],
      ["credentialId": credentialId.base64EncodedString(), "publicKeyCose": publicKeyCose.base64EncodedString()],
    ]
    return args
  }
}

private actor FixtureCard: SmartCardConnection {
  private var replies = [Data]()
  private var framedCommand: UInt8?
  private var frames = [Data]()
  private(set) var commands = [Data]()
  private(set) var closed = false
  private(set) var closingMessage: String?
  var keepalive: UInt8?
  private var firmware = "5.8.0"
  private(set) var managementSelects = 0
  private var fidoSelectStatus = Data([0x90, 0])
  private var commandStatus: Data?
  private(set) var fidoSelects = 0

  func setFirmware(_ version: String) { firmware = version }
  func disableFido(_ status: UInt16 = 0x6A82) { fidoSelectStatus = Data([UInt8(status >> 8), UInt8(status & 0xff)]) }
  func refuseCommands(_ status: UInt16) { commandStatus = Data([UInt8(status >> 8), UInt8(status & 0xff)]) }
  func setKeepalive(_ code: UInt8) { keepalive = code }
  func setFrames(_ frames: [Data], for command: UInt8) {
    self.frames = frames
    framedCommand = command
  }
  private var closeListener: CheckedContinuation<Error?, Never>?
  private var beforeClose: (() async -> Void)?
  private var beforeSend: (() async -> Void)?

  init() {}
  init(_ replies: [Data], beforeSend: (() async -> Void)? = nil, beforeClose: (() async -> Void)? = nil) {
    self.replies = replies
    self.beforeSend = beforeSend
    self.beforeClose = beforeClose
  }
  static func makeConnection() async throws(SmartCardConnectionError) -> Self { Self() }

  func send(data: Data) async throws(SmartCardConnectionError) -> Data {
    guard !closed else { throw .connectionLost }
    if data.starts(with: [0x00, 0xa4]) {
      if data.dropFirst(5).starts(with: [0xa0, 0, 0, 5, 0x27, 0x47, 0x11, 0x17]) {
        managementSelects += 1
        return Data(firmware.utf8) + Data([0x90, 0])
      }
      if data.dropFirst(5).starts(with: [0xa0, 0, 0, 6, 0x47, 0x2f, 0, 1]) {
        fidoSelects += 1
        return fidoSelectStatus
      }
      return Data([0x90, 0])
    }
    let isContinuation = data.starts(with: [0, 0xc0]) || data.starts(with: [0x80, 0x11])
    if isContinuation, !frames.isEmpty, commands.last?.first == framedCommand { return frames.removeFirst() }
    if data.starts(with: [0x80, 0x11]), !replies.isEmpty { return replies.removeFirst() + Data([0x90, 0x00]) }
    guard data.starts(with: [0x80, 0x10]), data.count >= 5 else {
      throw .malformedData()
    }
    let command = Data(data.dropFirst(data[4] == 0 ? 7 : 5))
    commands.append(command)
    if let commandStatus { return commandStatus }
    if !frames.isEmpty, command.first == framedCommand {
      if framedCommand == 4 && command != Data([4]) { return Data([0x03, 0x90, 0x00]) }
      return frames.removeFirst()
    }
    guard !replies.isEmpty else { throw .malformedData() }
    if let beforeSend {
      self.beforeSend = nil
      await beforeSend()
    }
    if commands.last?.first == 2, let keepalive {
      self.keepalive = nil
      return Data([keepalive, 0x91, 0x00])
    }
    return replies.removeFirst() + Data([0x90, 0x00])
  }

  func close(error: Error?) async {
    closingMessage = error?.localizedDescription
    await beforeClose?()
    closed = true
    closeListener?.resume(returning: error)
    closeListener = nil
  }

  func unplug() {
    closed = true
    closeListener?.resume(returning: nil)
    closeListener = nil
  }

  func waitUntilClosed() async -> Error? {
    if closed { return nil }
    return await withCheckedContinuation { closeListener = $0 }
  }
}

@MainActor
private final class Channel {
  let messenger = RecordingMessenger()
  let handler: YubikeyMethodHandler
  private(set) var events = [[String: String]]()
  private let codec = FlutterStandardMethodCodec.sharedInstance()

  convenience init(transport: YubikeyTransport = .nfc,
                   open: @escaping @MainActor (String) async throws -> any SmartCardConnection) {
    self.init(discover: { message, _, ready in
      ready(.waiting(transport))
      return YubikeyReader(card: try await open(message), transport: transport)
    })
  }

  init(discover: YubikeyMethodHandler.OpenConnection? = nil) {
    handler = YubikeyMethodHandler(messenger: messenger, openConnection: discover)
    _ = handler.onListen(withArguments: nil) { [weak self] event in
      if let event = event as? [String: String] { self?.events.append(event) }
    }
  }

  func send(_ method: String, _ args: [String: Any], reply: @escaping (Any?) -> Void) {
    guard let handle = messenger.handlers["onl.coconut.wallet/yubikey"] else {
      XCTFail("Missing method channel")
      reply(nil)
      return
    }
    handle(codec.encode(FlutterMethodCall(methodName: method, arguments: args))) { data in
      reply(data.flatMap { self.codec.decodeEnvelope($0) })
    }
  }

  func call(_ method: String, _ args: [String: Any]) async -> Any? {
    await withCheckedContinuation { continuation in
      send(method, args) { continuation.resume(returning: $0) }
    }
  }
}

final class YubikeyTests: XCTestCase {
  func testGetInfoSupportMatrix() throws {
    for pin in [nil, false, true] as [Bool?] {
      for uv in [nil, false, true] as [Bool?] {
        for exempt in [nil, false, true] as [Bool?] {
          for always in [nil, false, true] as [Bool?] {
            for versions in [["U2F_V2"], ["FIDO_2_0"], ["FIDO_2_1"], ["FIDO_2_1_PRE"], ["FIDO_2_2"], ["FIDO_2_0", "FIDO_2_1"]] {
              let error: YubikeyFailure?
              if versions == ["U2F_V2"] { error = .unsupported("noFido2") }
              else if always == true { error = .unsupported("alwaysUv") }
              else if (pin == true || (versions != ["FIDO_2_0"] && uv == true)) && exempt != true { error = .unsupported("uvRequired") }
              else { error = nil }
              let result = Result { try YubikeyVerifier.checkSupport(versions: versions, clientPin: pin, uv: uv,
                                                                     alwaysUv: always, makeCredUvNotRqd: exempt) }
              switch result {
              case .success: XCTAssertNil(error)
              case .failure(let failure): XCTAssertEqual(failure as? YubikeyFailure, error)
              }
            }
          }
        }
      }
    }
  }

  func testRegistrationValidatesRpFlagsCoseAndExcludedIds() throws {
    let v = try Vectors.load()
    func register(_ raw: Data, excluding ids: [Data] = []) throws -> YubikeyCredential {
      guard let data = WebAuthn.AuthenticatorData(data: raw) else { throw YubikeyFailure.invalidResponse }
      return try YubikeyVerifier.registration(data, excluding: ids)
    }
    XCTAssertEqual(try register(v.registerAuthData).cose, v.publicKeyCose)
    let coseOffset = v.registerAuthData.count - v.publicKeyCose.count
    for (index, value) in [(0, UInt8(0)), (32, 0x40), (32, 0x01), (32, 0x49), (32, 0x51), (32, 0x59), (54, 0xff),
                           (coseOffset + 2, 1), (coseOffset + 4, 0x27), (coseOffset + 6, 2)] {
      var wrong = v.registerAuthData
      wrong[index] = value
      XCTAssertThrowsError(try register(wrong), "byte \(index)") {
        XCTAssertEqual($0 as? YubikeyFailure, .invalidResponse)
      }
    }
    XCTAssertThrowsError(try register(v.registerAuthData.dropLast()))
    XCTAssertThrowsError(try register(v.registerAuthData + Data([0])))
    XCTAssertThrowsError(try register(v.registerAuthData, excluding: [v.credentialId]))
    var invalidPoint = v.publicKeyCose
    invalidPoint.replaceSubrange(10..<42, with: Data(repeating: 0xff, count: 32))
    XCTAssertThrowsError(try YubikeyCredential(id: v.credentialId, cose: invalidPoint))
    // The fixture is the P-256 generator. Both coordinates of (x, y + 1) still lie below p.
    var offCurve = v.registerAuthData
    XCTAssertEqual(offCurve.last, 0xf5)
    offCurve[offCurve.count - 1] = 0xf6
    XCTAssertThrowsError(try register(offCurve)) {
      XCTAssertEqual($0 as? YubikeyFailure, .invalidResponse)
    }
  }

  func testAssertionsBindIdKeyHashAndPresence() throws {
    let v = try Vectors.load()
    let key = try YubikeyCredential(id: v.credentialId, cose: v.publicKeyCose)
    let other = try YubikeyCredential(id: v.otherId, cose: v.otherPublicKeyCose)
    func check(_ raw: Data, _ id: Data?, _ sig: Data, _ hash: Data, _ allow: [YubikeyCredential],
               _ up: Bool = true) throws -> Data {
      let parsed = try XCTUnwrap(WebAuthn.AuthenticatorData(data: raw))
      return try YubikeyVerifier.assertion(parsed, credentialId: id, signature: sig, clientDataHash: hash,
                                           allow: allow, requirePresence: up).id
    }
    XCTAssertEqual(try check(v.authData, v.credentialId, v.authSignature, v.authHash, [other, key]), key.id)
    XCTAssertEqual(try check(v.confirmAuthData, nil, v.confirmSignature, v.confirmHash, [key], false), key.id)
    XCTAssertThrowsError(try check(v.confirmAuthData, nil, v.confirmSignature, v.confirmHash, [key])) {
      XCTAssertEqual($0 as? YubikeyFailure, .upMissing)
    }
    XCTAssertThrowsError(try check(v.authData, nil, v.authSignature, v.authHash, [other, key]))
    XCTAssertThrowsError(try check(v.authData, other.id, v.authSignature, v.authHash, [other, key]))
    XCTAssertThrowsError(try check(v.authData, Data([99]), v.authSignature, v.authHash, [key]))
    XCTAssertThrowsError(try check(v.authData, key.id, v.authSignature, v.confirmHash, [key]))
    XCTAssertThrowsError(try check(v.authData, key.id, v.authSignature.dropLast(), v.authHash, [key]))
  }

  func testInvalidChannelInputsAreRejected() throws {
    let v = try Vectors.load()
    let invalid: [(String, Any)] = [
      ("rpId", "example.invalid"), ("userId", "AQ=="), ("clientDataHash", "not base64"),
      ("confirmClientDataHash", v.createHash.base64EncodedString()), ("timeoutMs", 0), ("timeoutMs", true),
      ("ios", ["alertWaiting": "Wait"]), ("excludeCredentialIds", ["AB=="]),
    ]
    for (field, value) in invalid {
      var args = v.arguments
      args[field] = value
      XCTAssertThrowsError(try YubikeyCeremony(method: "register", arguments: args), field)
    }
    var duplicate = v.authentication
    let allow = try XCTUnwrap(duplicate["allow"] as? [[String: String]])
    duplicate["allow"] = [allow[0], allow[0]]
    XCTAssertThrowsError(try YubikeyCeremony(method: "authenticate", arguments: duplicate))
  }

  @MainActor func testRegisterSendsGetInfoMakeAndSilentAssertionOnOneConnection() async throws {
    let v = try Vectors.load()
    let card = FixtureCard([v.getInfoResponse, v.makeResponse, v.confirmResponse])
    var opens = 0
    let channel = Channel { waiting in
      opens += 1
      XCTAssertEqual(waiting, "Wait")
      return card
    }
    let reply = await channel.call("register", v.arguments)
    let value = try XCTUnwrap(reply as? [String: Any])
    XCTAssertEqual(opens, 1)
    let commands = await card.commands
    // YubiKit 1.4.0 encodes the absent getInfo parameters as CBOR null.
    XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest])
    XCTAssertEqual(value["requestId"] as? String, "A")
    XCTAssertEqual(value["credentialId"] as? String, v.credentialId.base64EncodedString())
    XCTAssertEqual(value["publicKeyCose"] as? String, v.publicKeyCose.base64EncodedString())
    XCTAssertEqual(Set(value.keys), ["requestId", "credentialId", "publicKeyCose", "signCount", "transport"])
    XCTAssertEqual(value["signCount"] as? Int, 4)
    XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting", "connected", "reading"])
    XCTAssertEqual(channel.events[1]["transport"], "nfc")
    XCTAssertTrue(channel.events.allSatisfy { $0["requestId"] == "A" })
  }

  @MainActor func testUnsupportedKeysStopBeforeMakeCredential() async throws {
    let v = try Vectors.load()
    for (response, reason) in [(v.noFido2Info, "noFido2"), (v.alwaysUvInfo, "alwaysUv")] {
      let card = FixtureCard([response])
      let channel = Channel { _ in card }
      let reply = await channel.call("register", v.arguments) as? FlutterError
      XCTAssertEqual(reply?.code, "UNSUPPORTED_KEY")
      XCTAssertEqual((reply?.details as? [String: String])?["reason"], reason)
      let count = await card.commands.count
      XCTAssertEqual(count, 1)
    }
    for allowed in [v.uvExemptInfo, v.uvRequiredInfo] {
      let channel = Channel { _ in FixtureCard([allowed, v.makeResponse, v.confirmResponse]) }
      let reply = await channel.call("register", v.arguments)
      XCTAssertEqual((reply as? [String: Any])?["publicKeyCose"] as? String, v.publicKeyCose.base64EncodedString())
    }
  }

  @MainActor func testGetInfoAcceptsOmittedOptionsAndRejectsMalformedFields() async throws {
    let v = try Vectors.load()
    let versions = Data([1, 0x81, 0x68]) + Data("FIDO_2_0".utf8)
    let required = versions + Data([3, 0x50]) + v.userId
    let omitted = Data([0xa2]) + required
    let withExtra = Data([0xa3]) + required
    // Adding the default options map grows the 23-field CBOR header by one byte.
    var wideMap = Data([0xb7]) + required
    for key in UInt8(32)...52 { wideMap.append(contentsOf: [0x18, key, 0xf6]) }
    let rkFalse = Data([0x62]) + Data("rk".utf8) + Data([0xf4])
    let upFalse = Data([0x62]) + Data("up".utf8) + Data([0xf4])
    let distinct = withExtra + Data([4, 0xa2]) + rkFalse + upFalse
    let valid = [omitted, distinct, withExtra + Data([4, 0xa0]), withExtra + Data([0x18, 0x40, 0x82, 0xa1, 1, 0xf6, 0x40]), wideMap]
    for fields in valid {
      let card = FixtureCard([Data([0]) + fields, v.makeResponse, v.confirmResponse])
      let reply = await Channel { _ in card }.call("register", v.arguments)
      XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 4)
      let commands = await card.commands
      XCTAssertEqual(commands.first, v.getInfoRequest)
    }
    let duplicate = withExtra + Data([4, 0xa3]) + upFalse + rkFalse + upFalse
    let longAaguid = Data([0xa2]) + versions + Data([3, 0x51]) + v.userId + Data([0])
    let malformed = [Data(omitted.dropLast()), omitted + Data([0xf6]), duplicate, longAaguid]
    for fields in malformed {
      let card = FixtureCard([Data([0]) + fields, v.makeResponse, v.confirmResponse])
      let reply = await Channel { _ in card }.call("register", v.arguments)
      XCTAssertEqual((reply as? FlutterError)?.code, "INVALID_RESPONSE")
      let commands = await card.commands
      XCTAssertEqual(commands.count, 1)
    }
  }

  @MainActor func testGetInfoHandlesStrictFramingKeepaliveAndSplitResponse() async throws {
    let v = try Vectors.load()
    let info = Data([0, 0xa2, 1, 0x81, 0x68]) + Data("FIDO_2_0".utf8) + Data([3, 0x50]) + v.userId
    let card = FixtureCard([v.makeResponse, v.confirmResponse])
    await card.setFrames([Data([1, 0x91, 0]), Data(info.prefix(9)) + Data([0x61, 0x15]),
                          Data(info.dropFirst(9)) + Data([0x90, 0])], for: 4)
    let reply = await Channel { _ in card }.call("register", v.arguments)
    XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 4)
    let commands = await card.commands
    XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest])
  }

  @MainActor func testAuthenticationSendsFullAllowListAndRequiresTouch() async throws {
    let v = try Vectors.load()
    let card = FixtureCard([v.fullListInfo, v.authResponse])
    let channel = Channel { _ in card }
    let reply = await channel.call("authenticate", v.authentication)
    XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 9)
    let commands = await card.commands
    XCTAssertEqual(commands, [v.getInfoRequest, v.authRequest])
    let maxCounter = Channel { _ in FixtureCard([v.fullListInfo, v.maxCountResponse]) }
    let maxReply = await maxCounter.call("authenticate", v.authentication)
    XCTAssertEqual((maxReply as? [String: Any])?["signCount"] as? Int64, 0xffff_ffff)

    var wrongType = v.authResponse
    let range = try XCTUnwrap(wrongType.range(of: Data("public-key".utf8)))
    wrongType.replaceSubrange(range, with: Data("other-type".utf8))
    let wrongDescriptor = Channel { _ in FixtureCard([v.fullListInfo, wrongType]) }
    let rejected = await wrongDescriptor.call("authenticate", v.authentication)
    XCTAssertEqual((rejected as? FlutterError)?.code, "INVALID_RESPONSE")
    let capabilities = await channel.call("capabilities", [:]) as? [String: Bool]
    XCTAssertEqual(capabilities?["usb"], true)
  }

  @MainActor func testRegistrationNeverSucceedsWithoutConfirmationSignature() async throws {
    let v = try Vectors.load()
    let card = FixtureCard([v.getInfoResponse, v.makeResponse, v.authResponse])
    let channel = Channel { _ in card }
    let reply = await channel.call("register", v.arguments)
    XCTAssertEqual((reply as? FlutterError)?.code, "INVALID_RESPONSE")
  }

  @MainActor func testBusyCancelLateDiscoveryAndImmediateRetry() async throws {
    let v = try Vectors.load()
    let opened = expectation(description: "first discovery")
    var lateTap: CheckedContinuation<any SmartCardConnection, Never>?
    let cancelledCard = FixtureCard([])
    let nextCard = FixtureCard([v.fullListInfo, v.authResponse])
    var opens = 0
    let channel = Channel { _ in
      opens += 1
      if opens == 1 {
        return await withCheckedContinuation { continuation in lateTap = continuation; opened.fulfill() }
      }
      return nextCard
    }
    var firstReplies = [String]()
    channel.send("authenticate", v.authentication) { firstReplies.append(($0 as? FlutterError)?.code ?? "success") }
    await fulfillment(of: [opened], timeout: 3)
    NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: nil)
    _ = await channel.call("cancel", ["requestId": "other"])
    let busy = await channel.call("register", v.arguments)
    XCTAssertEqual((busy as? FlutterError)?.code, "BUSY")
    _ = await channel.call("cancel", ["requestId": "A"])
    _ = await channel.call("cancel", ["requestId": "A"])
    var next = v.authentication
    next["requestId"] = "B"
    let done = expectation(description: "retried")
    channel.send("authenticate", next) {
      XCTAssertEqual(($0 as? [String: Any])?["requestId"] as? String, "B")
      done.fulfill()
    }
    lateTap?.resume(returning: cancelledCard)
    await fulfillment(of: [done], timeout: 6)
    XCTAssertEqual(firstReplies, ["CANCELLED"])
    let cancelledCommands = await cancelledCard.commands
    XCTAssertTrue(cancelledCommands.isEmpty)
    let dismissed = await cancelledCard.closed
    let failureText = await cancelledCard.closingMessage
    XCTAssertTrue(dismissed)
    XCTAssertNil(failureText, "A tag delivered after pre-tap cancellation must not replace the Dart result with a sheet error")
    XCTAssertEqual(channel.events.filter { $0["phase"] == "connected" }.compactMap { $0["requestId"] }, ["B"])
  }

  @MainActor func testVerifiedReplyPrecedesCloseAndNextRequestWaits() async throws {
    let v = try Vectors.load()
    let closing = expectation(description: "verified and closing")
    var release: CheckedContinuation<Void, Never>?
    let card = FixtureCard([v.fullListInfo, v.authResponse], beforeClose: { @MainActor in
      await withCheckedContinuation { continuation in release = continuation; closing.fulfill() }
    })
    let secondCard = FixtureCard([v.fullListInfo, v.authResponse])
    var opens = 0
    let channel = Channel { _ in opens += 1; return opens == 1 ? card : secondCard }
    var replies = [String]()
    channel.send("authenticate", v.authentication) { replies.append(($0 as? FlutterError)?.code ?? "success") }
    await fulfillment(of: [closing], timeout: 3)
    XCTAssertEqual(replies, ["success"])
    var next = v.authentication
    next["requestId"] = "B"
    let done = expectation(description: "second result")
    channel.send("authenticate", next) {
      XCTAssertEqual(($0 as? [String: Any])?["requestId"] as? String, "B")
      done.fulfill()
    }
    XCTAssertEqual(opens, 1)
    release?.resume()
    await fulfillment(of: [done], timeout: 3)
    XCTAssertEqual(opens, 2)
  }

  @MainActor func testPreTapCancelAndDeadlineDismissDiscoveryAndReturnTheReasonToDart() async throws {
    let v = try Vectors.load()
    for code in ["CANCELLED", "TIMEOUT"] {
      let scanning = expectation(description: "NFC waiting for first tag")
      let dismissed = expectation(description: "SDK discovery cancelled")
      let completed = expectation(description: "channel result")
      let channel = Channel(discover: { message, _, ready in
        XCTAssertEqual(message, "Wait")
        ready(.waiting(.nfc))
        scanning.fulfill()
        do { try await Task.sleep(for: .seconds(5)) }
        catch { dismissed.fulfill(); throw SmartCardConnectionError.cancelled }
        XCTFail("discovery outlived the request")
        throw YubikeyFailure.internalError
      })
      var args = v.authentication
      args["timeoutMs"] = code == "TIMEOUT" ? 200 : 5_000
      channel.send("authenticate", args) { value in
        let error = value as? FlutterError
        XCTAssertEqual(error?.code, code)
        XCTAssertEqual(error?.details as? [String: String], ["requestId": "A"])
        completed.fulfill()
      }
      await fulfillment(of: [scanning], timeout: 3)
      if code == "CANCELLED" { _ = await channel.call("cancel", ["requestId": "A"]) }
      await fulfillment(of: [completed, dismissed], timeout: 3)
      XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting"])
    }
  }

  #if targetEnvironment(simulator)
  @MainActor func testSimulatorAdvertisesUsbWithNfcUnavailable() async {
    let channel = Channel()
    let capabilities = await channel.call("capabilities", [:]) as? [String: Bool]
    XCTAssertEqual(capabilities, ["nfc": false, "nfcEnabled": false, "usb": true])
  }
  #endif

  @MainActor func testTransportErrorsUseContractCodes() async throws {
    let v = try Vectors.load()
    let cases: [(Error, String)] = [
      (SmartCardConnectionError.cancelledByUser, "CANCELLED"),
      (SmartCardConnectionError.transmitFailed(nil, NFCReaderError(.readerTransceiveErrorTagConnectionLost)), "TAG_LOST"),
      (SmartCardConnectionError.setupFailed(nil, NFCReaderError(.readerSessionInvalidationErrorSessionTimeout)), "TIMEOUT"),
      (SmartCardConnectionError.unsupported, "NFC_UNAVAILABLE"),
    ]
    for (cause, expected) in cases {
      let channel = Channel { _ in throw cause }
      let reply = await channel.call("authenticate", v.authentication)
      XCTAssertEqual((reply as? FlutterError)?.code, expected)
    }
    let noMatch = Channel { _ in FixtureCard([v.fullListInfo, Data([0x2e])]) }
    let reply = await noMatch.call("authenticate", v.authentication)
    XCTAssertEqual((reply as? FlutterError)?.code, "NO_MATCHING_CREDENTIAL")
  }
  @MainActor func testChannelArgumentsAndErrorsCarryRequestIdentity() async throws {
    let v = try Vectors.load()
    var opens = 0
    let channel = Channel { _ in opens += 1; return FixtureCard([]) }
    for (field, bad) in [("allow", [] as Any), ("rpId", "foreign.example"), ("clientDataHash", "AQ=="),
                         ("ios", ["alertWaiting": "Wait", "alertReading": "Read", "alertDone": "Done"])] {
      var args = v.authentication
      args[field] = bad
      let error = await channel.call("authenticate", args) as? FlutterError
      XCTAssertEqual(error?.code, "INVALID_ARGUMENT", field)
      XCTAssertEqual((error?.details as? [String: String])?["requestId"], "A")
    }
    XCTAssertEqual(opens, 0)
    XCTAssertTrue(channel.events.isEmpty)
    var args = v.arguments
    args.removeValue(forKey: "rpId")
    let internalRp = Channel { _ in FixtureCard([v.getInfoResponse, v.makeResponse, v.confirmResponse]) }
    let result = await internalRp.call("register", args)
    XCTAssertEqual((result as? [String: Any])?["requestId"] as? String, "A")
  }

  @MainActor func testListCountAndMessageSizeUseSilentPreflightBeforePresence() async throws {
    let v = try Vectors.load()
    for info in [v.getInfoResponse, v.info([7: 8, 5: UInt16(v.confirmRequest.count)])] {
      let card = FixtureCard([info, Data([0x2e]), v.confirmResponse, v.authResponse])
      let channel = Channel { _ in card }
      let reply = await channel.call("authenticate", v.authentication) as? [String: Any]
      XCTAssertEqual(reply?["credentialId"] as? String, v.credentialId.base64EncodedString())
      XCTAssertEqual(Set(reply?.keys.map { $0 } ?? []), ["requestId", "credentialId", "signCount", "transport"])
      let commands = await card.commands
      XCTAssertEqual(commands.compactMap(\.first), [4, 2, 2, 2])
      guard commands.count == 4 else { return }
      XCTAssertTrue(commands[1].suffix(5).elementsEqual([0xa1, 0x62, 0x75, 0x70, 0xf4]))
      XCTAssertTrue(commands[2].suffix(5).elementsEqual([0xa1, 0x62, 0x75, 0x70, 0xf4]))
      XCTAssertTrue(commands[3].suffix(5).elementsEqual([0xa1, 0x62, 0x75, 0x70, 0xf5]))
      XCTAssertNil(commands[3].range(of: v.otherId))
    }
    // An identifier belonging to a different reader can be too large. The usable ID still authenticates.
    var mixed = v.authentication
    mixed["allow"] = [
      ["credentialId": Data(repeating: 9, count: 40).base64EncodedString(), "publicKeyCose": v.otherPublicKeyCose.base64EncodedString()],
      ["credentialId": v.credentialId.base64EncodedString(), "publicKeyCose": v.publicKeyCose.base64EncodedString()],
    ]
    for limit in [v.info([8: 4]), v.info([5: UInt16(v.confirmRequest.count)])] {
      let channel = Channel { _ in FixtureCard([limit, v.authResponse]) }
      let reply = await channel.call("authenticate", mixed) as? [String: Any]
      XCTAssertEqual(reply?["credentialId"] as? String, v.credentialId.base64EncodedString())
    }
    for info in [v.info([7: 0]), v.info([8: 1]), v.info([5: UInt16(v.confirmRequest.count - 3)])] {
      let card = FixtureCard([info])
      let channel = Channel { _ in card }
      let error = await channel.call("authenticate", v.authentication) as? FlutterError
      XCTAssertEqual(error?.code, "LIST_LIMIT")
      let commands = await card.commands
      XCTAssertEqual(commands.count, 1)
    }
  }

  @MainActor func testExcludePreflightAndRegistrationAreNeverRepeated() async throws {
    let v = try Vectors.load()
    var args = v.arguments
    args["excludeCredentialIds"] = [v.otherId, v.credentialId].map { $0.base64EncodedString() }
    let existing = FixtureCard([v.getInfoResponse, Data([0x2e]), v.confirmResponse, Data([0x19])])
    let old = Channel { _ in existing }
    let failure = await old.call("register", args) as? FlutterError
    XCTAssertEqual(failure?.code, "ALREADY_REGISTERED")
    let commands = await existing.commands
    XCTAssertEqual(commands.compactMap(\.first), [4, 2, 2, 1])
    XCTAssertNil(try XCTUnwrap(commands.last).range(of: v.otherId))

    args["excludeCredentialIds"] = [v.otherId, Data([7, 8])].map { $0.base64EncodedString() }
    let fresh = FixtureCard([v.getInfoResponse, Data([0x2e]), Data([0x2e]), v.makeResponse, v.confirmResponse])
    let new = Channel { _ in fresh }
    let result = await new.call("register", args) as? [String: Any]
    XCTAssertEqual(result?["signCount"] as? Int, 4)
    let freshCommands = await fresh.commands
    XCTAssertEqual(freshCommands.compactMap(\.first), [4, 2, 2, 1, 2])

    for size in [v.makeRequest.count - 1, v.makeRequest.count] {
      let card = FixtureCard([v.info([5: UInt16(size)]), v.makeResponse, v.confirmResponse])
      let channel = Channel { _ in card }
      let reply = await channel.call("register", v.arguments)
      if size < v.makeRequest.count { XCTAssertEqual((reply as? FlutterError)?.code, "LIST_LIMIT") }
      else { XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 4) }
    }
  }

  @MainActor func testExcludeKeepsFittingIdsAndRejectsAnEntirelyUnsendableList() async throws {
    let v = try Vectors.load()
    var args = v.arguments
    args["excludeCredentialIds"] = [Data(repeating: 7, count: 256), v.otherId].map { $0.base64EncodedString() }
    for info in [v.info([8: 4]), v.info([5: UInt16(v.makeRequest.count)])] {
      let card = FixtureCard([info, v.makeResponse, v.confirmResponse])
      let channel = Channel { _ in card }
      let reply = await channel.call("register", args) as? [String: Any]
      XCTAssertEqual(reply?["signCount"] as? Int, 4)
      let commands = await card.commands
      XCTAssertEqual(commands.dropFirst().first, v.makeRequest)
    }
    let tooLong = Channel { _ in FixtureCard([v.info([8: 1])]) }
    let failure = await tooLong.call("register", args) as? FlutterError
    XCTAssertEqual(failure?.code, "LIST_LIMIT")
  }

  @MainActor func testRejectedGroupsSplitAndRemainingAllowAndExcludeIdsAreTried() async throws {
    let v = try Vectors.load()
    let ids = [Data([0x31]), Data([0x32]), v.credentialId]
    for method in ["authenticate", "register"] {
      var args = method == "register" ? v.arguments : v.authentication
      args["excludeCredentialIds"] = ids.map { $0.base64EncodedString() }
      args["allow"] = ids.map { ["credentialId": $0.base64EncodedString(), "publicKeyCose": v.publicKeyCose.base64EncodedString()] }
      // Reject the two-ID group, then its first singleton. The second fits but doesn't match.
      let finish = method == "register" ? Data([0x19]) : v.authResponse
      let card = FixtureCard([v.fullListInfo, Data([0x39]), Data([0x39]), Data([0x2e]), v.confirmResponse, finish])
      let reply = await Channel { _ in card }.call(method, args)
      if method == "register" { XCTAssertEqual((reply as? FlutterError)?.code, "ALREADY_REGISTERED") }
      else { XCTAssertEqual((reply as? [String: Any])?["credentialId"] as? String, v.credentialId.base64EncodedString()) }
      let commands = await card.commands
      XCTAssertEqual(commands.compactMap(\.first), [4, 2, 2, 2, 2, method == "register" ? 1 : 2])
      guard commands.count == 6 else { continue }
      for probe in commands[1...4] { XCTAssertEqual(probe.last, 0xf4) }
      XCTAssertNotNil(commands[4].range(of: v.credentialId))
    }
  }

  @MainActor func testListLimitRequiresEveryCandidateToBeUnsendable() async throws {
    let v = try Vectors.load()
    for method in ["register", "authenticate"] {
      var args = method == "register" ? v.arguments : v.authentication
      args["excludeCredentialIds"] = [v.otherId, Data([8])].map { $0.base64EncodedString() }
      for allRejected in [true, false] {
        var replies = [v.getInfoResponse, Data([0x39]), Data([allRejected ? 0x39 : 0x2e])]
        if method == "register" && !allRejected { replies += [v.makeResponse, v.confirmResponse] }
        let card = FixtureCard(replies)
        let reply = await Channel { _ in card }.call(method, args)
        if allRejected { XCTAssertEqual((reply as? FlutterError)?.code, "LIST_LIMIT") }
        else if method == "authenticate" { XCTAssertEqual((reply as? FlutterError)?.code, "NO_MATCHING_CREDENTIAL") }
        else { XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 4) }
        let commands = await card.commands
        XCTAssertEqual(commands.filter { $0.first == 1 }.count, method == "register" && !allRejected ? 1 : 0)
        XCTAssertGreaterThanOrEqual(commands.count, 3)
      }
    }
  }

  @MainActor func testReportedListCapacityCanExceedWhatTheKeyAccepts() async throws {
    let v = try Vectors.load()
    let auth = FixtureCard([v.fullListInfo, Data([0x39]), Data([0x2e]), v.confirmResponse, v.authResponse])
    let reply = await Channel { _ in auth }.call("authenticate", v.authentication)
    XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 9)
    let commands = await auth.commands
    XCTAssertEqual(commands.compactMap(\.first), [4, 2, 2, 2, 2])
    XCTAssertEqual(commands.dropFirst().compactMap(\.last), [0xf5, 0xf4, 0xf4, 0xf5])

    var args = v.arguments
    args["excludeCredentialIds"] = [v.otherId, v.credentialId].map { $0.base64EncodedString() }
    let exclude = FixtureCard([v.fullListInfo, Data([0x39]), Data([0x2e]), v.confirmResponse, Data([0x19])])
    let error = await Channel { _ in exclude }.call("register", args)
    XCTAssertEqual((error as? FlutterError)?.code, "ALREADY_REGISTERED")
    let registration = await exclude.commands
    XCTAssertEqual(registration.compactMap(\.first), [4, 2, 2, 2, 1])
  }

  #if DEBUG
  @MainActor func testDebugFixtureMethodUsesSharedVectorsWithoutAReader() async throws {
    let channel = Channel { _ in XCTFail("debug fixtures must run offline"); return FixtureCard([]) }
    let result = await channel.call("debugRunFixtures", [:]) as? [String: Any]
    XCTAssertEqual(result?["failures"] as? [String], [])
    XCTAssertEqual(result?["passed"] as? Int, 6)
    XCTAssertTrue(channel.events.isEmpty)
  }
  #endif

  @MainActor func testFreshlySignedAuthenticationWithoutPresenceIsRejected() async throws {
    let v = try Vectors.load()
    let privateKey = P256.Signing.PrivateKey()
    let point = privateKey.publicKey.x963Representation.dropFirst()
    let cose = Data([0xa5, 1, 2, 3, 0x26, 0x20, 1, 0x21, 0x58, 0x20]) + point.prefix(32)
      + Data([0x22, 0x58, 0x20]) + point.suffix(32)
    let hash = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    let authData = Data(SHA256.hash(data: Data("coconut.onl".utf8))) + Data([0, 0, 0, 0, 1])
    let signature = try privateKey.signature(for: authData + hash)
    let signatureBytes = signature.derRepresentation
    let response = Data([0, 0xa2, 2, 0x58, 37]) + authData + Data([3, 0x58, UInt8(signatureBytes.count)]) + signatureBytes
    var args = v.authentication
    args["clientDataHash"] = hash.base64EncodedString()
    args["allow"] = [["credentialId": v.credentialId.base64EncodedString(), "publicKeyCose": cose.base64EncodedString()]]
    let card = FixtureCard([v.getInfoResponse, response])
    let channel = Channel { _ in card }
    let reply = await channel.call("authenticate", args) as? FlutterError
    XCTAssertTrue(privateKey.publicKey.isValidSignature(signature, for: authData + hash))
    XCTAssertEqual(reply?.code, "UP_MISSING")
  }

  @MainActor func testCtapFailuresAreContextualAndDoNotLeakPayloads() async throws {
    let v = try Vectors.load()
    let cases: [(String, [Data], String, String?)] = [
      ("register", [Data([0x01])], "UNSUPPORTED_KEY", "noFido2"),
      ("register", [Data([0x27])], "INVALID_RESPONSE", nil),
      ("authenticate", [Data([0x01])], "UNSUPPORTED_KEY", "noFido2"),
      ("register", [Data([0, 0xff])], "INVALID_RESPONSE", nil),
      ("authenticate", [v.noFido2Info], "UNSUPPORTED_KEY", "noFido2"),
      ("register", [v.getInfoResponse, Data([0x26])], "UNSUPPORTED_KEY", "unsupportedAlgorithm"),
      ("register", [v.uvRequiredInfo, Data([0x36])], "UNSUPPORTED_KEY", "uvRequired"),
      ("register", [v.getInfoResponse, v.makeResponse, Data([0x2b])], "UNSUPPORTED_KEY", "confirmFailed"),
      ("register", [v.getInfoResponse, v.makeResponse, Data([0x2c])], "UNSUPPORTED_KEY", "confirmFailed"),
      ("authenticate", [v.fullListInfo, Data([0x35])], "UNSUPPORTED_KEY", "uvRequired"),
      ("authenticate", [v.fullListInfo, Data([0x3b])], "UP_MISSING", nil),
      ("authenticate", [v.fullListInfo, Data([0x2f])], "TIMEOUT", nil),
      ("authenticate", [v.fullListInfo, Data([0x3a])], "TIMEOUT", nil),
      ("authenticate", [v.fullListInfo, Data([0xf2])], "INTERNAL", nil),
      ("authenticate", [v.fullListInfo, Data([0x06])], "INTERNAL", nil),
      ("authenticate", [v.fullListInfo, Data([0x05])], "INTERNAL", nil),
      ("authenticate", [v.fullListInfo, Data([0x11])], "INTERNAL", nil),
      ("authenticate", [v.getInfoResponse, Data([0x39]), Data([0x39])], "LIST_LIMIT", nil),
    ]
    for (method, responses, code, reason) in cases {
      let card = FixtureCard(responses)
      let channel = Channel { _ in card }
      let error = await channel.call(method, method == "register" ? v.arguments : v.authentication) as? FlutterError
      XCTAssertEqual(error?.code, code)
      let details = try XCTUnwrap(error?.details as? [String: Any])
      XCTAssertEqual(details["requestId"] as? String, "A")
      XCTAssertEqual(details["reason"] as? String, reason)
      if code == "INTERNAL" { XCTAssertEqual(details["ctap"] as? Int, responses.last?.first.map(Int.init)) }
      XCTAssertTrue(Set(details.keys).isSubset(of: ["requestId", "reason", "ctap"]))
    }
  }

  @MainActor func testWaitingStartsOnActivationAndBackgroundWinsLateSdkError() async throws {
    let v = try Vectors.load()
    let opening = expectation(description: "started discovery before activation")
    var activate: YubikeyMethodHandler.Ready?
    var end: CheckedContinuation<YubikeyReader, Error>?
    let channel = Channel(discover: { _, _, ready in
      activate = ready
      return try await withCheckedThrowingContinuation { end = $0; opening.fulfill() }
    })
    var replies = [String]()
    channel.send("authenticate", v.authentication) { replies.append(($0 as? FlutterError)?.code ?? "success") }
    await fulfillment(of: [opening], timeout: 3)
    XCTAssertTrue(channel.events.isEmpty)
    activate?(.waiting(.nfc))
    NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
    XCTAssertTrue(replies.isEmpty)
    XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting"])
    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    end?.resume(throwing: NFCReaderError(.readerSessionInvalidationErrorSessionTimeout))
    await Task.yield()
    XCTAssertEqual(replies, ["CANCELLED"])
  }

  @MainActor func testWiredUnplugWinsAnInflightCommandAndRepliesOnce() async throws {
    let v = try Vectors.load()
    let transmitting = expectation(description: "getInfo in flight")
    var release: CheckedContinuation<Void, Never>?
    let card = FixtureCard([Data([0x2d])], beforeSend: { @MainActor in
      await withCheckedContinuation { release = $0; transmitting.fulfill() }
    })
    let channel = Channel(transport: .usb) { _ in card }
    let replied = expectation(description: "removal reported")
    var codes = [String]()
    channel.send("authenticate", v.authentication) {
      codes.append(($0 as? FlutterError)?.code ?? "success")
      replied.fulfill()
    }
    await fulfillment(of: [transmitting], timeout: 3)
    await card.unplug()
    await fulfillment(of: [replied], timeout: 3)
    release?.resume()
    await Task.yield()
    XCTAssertEqual(codes, ["TAG_LOST"])
    XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting", "connected"])
  }

  @MainActor func testFailureClosesWithTheLocalizedSheetMessage() async throws {
    let v = try Vectors.load()
    let closing = expectation(description: "reader closed with failure")
    let card = FixtureCard([v.fullListInfo, Data([0x2e])], beforeClose: { closing.fulfill() })
    let channel = Channel { _ in card }
    let reply = await channel.call("authenticate", v.authentication) as? FlutterError
    XCTAssertEqual(reply?.code, "NO_MATCHING_CREDENTIAL")
    await fulfillment(of: [closing], timeout: 3)
    let text = await card.closingMessage
    XCTAssertEqual(text, "Failed")
  }

  @MainActor func testUsbKeepaliveAndRemovalUseOnlyWiredEvents() async throws {
    let v = try Vectors.load()
    for signal in [UInt8(1), UInt8(2)] {
      let card = FixtureCard([v.fullListInfo, v.authResponse])
      await card.setKeepalive(signal)
      let channel = Channel(transport: .usb) { _ in card }
      let reply = await channel.call("authenticate", v.authentication) as? [String: Any]
      XCTAssertEqual(reply?["transport"] as? String, "usb")
      let expected = signal == 2 ? ["waiting", "connected", "touchRequired"] : ["waiting", "connected"]
      XCTAssertEqual(channel.events.compactMap { $0["phase"] }, expected)
    }
    let removed = Channel(transport: .usb) { _ in throw SmartCardConnectionError.connectionLost }
    let error = await removed.call("authenticate", v.authentication) as? FlutterError
    XCTAssertEqual(error?.code, "TAG_LOST")
  }

  @MainActor func testNfcFailureEndsUsbDiscoveryWithTheOriginalError() async throws {
    let v = try Vectors.load()
    var args = v.authentication
    args["timeoutMs"] = 400
    for (reason, expected) in [(NFCReaderError.Code.readerErrorRadioDisabled, "NFC_UNAVAILABLE"),
                               (.readerErrorUnsupportedFeature, "NFC_UNAVAILABLE"),
                               (.readerSessionInvalidationErrorSystemIsBusy, "INTERNAL"),
                               (.readerSessionInvalidationErrorUserCanceled, "CANCELLED"),
                               (.readerSessionInvalidationErrorSessionTimeout, "TIMEOUT")] {
      var probes = 0
      let channel = Channel(discover: { _, _, ready in
        try await YubikeyMethodHandler.discover(nfc: { _ in throw NFCReaderError(reason) },
                                                usb: { probes += 1; return nil }, ready: ready)
      })
      let error = await channel.call("authenticate", args) as? FlutterError
      XCTAssertEqual(error?.code, expected)
      XCTAssertTrue(channel.events.isEmpty)
      XCTAssertEqual(probes, 1)
    }
  }

  @MainActor func testUnavailableNfcWithAnEmptyUsbSlotEndsAfterOneLookup() async throws {
    let v = try Vectors.load()
    var probes = 0
    let channel = Channel(discover: { _, _, ready in
      try await YubikeyMethodHandler.discover(nfc: nil, usb: { probes += 1; return nil }, ready: ready)
    })
    let error = await channel.call("authenticate", v.authentication) as? FlutterError
    XCTAssertEqual(error?.code, "NFC_UNAVAILABLE")
    XCTAssertEqual(probes, 1)
    XCTAssertTrue(channel.events.isEmpty)
  }

  @MainActor func testAlreadyAttachedUsbSkipsNfcSession() async throws {
    let v = try Vectors.load()
    for available in [true, false] {
      let card = FixtureCard([v.fullListInfo, v.authResponse])
      var nfcSessions = 0
      var probes = 0
      let nfc: YubikeyMethodHandler.NFCScan = { _ in
        nfcSessions += 1
        throw NFCReaderError(.readerErrorRadioDisabled)
      }
      let channel = Channel(discover: { _, _, ready in
        try await YubikeyMethodHandler.discover(nfc: available ? nfc : nil, usb: {
          probes += 1
          return YubikeyReader(card: card, transport: .usb)
        }, ready: ready)
      })
      let reply = await channel.call("authenticate", v.authentication) as? [String: Any]
      XCTAssertEqual(reply?["transport"] as? String, "usb")
      XCTAssertEqual(nfcSessions, 0)
      XCTAssertEqual(probes, 1)
      XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting", "connected"])
    }
  }

  @MainActor func testNfcErrorReturnsBeforeLateUsbSetupFinishes() async throws {
    let v = try Vectors.load()
    let sheet = expectation(description: "NFC active")
    let connecting = expectation(description: "USB connecting")
    let replied = expectation(description: "NFC error returned")
    let closed = expectation(description: "late USB reader closed")
    let card = FixtureCard([], beforeClose: { closed.fulfill() })
    var failNFC: CheckedContinuation<Void, Never>?
    var finishUSB: CheckedContinuation<Void, Never>?
    let channel = Channel(discover: { _, _, ready in
      try await YubikeyMethodHandler.discover(nfc: { active in
        active()
        await withCheckedContinuation { failNFC = $0; sheet.fulfill() }
        throw NFCReaderError(.readerSessionInvalidationErrorSystemIsBusy)
      }, usb: {
        guard failNFC != nil else { return nil }
        await withCheckedContinuation { finishUSB = $0; connecting.fulfill() }
        return YubikeyReader(card: card, transport: .usb)
      }, ready: ready)
    })
    var replies = [String]()
    channel.send("authenticate", v.authentication) {
      replies.append(($0 as? FlutterError)?.code ?? "unexpected")
      replied.fulfill()
    }
    await fulfillment(of: [sheet, connecting], timeout: 3)
    failNFC?.resume()
    let beforeUsbFinished = await XCTWaiter.fulfillment(of: [replied], timeout: 1)
    finishUSB?.resume()
    XCTAssertEqual(beforeUsbFinished, .completed)
    await fulfillment(of: [closed], timeout: 2)
    XCTAssertEqual(replies, ["INTERNAL"])
    let commands = await card.commands
    XCTAssertTrue(commands.isEmpty)
  }

  @MainActor func testUsbSetupFailureChecksWhetherTheEnumeratedSlotStillExists() async throws {
    let v = try Vectors.load()
    for present in [false, true] {
      var checked = 0
      let channel = Channel(discover: { _, _, _ in
        try await YubikeyMethodHandler.connectUSB(openSlot: { throw SmartCardConnectionError.setupFailed(nil) },
                                                  slotPresent: { checked += 1; return present })
      })
      let reply = await channel.call("authenticate", v.authentication)
      XCTAssertEqual((reply as? FlutterError)?.code, present ? "INTERNAL" : "TAG_LOST")
      XCTAssertEqual(checked, 1)
    }
  }

  @MainActor func testRegistrationExcludeProbeReportsBothUnsupportedUpErrors() async throws {
    let v = try Vectors.load()
    var args = v.arguments
    args["excludeCredentialIds"] = [v.otherId, v.credentialId].map { $0.base64EncodedString() }
    for status in [UInt8(0x2b), 0x2c] {
      for info in [v.fullListInfo, v.getInfoResponse] {
        let card = FixtureCard([info, Data([status])])
        let reply = await Channel { _ in card }.call("register", args) as? FlutterError
        XCTAssertEqual(reply?.code, "UNSUPPORTED_KEY")
        XCTAssertEqual(reply?.details as? [String: String], ["requestId": "A", "reason": "confirmFailed"])
        let commands = await card.commands
        XCTAssertEqual(commands.compactMap(\.first), [4, 2])
        XCTAssertEqual(commands.last?.last, 0xf4)
      }
      // The same status from authentication or makeCredential has no registration up=false context.
      for (method, input) in [("authenticate", v.authentication), ("register", v.arguments)] {
        let card = FixtureCard([v.getInfoResponse, Data([status])])
        let reply = await Channel { _ in card }.call(method, input) as? FlutterError
        XCTAssertEqual(reply?.code, "INTERNAL")
        XCTAssertEqual((reply?.details as? [String: Any])?["ctap"] as? Int, Int(status))
      }
    }
  }

  @MainActor func testOmittedAttestationStatementStillRequiresTheRegisteredKeyToSign() async throws {
    let v = try Vectors.load()
    let fmt = Data([1, 0x64]) + Data("none".utf8)
    let authData = Data([2, 0x58, UInt8(v.registerAuthData.count)]) + v.registerAuthData
    let omitted = Data([0, 0xa2]) + fmt + authData
    XCTAssertEqual(Data([0, 0xa3]) + fmt + authData + Data([3, 0xa0]), v.makeResponse)
    for confirm in [v.confirmResponse, v.authResponse] {
      let card = FixtureCard([v.getInfoResponse, omitted, confirm])
      let result = await Channel { _ in card }.call("register", v.arguments)
      if confirm == v.confirmResponse {
        let value = result as? [String: Any]
        XCTAssertEqual(value?["publicKeyCose"] as? String, v.publicKeyCose.base64EncodedString())
        XCTAssertEqual(value?["signCount"] as? Int, 4)
      } else { XCTAssertEqual((result as? FlutterError)?.code, "INVALID_RESPONSE") }
      let commands = await card.commands
      XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest])
    }
    let missingFormat = Data([0, 0xa2]) + authData + Data([3, 0xa0])
    for response in [Data([0, 0xa1]) + fmt, Data([0, 0xa1]) + authData, missingFormat] {
      let card = FixtureCard([v.getInfoResponse, response, v.confirmResponse])
      let error = await Channel { _ in card }.call("register", v.arguments) as? FlutterError
      XCTAssertEqual(error?.code, "INVALID_RESPONSE")
      let commands = await card.commands
      XCTAssertEqual(commands.compactMap(\.first), [4, 1])
    }
  }

  @MainActor func testOmittedAttestationSurvivesKeepaliveAndExtendedRegistrationAPDU() async throws {
    let v = try Vectors.load()
    var args = v.arguments
    args["userName"] = String(repeating: "u", count: 90)
    var omitted = Data(v.makeResponse.dropLast(2))
    // Keep the optional largeBlobKey byte string under key 5 in the original three-field map.
    omitted.append(contentsOf: [5, 0x58, 32])
    omitted.append(Data(repeating: 7, count: 32))
    let card = FixtureCard([v.getInfoResponse, v.confirmResponse])
    await card.setFrames([Data([2, 0x91, 0]), Data(omitted.prefix(19)) + Data([0x61, 0]),
                          Data(omitted.dropFirst(19)) + Data([0x90, 0])], for: 1)
    let channel = Channel(transport: .usb) { _ in card }
    let value = await channel.call("register", args) as? [String: Any]
    XCTAssertEqual(value?["credentialId"] as? String, v.credentialId.base64EncodedString())
    XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting", "connected", "touchRequired"])
    let commands = await card.commands
    XCTAssertEqual(commands.compactMap(\.first), [4, 1, 2])
    XCTAssertGreaterThan(try XCTUnwrap(commands.dropFirst().first).count, 255)
  }

  @MainActor func testGetInfoLimitsStopAtTheSignedIntegerBoundary() async throws {
    let v = try Vectors.load()
    for key: UInt8 in [5, 7, 8] {
      for value in [UInt64(Int64.max), UInt64(Int64.max) + 1, UInt64.max] {
        var info = v.getInfoResponse
        info[1] += 1
        info.append(contentsOf: [key, 0x1b])
        withUnsafeBytes(of: value.bigEndian) { info.append(contentsOf: $0) }
        let card = FixtureCard([info, v.makeResponse, v.confirmResponse])
        let result = await Channel { _ in card }.call("register", v.arguments)
        let commands = await card.commands
        if value == UInt64(Int64.max) {
          XCTAssertEqual((result as? [String: Any])?["signCount"] as? Int, 4)
          XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest])
        } else {
          XCTAssertEqual((result as? FlutterError)?.code, "INVALID_RESPONSE", "field \(key), value \(value)")
          XCTAssertEqual(commands, [v.getInfoRequest])
        }
      }
    }
  }

  @MainActor func testDuplicateMapKeysAreRejectedAtEachCeremonyStage() async throws {
    let v = try Vectors.load()
    // The same byte string occurs twice as a key in a map nested inside an unknown array field.
    let nested = Data([0x18, 0x40, 0x81, 0xa2, 0x41, 0x71, 1, 0x41, 0x71, 2])
    let registration = [v.getInfoResponse, v.makeResponse, v.confirmResponse]
    let cases = [("register", registration, 0), ("register", registration, 1), ("register", registration, 2),
                 ("authenticate", [v.fullListInfo, v.authResponse], 1)]
    for (method, responses, index) in cases {
      var replies = responses
      replies[index][1] += 1
      replies[index].append(nested)
      let card = FixtureCard(replies)
      let channel = Channel { _ in card }
      let error = await channel.call(method, method == "register" ? v.arguments : v.authentication) as? FlutterError
      XCTAssertEqual(error?.code, "INVALID_RESPONSE", "\(method), response \(index)")
      let commands = await card.commands
      XCTAssertEqual(commands.count, index + 1)
    }
  }

  @MainActor func testSharedGetInfoContractTable() async throws {
    let v = try Vectors.load()
    XCTAssertEqual(v.getInfoChecks.count, 27)
    XCTAssertEqual(Set(v.getInfoChecks.map(\.name)).count, v.getInfoChecks.count)
    for row in v.getInfoChecks {
      let card = FixtureCard([row.getInfo, v.makeResponse, v.confirmResponse])
      let result = await Channel { _ in card }.call("register", v.arguments)
      let commands = await card.commands
      XCTContext.runActivity(named: row.name) { _ in
        let error = result as? FlutterError
        var outcome = error?.code ?? "ok"
        if let reason = (error?.details as? [String: String])?["reason"] { outcome += "{\(reason)}" }
        XCTAssertEqual(outcome, row.register, row.name)
        if row.register == "ok" {
          XCTAssertEqual((result as? [String: Any])?["signCount"] as? Int, 4, row.name)
          XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest], row.name)
        } else {
          XCTAssertEqual(commands, [v.getInfoRequest], row.name)
        }
      }
    }
  }

  @MainActor func testGetInfoIgnoresUnknownTextFieldAndChecksDuplicateKeys() async throws {
    let v = try Vectors.load()
    let versions = Data([1, 0x81, 0x68]) + Data("FIDO_2_0".utf8)
    let required = versions + Data([3, 0x50]) + v.userId
    let extra = Data([0x61, 0x78, 0x61, 0x79]) // "x": "y"
    for repeated in [false, true] {
      var info = Data([0, repeated ? 0xa4 : 0xa3]) + required + extra
      if repeated { info.append(extra) }
      let card = FixtureCard([info, v.makeResponse, v.confirmResponse])
      let reply = await Channel { _ in card }.call("register", v.arguments)
      let commands = await card.commands
      if repeated {
        XCTAssertEqual((reply as? FlutterError)?.code, "INVALID_RESPONSE")
        XCTAssertEqual(commands, [v.getInfoRequest])
      } else {
        XCTAssertEqual((reply as? [String: Any])?["signCount"] as? Int, 4)
        XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest])
      }
    }
  }

  @MainActor func testAttachedUsbFirmware57StopsBeforeFidoForBothMethods() async throws {
    let v = try Vectors.load()
    for (method, args) in [("register", v.arguments), ("authenticate", v.authentication)] {
      let card = FixtureCard([v.fullListInfo, v.makeResponse, v.confirmResponse])
      await card.setFirmware("5.7.4")
      let error = await Channel(transport: .usb) { _ in card }.call(method, args) as? FlutterError
      XCTAssertEqual(error?.code, "UNSUPPORTED_KEY", method)
      XCTAssertEqual(error?.details as? [String: String], ["requestId": "A", "reason": "noFido2"], method)
      let selects = await card.managementSelects
      let commands = await card.commands
      XCTAssertEqual(selects, 1)
      XCTAssertTrue(commands.isEmpty)
    }
  }

  @MainActor func testNfcConnectsWhileUsbWaitsForAnEmptySlot() async throws {
    let v = try Vectors.load()
    let card = FixtureCard([v.fullListInfo, v.authResponse])
    let channel = Channel(discover: { _, _, ready in
      try await YubikeyMethodHandler.discover(nfc: { active in
        active()
        return YubikeyReader(card: card, transport: .nfc)
      }, usb: { nil }, ready: ready)
    })
    let result = await channel.call("authenticate", v.authentication) as? [String: Any]
    XCTAssertEqual(result?["transport"] as? String, "nfc")
    XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting", "connected", "reading"])
    let selects = await card.managementSelects
    XCTAssertEqual(selects, 0)
  }

  @MainActor func testUsbPlugWhileNfcSheetIsActiveClosesLateNfcReader() async throws {
    let v = try Vectors.load()
    let usb = FixtureCard([v.fullListInfo, v.authResponse])
    let nfc = FixtureCard([])
    let closed = expectation(description: "late NFC reader closed")
    Task {
      _ = await nfc.waitUntilClosed()
      closed.fulfill()
    }
    let sheet = expectation(description: "NFC sheet active")
    let opening = expectation(description: "NFC awaiting activation")
    let finished = expectation(description: "one wired reply")
    var activate: CheckedContinuation<Void, Never>?
    var plugged = false
    var probes = 0
    let channel = Channel(discover: { _, _, ready in
      try await YubikeyMethodHandler.discover(nfc: { active in
        await withCheckedContinuation { activate = $0; opening.fulfill() }
        active()
        sheet.fulfill()
        // A tag can still arrive while the SDK is dismissing the cancelled sheet.
        try? await Task.sleep(for: .seconds(60))
        return YubikeyReader(card: nfc, transport: .nfc)
      }, usb: {
        probes += 1
        guard plugged else { return nil }
        return YubikeyReader(card: usb, transport: .usb)
      }, ready: ready)
    })
    var replies = [String]()
    channel.send("authenticate", v.authentication) {
      replies.append(($0 as? [String: Any])?["transport"] as? String ?? "error")
      finished.fulfill()
    }
    await fulfillment(of: [opening], timeout: 3)
    try await Task.sleep(for: .milliseconds(350))
    XCTAssertEqual(probes, 1)
    activate?.resume()
    await fulfillment(of: [sheet], timeout: 3)
    plugged = true
    await fulfillment(of: [finished], timeout: 3)
    XCTAssertEqual(replies, ["usb"])
    XCTAssertEqual(channel.events.compactMap { $0["phase"] }, ["waiting", "connected"])
    await fulfillment(of: [closed], timeout: 3)
    let nfcClosed = await nfc.closed
    let nfcCommands = await nfc.commands
    XCTAssertTrue(nfcClosed)
    XCTAssertTrue(nfcCommands.isEmpty)
  }

  @MainActor func testFirstConnectedReaderRegistersWhileTheOtherCallbackIsPending() async throws {
    let v = try Vectors.load()
    var args = v.arguments
    args["timeoutMs"] = 750
    for first in [YubikeyTransport.nfc, .usb] {
      for delay in [150, 1000] {
        let label = "\(first.rawValue) first, other callback delayed \(delay) ms"
        let closed = expectation(description: "late reader closed once: " + label)
        let other = FixtureCard([], beforeClose: { closed.fulfill() })
        var lateCallbackReturned = false
        let card = FixtureCard([v.getInfoResponse, v.makeResponse, v.confirmResponse], beforeSend: { @MainActor in
          XCTAssertFalse(lateCallbackReturned, "getInfo waited for the other transport: " + label)
        })
        func connected(_ transport: YubikeyTransport) async -> YubikeyReader {
          if transport == first { return YubikeyReader(card: card, transport: transport) }
          // A platform connection callback can still deliver a live reader after cancellation.
          await withCheckedContinuation { done in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { done.resume() }
          }
          lateCallbackReturned = true
          return YubikeyReader(card: other, transport: transport)
        }
        var usbConnecting: CheckedContinuation<Void, Never>?
        var opens = 0
        let channel = Channel(discover: { _, _, ready in
          opens += 1
          if opens == 2 {
            let drained = await other.closed
            XCTAssertTrue(drained, "the next request reopened discovery before cleanup: " + label)
            return YubikeyReader(card: FixtureCard([v.fullListInfo, v.authResponse]), transport: .nfc)
          }
          return try await YubikeyMethodHandler.discover(nfc: { active in
            active()
            await withCheckedContinuation { usbConnecting = $0 }
            return await connected(.nfc)
          }, usb: {
            guard let pending = usbConnecting else { return nil }
            usbConnecting = nil
            pending.resume()
            return await connected(.usb)
          }, ready: ready)
        })
        let reply = await channel.call("register", args)
        let value = reply as? [String: Any]
        XCTAssertEqual(value?["transport"] as? String, first.rawValue, (reply as? FlutterError)?.code ?? label)
        XCTAssertEqual(value?["signCount"] as? Int, 4, label)
        XCTAssertFalse(lateCallbackReturned, "reply waited for the other transport: " + label)
        var next = v.authentication
        next["requestId"] = "B"
        let nextReply = await channel.call("authenticate", next) as? [String: Any]
        XCTAssertEqual(nextReply?["requestId"] as? String, "B", label)
        await fulfillment(of: [closed], timeout: 3)
        let commands = await card.commands
        let otherCommands = await other.commands
        let otherSelects = await other.managementSelects
        let connections = channel.events.filter { $0["requestId"] == "A" && $0["phase"] == "connected" }
        XCTAssertEqual(commands, [v.getInfoRequest, v.makeRequest, v.confirmRequest], label)
        XCTAssertTrue(otherCommands.isEmpty, label)
        XCTAssertEqual(otherSelects, 0, label)
        XCTAssertEqual(connections.compactMap { $0["transport"] }, [first.rawValue], label)
      }
    }
  }

  @MainActor func testCancelStopsBothPendingScans() async throws {
    let v = try Vectors.load()
    let opening = expectation(description: "both transports waiting")
    let stopped = expectation(description: "both scans cancelled")
    stopped.expectedFulfillmentCount = 2
    let replied = expectation(description: "one cancellation reply")
    var nfcActive = false
    let wait: @MainActor @Sendable () async throws -> YubikeyReader = {
      defer { stopped.fulfill() }
      try await Task.sleep(for: .seconds(5))
      throw YubikeyFailure.timeout
    }
    let channel = Channel(discover: { _, _, ready in
      try await YubikeyMethodHandler.discover(nfc: { active in
        active()
        nfcActive = true
        return try await wait()
      }, usb: {
        guard nfcActive else { return nil }
        opening.fulfill()
        return try await wait()
      }, ready: ready)
    })
    channel.send("register", v.arguments) {
      XCTAssertEqual(($0 as? FlutterError)?.code, "CANCELLED")
      replied.fulfill()
    }
    await fulfillment(of: [opening], timeout: 2)
    _ = await channel.call("cancel", ["requestId": "A"])
    await fulfillment(of: [replied, stopped], timeout: 2)
  }

  @MainActor func testUsbFirmware58ReturnsNoMatchingCredentialForAnUnregisteredKey() async throws {
    let v = try Vectors.load()
    let card = FixtureCard([v.fullListInfo, Data([0x2e])])
    await card.setFirmware("5.8.0")
    let error = await Channel(transport: .usb) { _ in card }.call("authenticate", v.authentication) as? FlutterError
    XCTAssertEqual(error?.code, "NO_MATCHING_CREDENTIAL")
    XCTAssertEqual(error?.details as? [String: String], ["requestId": "A"])
    let selects = await card.managementSelects
    let commands = await card.commands
    XCTAssertEqual(selects, 1)
    XCTAssertEqual(commands, [v.getInfoRequest, v.authRequest])
  }

  @MainActor func testFidoUnavailableStopsBeforeCredentialLookupOnEveryTransport() async throws {
    let v = try Vectors.load()
    // (label, FIDO SELECT status, getInfo status, getInfo reply, expected reason; nil = INVALID_RESPONSE)
    var cases: [(String, UInt16?, UInt16?, Data?, String?)] = [
      ("getInfo unsupported", nil, nil, Data([0x01]), "noFido2"),
      ("U2F only", nil, nil, v.noFido2Info, "noFido2"),
    ]
    for status: UInt16 in [0x6A81, 0x6A82, 0x6D00, 0x6E00, 0x6F00] {
      let reason: String? = status == 0x6F00 ? nil : "noFido2"
      cases.append(("SELECT \(String(status, radix: 16))", status, nil, nil, reason))
      cases.append(("getInfo \(String(status, radix: 16))", nil, status, nil, reason))
    }
    for transport in [YubikeyTransport.usb, .nfc] {
      for (scenario, selectStatus, infoStatus, info, reason) in cases {
        for (method, args) in [("register", v.arguments), ("authenticate", v.authentication)] {
          let card = FixtureCard(info.map { [$0] } ?? [])
          if let selectStatus { await card.disableFido(selectStatus) }
          if let infoStatus { await card.refuseCommands(infoStatus) }
          let error = await Channel(transport: transport) { _ in card }.call(method, args) as? FlutterError
          let label = "\(transport), \(method), \(scenario)"
          XCTAssertEqual(error?.code, reason == nil ? "INVALID_RESPONSE" : "UNSUPPORTED_KEY", label)
          let details = reason.map { ["requestId": "A", "reason": $0] } ?? ["requestId": "A"]
          XCTAssertEqual(error?.details as? [String: String], details, label)
          let managementSelects = await card.managementSelects
          let fidoSelects = await card.fidoSelects
          let commands = await card.commands
          XCTAssertEqual(managementSelects, transport == .usb ? 1 : 0, label)
          XCTAssertEqual(fidoSelects, 1, label)
          XCTAssertEqual(commands, selectStatus == nil ? [v.getInfoRequest] : [], label)
        }
      }
    }
  }
}

import CryptoKit
import Foundation
#if YUBIKEY_DEBUG_FIXTURES
@_spi(YubiInternal) import YubiKit // Decode raw fixture authData, as RunnerTests does.
#else
import YubiKit
#endif

enum YubikeyFailure: Error, Equatable {
  case cancelled, timeout, tagLost, noMatchingCredential, upMissing, invalidResponse, busy, nfcUnavailable, internalError
  case invalidArgument, listLimit, alreadyRegistered
  case unsupported(String), ctap(UInt8)

  var code: String {
    switch self {
    case .cancelled: return "CANCELLED"
    case .timeout: return "TIMEOUT"
    case .tagLost: return "TAG_LOST"
    case .unsupported: return "UNSUPPORTED_KEY"
    case .noMatchingCredential: return "NO_MATCHING_CREDENTIAL"
    case .upMissing: return "UP_MISSING"
    case .invalidResponse: return "INVALID_RESPONSE"
    case .busy: return "BUSY"
    case .nfcUnavailable: return "NFC_UNAVAILABLE"
    case .invalidArgument: return "INVALID_ARGUMENT"
    case .listLimit: return "LIST_LIMIT"
    case .alreadyRegistered: return "ALREADY_REGISTERED"
    case .internalError, .ctap: return "INTERNAL"
    }
  }
}

struct YubikeyCredential {
  let id: Data
  let cose: Data
  let key: P256.Signing.PublicKey

  // Canonical WebAuthn EC2/ES256 key: kty=2, alg=-7, crv=1, x and y are 32-byte strings.
  static let coseLength = 77
  init(id: Data, cose: Data) throws {
    let header: [UInt8] = [0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20]
    guard (1...1023).contains(id.count), cose.count == Self.coseLength,
          cose.starts(with: header), cose.dropFirst(42).starts(with: [0x22, 0x58, 0x20]),
          let key = try? P256.Signing.PublicKey(x963Representation:
            Data([0x04]) + cose.dropFirst(header.count).prefix(32) + cose.suffix(32))
    else { throw YubikeyFailure.invalidResponse }
    self.id = id
    self.cose = cose
    self.key = key
  }
}

enum YubikeyVerifier {
  static let rpId = "coconut.onl"
  private static let rpIdHash = Data(SHA256.hash(data: Data(rpId.utf8)))

  static func checkSupport(versions: [String], clientPin: Bool?, uv: Bool?, alwaysUv: Bool?,
                           makeCredUvNotRqd: Bool?) throws {
    guard versions.contains(where: { $0.hasPrefix("FIDO_2_") }) else { throw YubikeyFailure.unsupported("noFido2") }
    guard alwaysUv != true else { throw YubikeyFailure.unsupported("alwaysUv") }
    let supports21 = versions.contains { version in
      guard version.hasPrefix("FIDO_2_") else { return false }
      return Int(version.dropFirst("FIDO_2_".count).prefix(while: { $0.isNumber })) ?? 0 >= 1
    }
    if (clientPin == true || (supports21 && uv == true)) && makeCredUvNotRqd != true {
      throw YubikeyFailure.unsupported("uvRequired")
    }
  }

  static func registration(_ data: WebAuthn.AuthenticatorData, excluding: [Data]) throws
    -> YubikeyCredential {
    try check(data, requirePresence: false)
    guard data.flags.contains(.userPresent) else { throw YubikeyFailure.invalidResponse }
    guard let attested = data.attestedCredentialData, !excluding.contains(attested.credentialId) else {
      throw YubikeyFailure.invalidResponse
    }
    // The SDK parsed the AAGUID and the length-prefixed ID. Preserve the original encoded COSE key.
    let keyOffset = 37 + 16 + 2 + attested.credentialId.count
    try checkLength(data, required: keyOffset + YubikeyCredential.coseLength)
    let cose = Data(data.rawData.dropFirst(keyOffset).prefix(YubikeyCredential.coseLength))
    return try YubikeyCredential(id: attested.credentialId, cose: cose)
  }

  static func assertion(_ data: WebAuthn.AuthenticatorData, credentialId: Data?, signature: Data,
                        clientDataHash: Data, allow: [YubikeyCredential], requirePresence: Bool) throws
    -> YubikeyCredential {
    try check(data, requirePresence: requirePresence)
    guard !data.flags.contains(.attestedCredentialData), clientDataHash.count == 32 else {
      throw YubikeyFailure.invalidResponse
    }
    try checkLength(data, required: 37)
    // CTAP permits omission only when exactly one descriptor was offered.
    let id = credentialId ?? (allow.count == 1 ? allow[0].id : nil)
    guard let credential = allow.first(where: { $0.id == id }),
          let der = try? P256.Signing.ECDSASignature(derRepresentation: signature),
          credential.key.isValidSignature(der, for: data.rawData + clientDataHash)
    else { throw YubikeyFailure.invalidResponse }
    return credential
  }

  private static func check(_ data: WebAuthn.AuthenticatorData, requirePresence: Bool) throws {
    // The lock requires a device-bound credential on both platforms.
    guard data.rpIdHash == rpIdHash,
          data.flags.isDisjoint(with: [.backupEligibility, .backupState])
    else { throw YubikeyFailure.invalidResponse }
    if requirePresence && !data.flags.contains(.userPresent) { throw YubikeyFailure.upMissing }
  }

  private static func checkLength(_ data: WebAuthn.AuthenticatorData, required: Int) throws {
    // YubiKit decodes the extension map when ED is set.
    let size = data.rawData.count
    guard data.flags.contains(.extensionData) ? size > required : size == required else {
      throw YubikeyFailure.invalidResponse
    }
  }
}

extension YubikeyFailure {
  // SDK 1.4.0 exposes named CTAP errors, and exposes the byte for vendor/unknown statuses.
  // Keep the status for an unhandled key error without forwarding the SDK message or APDU.
  static func from(_ status: CTAP2.Error) -> Self {
    switch status {
    case .keepaliveCancel: return .cancelled
    case .actionTimeout, .userActionTimeout: return .timeout
    case .noCredentials: return .noMatchingCredential
    case .upRequired: return .upMissing
    case .unsupportedAlgorithm: return .unsupported("unsupportedAlgorithm")
    case .puatRequired, .pinInvalid, .pinBlocked, .pinAuthInvalid, .pinAuthBlocked, .pinNotSet,
         .uvBlocked, .uvInvalid: return .unsupported("uvRequired")
    case .requestTooLarge: return .listLimit
    case .invalidCommand: return .ctap(0x01)
    case .invalidParameter: return .ctap(0x02)
    case .invalidLength: return .ctap(0x03)
    case .invalidSeq: return .ctap(0x04)
    case .timeout: return .ctap(0x05)
    case .channelBusy: return .ctap(0x06)
    case .lockRequired: return .ctap(0x0a)
    case .invalidChannel: return .ctap(0x0b)
    case .cborUnexpectedType: return .ctap(0x11)
    case .invalidCbor: return .ctap(0x12)
    case .missingParameter: return .ctap(0x14)
    case .limitExceeded: return .ctap(0x15)
    case .unsupportedExtension: return .ctap(0x16)
    case .fpDatabaseFull: return .ctap(0x17)
    case .largeBlobStorageFull: return .ctap(0x18)
    case .credentialExcluded: return .ctap(0x19)
    case .processing: return .ctap(0x21)
    case .invalidCredential: return .ctap(0x22)
    case .userActionPending: return .ctap(0x23)
    case .operationPending: return .ctap(0x24)
    case .noOperations: return .ctap(0x25)
    case .operationDenied: return .ctap(0x27)
    case .keyStoreFull: return .ctap(0x28)
    case .notBusy: return .ctap(0x29)
    case .noOperationPending: return .ctap(0x2a)
    case .unsupportedOption: return .ctap(0x2b)
    case .invalidOption: return .ctap(0x2c)
    case .notAllowed: return .ctap(0x30)
    case .pinPolicyViolation: return .ctap(0x37)
    case .pinTokenExpired: return .ctap(0x38)
    case .integrityFailure: return .ctap(0x3d)
    case .invalidSubcommand: return .ctap(0x3e)
    case .unauthorizedPermission: return .ctap(0x40)
    case .other: return .ctap(0x7f)
    case .specLast: return .ctap(0xdf)
    case .extension(let byte), .vendor(let byte), .unknown(let byte): return .ctap(byte)
    }
  }
}

#if YUBIKEY_DEBUG_FIXTURES
extension YubikeyVerifier {
  // The Runner build phase includes the same public wire vectors as RunnerTests only in Debug.
  static func debugRunFixtures() -> [String: Any] {
    struct Vectors: Decodable {
      let credentialId, publicKeyCose, otherId, otherPublicKeyCose, registerAuthData: Data
      let confirmAuthData, confirmHash, confirmSignature, authData, authHash, authSignature: Data
    }
    guard let url = Bundle.main.url(forResource: "ctap2-es256", withExtension: "json"),
          let bytes = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(Vectors.self, from: bytes),
          let registrationData = WebAuthn.AuthenticatorData(data: v.registerAuthData),
          let confirmData = WebAuthn.AuthenticatorData(data: v.confirmAuthData),
          let authData = WebAuthn.AuthenticatorData(data: v.authData),
          let key = try? YubikeyCredential(id: v.credentialId, cose: v.publicKeyCose),
          let other = try? YubikeyCredential(id: v.otherId, cose: v.otherPublicKeyCose)
    else { return ["passed": 0, "failures": ["load shared CTAP vectors"]] }
    func verify(_ data: WebAuthn.AuthenticatorData, _ id: Data?, _ sig: Data, _ hash: Data,
                _ allow: [YubikeyCredential], _ presence: Bool) -> Data? {
      try? assertion(data, credentialId: id, signature: sig, clientDataHash: hash, allow: allow,
                     requirePresence: presence).id
    }
    let cases: [(String, Bool)] = [
      ("registration COSE", (try? registration(registrationData, excluding: []).cose) == key.cose),
      ("same-key confirmation", verify(confirmData, nil, v.confirmSignature, v.confirmHash, [key], false) == key.id),
      ("allow-list selection", verify(authData, key.id, v.authSignature, v.authHash, [other, key], true) == key.id),
      ("presence required", verify(confirmData, nil, v.confirmSignature, v.confirmHash, [key], true) == nil),
      ("fresh challenge", verify(authData, key.id, v.authSignature, v.confirmHash, [key], true) == nil),
      ("unlisted CTAP status", YubikeyFailure.from(.timeout) == .ctap(0x05)),
    ]
    let failures = cases.filter { !$0.1 }.map { $0.0 }
    return ["passed": cases.count - failures.count, "failures": failures]
  }
}
#endif

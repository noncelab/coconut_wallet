import CoreNFC
import CryptoTokenKit
import Flutter
import Logging
import struct os.OSAllocatedUnfairLock
import UIKit
import YubiKit

enum YubikeyTransport: String { case nfc, usb }

struct YubikeyReader: Sendable {
  let card: any SmartCardConnection
  let transport: YubikeyTransport
}

// SDK 1.4.0 owns the Core NFC delegate. Its public SwiftLog factory observes this specific
// delegate callback without writing or forwarding any diagnostic message, metadata or APDU.
private struct NFCActivationObserver: LogHandler {
  var logLevel: Logger.Level
  var metadata: Logger.Metadata = [:]
  subscript(metadataKey key: String) -> Logger.Metadata.Value? {
    get { metadata[key] }
    set { metadata[key] = newValue }
  }
  let active: @MainActor @Sendable () -> Void

  func log(event: LogEvent) {
    guard event.function == "tagReaderSessionDidBecomeActive(_:)", event.message == "NFC reader session active" else { return }
    Task { @MainActor in active() }
  }
}

@MainActor
final class YubikeyMethodHandler: NSObject, @preconcurrency FlutterStreamHandler {
  private static let channelName = "onl.coconut.wallet/yubikey"
  private static let iosYubikeyUsbEnabled = true

  enum DiscoveryEvent { case waiting(YubikeyTransport), nfcEnded, cleanup(Task<Void, Never>) }
  typealias Ready = @MainActor @Sendable (DiscoveryEvent) -> Void
  typealias OpenConnection = @MainActor (String, ContinuousClock.Instant?, @escaping Ready) async throws -> YubikeyReader

  private final class Request {
    let ceremony: YubikeyCeremony
    let reply: FlutterResult
    let deadline: ContinuousClock.Instant
    var nfcDeadline: ContinuousClock.Instant?
    var nfcEnded = false
    var timer: Task<Void, Never>?
    var discovery: Task<YubikeyReader, Error>?
    var discoveryCleanup: Task<Void, Never>?
    var reader: YubikeyReader?
    var closeTask: Task<Void, Never>?
    var cancelCommand: (@Sendable () async -> Void)?
    var stopped: YubikeyFailure?
    var lastPhase: String?

    init(_ ceremony: YubikeyCeremony, reply: @escaping FlutterResult) {
      self.ceremony = ceremony
      self.reply = reply
      deadline = .now + ceremony.timeout
    }
    var effectiveDeadline: ContinuousClock.Instant { min(deadline, nfcDeadline ?? deadline) }
  }

  private let openConnection: OpenConnection
  private var events: FlutterEventSink?
  private var current: Request?
  private var worker: Task<Void, Never>?
  private var nextNfcSession: ContinuousClock.Instant?

  init(messenger: FlutterBinaryMessenger, openConnection: OpenConnection? = nil) {
    self.openConnection = openConnection ?? Self.open
    super.init()
    YubiKit.Logs.configure(logLevel: .warning)
    FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger).setMethodCallHandler {
      [weak self] call, reply in self?.handle(call, reply)
    }
    FlutterEventChannel(name: Self.channelName + "/events", binaryMessenger: messenger).setStreamHandler(self)
    for notification in [UIScene.didEnterBackgroundNotification, UIApplication.didEnterBackgroundNotification] {
      NotificationCenter.default.addObserver(self, selector: #selector(backgrounded(_:)), name: notification, object: nil)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.events = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    events = nil
    return nil
  }

  private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let id = args["requestId"] as? String
    switch call.method {
    #if YUBIKEY_DEBUG_FIXTURES
    case "debugRunFixtures":
      reply(YubikeyVerifier.debugRunFixtures())
    #endif
    case "capabilities":
      let nfc = NFCTagReaderSession.readingAvailable
      reply(["nfc": nfc, "nfcEnabled": nfc, "usb": Self.iosYubikeyUsbEnabled])
    case "cancel":
      guard let id, !id.isEmpty else { reply(Self.error(.invalidArgument, id: id)); return }
      if let current, current.ceremony.id == id { stop(current, .cancelled) }
      reply([String: Any]())
    case "register", "authenticate":
      guard current == nil else { reply(Self.error(.busy, id: id)); return }
      do {
        let request = Request(try YubikeyCeremony(method: call.method, arguments: args), reply: reply)
        current = request
        armTimer(request)
        // The reply releases the channel immediately. The next request waits for reader cleanup.
        let previous = worker
        worker = Task {
          await previous?.value
          guard current === request else { return }
          await run(request)
          await request.discoveryCleanup?.value
        }
      } catch { reply(Self.error(.invalidArgument, id: id)) }
    default: reply(FlutterMethodNotImplemented)
    }
  }

  private static func openNFC(_ message: String, after earliest: ContinuousClock.Instant?,
                              active: @escaping @MainActor @Sendable () -> Void) async throws -> YubikeyReader {
    if let earliest { try await Task.sleep(until: earliest, clock: .continuous) }
    try Task.checkCancellation()
    YubiKit.Logs.configure { label in
      NFCActivationObserver(logLevel: label == "com.yubico.YubiKit.NFC" ? .debug : .warning, active: active)
    }
    defer { YubiKit.Logs.configure(logLevel: .warning) }
    return YubikeyReader(card: try await NFCSmartCardConnection(alertMessage: message), transport: .nfc)
  }

  private static func open(_ message: String, after earliest: ContinuousClock.Instant?,
                           ready: @escaping Ready) async throws -> YubikeyReader {
    let nfc: NFCScan = { active in try await openNFC(message, after: earliest, active: active) }
    let usb: USBProbe = {
      guard let slot = try await USBSmartCardConnection.availableDevices(matching: "YubiKey").first else { return nil }
      ready(.waiting(.usb))
      return try await connectUSB(openSlot: { try await USBSmartCardConnection(slot: slot) }, slotPresent: {
        try await USBSmartCardConnection.availableDevices(matching: "YubiKey").contains(slot)
      })
    }
    let canReadUSB = iosYubikeyUsbEnabled && TKSmartCardSlotManager.default != nil
    return try await discover(nfc: NFCTagReaderSession.readingAvailable ? nfc : nil,
                              usb: canReadUSB ? usb : nil, ready: ready)
  }

  static func connectUSB(openSlot: () async throws -> any SmartCardConnection,
                         slotPresent: () async throws -> Bool) async throws -> YubikeyReader {
    do { return YubikeyReader(card: try await openSlot(), transport: .usb) }
    catch let error as SmartCardConnectionError {
      // SDK 1.4.0 has no underlying TKError when an enumerated slot disappears during getSlot.
      if case .setupFailed(_, nil) = error, (try? await slotPresent()) == false { throw YubikeyFailure.tagLost }
      throw error
    }
  }

  typealias NFCScan = @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) async throws -> YubikeyReader
  typealias USBProbe = @MainActor @Sendable () async throws -> YubikeyReader?

  static func discover(nfc: NFCScan?, usb: USBProbe?, ready: @escaping Ready) async throws -> YubikeyReader {
    try Task.checkCancellation()
    // YubiKit reads the current CCID slot names here without waiting for insertion.
    if let connected = try await usb?() { return connected }
    try Task.checkCancellation()
    guard let nfc else { throw YubikeyFailure.nfcUnavailable }
    guard let usb else { return try await nfc { ready(.waiting(.nfc)) } }

    typealias Scan = @MainActor @Sendable () async throws -> YubikeyReader
    var nfcActive = false
    let scanNFC: Scan = {
      defer { nfcActive = false }
      return try await nfc { nfcActive = true; ready(.waiting(.nfc)) }
    }
    let scanUSB: Scan = {
      while true {
        try await Task.sleep(for: .milliseconds(250))
        if nfcActive, let reader = try await usb() { return reader }
      }
    }
    typealias Outcome = Result<YubikeyReader, YubikeyFailure>
    func scanBoth(_ first: CheckedContinuation<Outcome, Never>) async {
      await withTaskGroup(of: (YubikeyTransport, Outcome).self) { group in
        for (transport, scan) in [(YubikeyTransport.nfc, scanNFC), (.usb, scanUSB)] {
          group.addTask { @MainActor @Sendable in
            do { return (transport, .success(try await scan())) }
            catch { return (transport, .failure(failure(error))) }
          }
        }
        var selected = false
        for await (transport, outcome) in group {
          if selected {
            if case .success(let other) = outcome { await other.card.close(error: nil) }
            continue
          }
          if transport == .usb, case .failure(let reason) = outcome, !Task.isCancelled,
             reason != .cancelled, reason != .timeout, reason != .tagLost { continue }
          selected = true
          group.cancelAll()
          if transport == .usb, case .success = outcome { ready(.nfcEnded) }
          // Hand off the first result while the group drains cancelled platform callbacks.
          first.resume(returning: outcome)
        }
      }
    }

    // Cancellation may run on another executor before the scanner task is installed.
    let cleanup = OSAllocatedUnfairLock(initialState: Task<Void, Never>?.none)
    let result: Outcome = await withTaskCancellationHandler {
      await withCheckedContinuation { first in
        let scans = Task { await scanBoth(first) }
        cleanup.withLock { $0 = scans }
        ready(.cleanup(scans))
        if Task.isCancelled { scans.cancel() }
      }
    } onCancel: {
      cleanup.withLock { $0 }?.cancel()
    }
    return try result.get()
  }

  private func armTimer(_ request: Request) {
    request.timer?.cancel()
    let deadline = request.effectiveDeadline
    request.timer = Task {
      do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
      stop(request, .timeout)
    }
  }

  private func ready(_ request: Request, _ event: DiscoveryEvent) {
    if case .cleanup(let task) = event {
      request.discoveryCleanup = task
      return
    }
    guard current === request, request.reader == nil else { return }
    switch event {
    case .waiting(.nfc) where request.nfcDeadline == nil && !request.nfcEnded:
      request.nfcDeadline = .now + .seconds(60)
      armTimer(request)
    case .nfcEnded:
      request.nfcEnded = true
      nextNfcSession = .now + .seconds(2)
      request.nfcDeadline = nil
      armTimer(request)
    default: break
    }
    emit("waiting", request)
  }

  private func run(_ request: Request) async {
    do {
      try check(request)
      let discovery = Task {
        try await openConnection(request.ceremony.alertWaiting, nextNfcSession) { self.ready(request, $0) }
      }
      request.discovery = discovery
      let reader = try await discovery.value
      request.discovery = nil
      if let reason = stopReason(request) {
        // Discovery can deliver a tag as cancellation reaches the SDK. The pre-tap failure belongs to Dart.
        stop(request, reason)
        await reader.card.close(error: nil)
        if reader.transport == .nfc || request.nfcDeadline != nil { nextNfcSession = .now + .seconds(2) }
        return
      }
      // A tag can be detected before the delegate callback reaches the main actor.
      ready(request, .waiting(reader.transport))
      request.reader = reader
      if reader.transport == .usb, request.nfcEnded || request.nfcDeadline != nil {
        nextNfcSession = .now + .seconds(2)
        request.nfcDeadline = nil
        armTimer(request)
      }
      try check(request)
      emit("connected", request)
      Task {
        let error = await reader.card.waitUntilClosed()
        guard current === request, request.closeTask == nil else { return }
        let disconnected = error.map(Self.failure) ?? (reader.transport == .usb ? .tagLost : .cancelled)
        stop(request, stopReason(request) ?? disconnected)
      }
      if reader.transport == .nfc {
        await reader.card.nfcConnection?.setAlertMessage(request.ceremony.alertReading)
        try check(request)
        emit("reading", request)
      }
      var value = try await request.ceremony.perform(on: reader, check: { try self.check(request) }) { cancel in
        request.cancelCommand = cancel
        if reader.transport == .usb { self.emit("touchRequired", request) }
      }
      try check(request)
      close(request, failure: nil)
      value["requestId"] = request.ceremony.id
      value["transport"] = reader.transport.rawValue
      complete(request, value)
    } catch {
      // The recorded stop reason wins over SDK errors and late successful commands.
      let reason = stopReason(request) ?? Self.failure(error)
      stop(request, reason)
      close(request, failure: reason)
    }
    await request.closeTask?.value
    // A cancelled discovery may already have asked Core NFC to begin without reporting activation.
    if request.nfcDeadline != nil || request.reader?.transport == .nfc ||
        (request.discovery != nil && NFCTagReaderSession.readingAvailable) {
      nextNfcSession = .now + .seconds(2)
    }
  }

  private func check(_ request: Request) throws {
    if let reason = stopReason(request) { throw reason }
  }

  private func stopReason(_ request: Request) -> YubikeyFailure? {
    if let stopped = request.stopped { return stopped }
    if current !== request || UIApplication.shared.applicationState == .background { return .cancelled }
    return ContinuousClock.now >= request.effectiveDeadline ? .timeout : nil
  }

  @objc private func backgrounded(_ notification: Notification) {
    if let current { stop(current, .cancelled) }
  }

  private func stop(_ request: Request, _ failure: YubikeyFailure) {
    guard current === request else { return }
    request.stopped = failure
    request.discovery?.cancel()
    close(request, failure: failure)
    complete(request, Self.error(failure, id: request.ceremony.id))
  }

  private func close(_ request: Request, failure: YubikeyFailure?) {
    guard let reader = request.reader, request.closeTask == nil else { return }
    request.closeTask = Task {
      if failure != nil {
        await request.cancelCommand?()
        let error = NSError(domain: Self.channelName, code: 1,
                            userInfo: [NSLocalizedDescriptionKey: request.ceremony.alertFailed])
        await reader.card.close(error: error)
      } else if let nfc = reader.card.nfcConnection {
        await nfc.close(message: request.ceremony.alertDone)
      } else {
        await reader.card.close(error: nil)
      }
    }
  }

  private func complete(_ request: Request, _ value: Any) {
    guard current === request else { return }
    request.timer?.cancel()
    current = nil
    request.reply(value)
  }

  private func emit(_ phase: String, _ request: Request) {
    guard current === request, request.lastPhase != phase else { return }
    request.lastPhase = phase
    var event = ["requestId": request.ceremony.id, "phase": phase]
    event["transport"] = request.reader?.transport.rawValue
    events?(event)
  }

  private static func error(_ failure: YubikeyFailure, id: String?) -> FlutterError {
    var details = [String: Any]()
    details["requestId"] = id
    if case .unsupported(let reason) = failure { details["reason"] = reason }
    if case .ctap(let status) = failure { details["ctap"] = Int(status) }
    return FlutterError(code: failure.code, message: nil, details: details)
  }

  private static func failure(_ error: Error) -> YubikeyFailure {
    if let failure = error as? YubikeyFailure { return failure }
    if error is CancellationError { return .cancelled }
    if let nfc = error as? NFCReaderError {
      switch nfc.code {
      case .readerSessionInvalidationErrorUserCanceled: return .cancelled
      case .readerSessionInvalidationErrorSessionTimeout: return .timeout
      case .readerErrorUnsupportedFeature, .readerErrorRadioDisabled: return .nfcUnavailable
      case .readerTransceiveErrorTagConnectionLost, .readerTransceiveErrorTagNotConnected,
           .readerTransceiveErrorRetryExceeded, .readerTransceiveErrorSessionInvalidated: return .tagLost
      default: return .internalError
      }
    }
    if let token = error as? TKError {
      switch token.code {
      case .communicationError, .objectNotFound, .tokenNotFound: return .tagLost
      case .canceledByUser: return .cancelled
      default: return .internalError
      }
    }
    if let connection = error as? SmartCardConnectionError {
      switch connection {
      case .cancelled, .cancelledByUser: return .cancelled
      case .unsupported: return .nfcUnavailable
      case .connectionLost: return .tagLost
      case .transmitFailed(_, let cause): return cause.map(failure) ?? .tagLost
      case .setupFailed(_, let cause): return cause.map(failure) ?? .internalError
      case .malformedData: return .invalidResponse
      default: return .internalError
      }
    }
    if let management = error as? ManagementSessionError, case .connectionError(let cause, _) = management {
      return failure(cause)
    }
    guard let session = error as? CTAP2.SessionError else { return .internalError }
    switch session {
    case .connectionError(let cause, _): return failure(cause)
    case .timeout: return .timeout
    case .ctapError(let status, _): return YubikeyFailure.from(status)
    case .responseParseError, .cborError, .dataProcessingError, .cryptoError: return .invalidResponse
    default: return .internalError
    }
  }
}

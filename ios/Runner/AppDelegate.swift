import UIKit
import Flutter
import UserNotifications
import LocalAuthentication

@main
@objc class AppDelegate: FlutterAppDelegate {
    private(set) lazy var flutterEngine = FlutterEngine(name: "coconut-wallet")
    private var osMethodChannel: FlutterMethodChannel?
    private var pendingBitcoinUri: String?
    private var bitbox02Handler: Bitbox02MethodHandler?
    private let deviceDekKeystore = DeviceDekKeystore()
    private let deviceDekQueue = DispatchQueue(label: "onl.coconut.wallet.device-dek")
    private var yubikeyHandler: YubikeyMethodHandler?
    private var trezorHandler: TrezorMethodHandler?
    private var recoveryShareBackground: NSObjectProtocol?
    private var recoveryShareDisconnect: NSObjectProtocol?
    private var recoveryShareLeft = false
    private var recoveryShareWaiting: FlutterResult?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    excludeAppDataFromBackup()
    guard flutterEngine.run() else {
      return false
    }
    GeneratedPluginRegistrant.register(with: flutterEngine)
    configurePlatformChannels(messenger: flutterEngine.binaryMessenger)
    // 모으기 알림(flutter_local_notifications): 앱이 앞에 있을 때도 알림을 보여 주고 탭을 앱으로 넘긴다.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate

    if let url = launchOptions?[.url] as? URL {
      handleBitcoinUri(url, notifyDart: false)
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // 지갑 데이터만 새 기기로 옮겨지고 이를 푸는 Secure Enclave 키는 남지 않으므로 백업과 기기 이전에서 제외
  private func excludeAppDataFromBackup() {
    let fileManager = FileManager.default
    for directory in [FileManager.SearchPathDirectory.documentDirectory, .applicationSupportDirectory] {
      guard var url = try? fileManager.url(for: directory, in: .userDomainMask, appropriateFor: nil, create: true) else {
        continue
      }
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
    }
  }

  func configurePlatformChannels(messenger: FlutterBinaryMessenger) {
    osMethodChannel = FlutterMethodChannel(
      name: "onl.coconut.wallet/os",
      binaryMessenger: messenger
    )

    osMethodChannel?.setMethodCallHandler { [weak self] (call: FlutterMethodCall, result: @escaping FlutterResult) in
      if call.method == "getInitialBitcoinUri" || call.method == "getPendingBitcoinUri" {
        result(self?.pendingBitcoinUri)
        self?.pendingBitcoinUri = nil
      } else if call.method == "isDevicePasscodeSet" {
        let context = LAContext()
        var error: NSError?
        result(context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error))
      } else if call.method == "getRegionCode" {
        // 설정 > 일반 > 언어 및 지역의 '지역'. 언어 목록과 따로 고르므로 Flutter locale의 지역과 다를 수 있다.
        if #available(iOS 16, *) {
          result(Locale.current.region?.identifier)
        } else {
          result(Locale.current.regionCode)
        }
      } else if call.method == "openDeviceSecuritySettings" {
        // iOS는 화면 잠금 설정으로 이동하는 공식 URL을 제공하지 않는다.
        // 지원되는 기기에서는 암호 설정 화면을 열고, 실패하면 앱 설정 화면을 연다.
        let passcodeSettingsURL = URL(string: "App-Prefs:root=TOUCHID_PASSCODE")
        let fallbackURL = URL(string: UIApplication.openSettingsURLString)
        guard let passcodeSettingsURL else {
          result(false)
          return
        }

        UIApplication.shared.open(passcodeSettingsURL, options: [:]) { success in
          guard !success, let fallbackURL else {
            result(success)
            return
          }
          UIApplication.shared.open(fallbackURL, options: [:]) { fallbackSuccess in
            result(fallbackSuccess)
          }
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let deviceDekChannel = FlutterMethodChannel(
      name: "onl.coconut.wallet/device-dek",
      binaryMessenger: messenger
    )
    deviceDekChannel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "KEYSTORE_UNAVAILABLE", message: "Device keystore is unavailable", details: nil))
        return
      }
      self.deviceDekQueue.async {
        do {
          if call.method == "getAliases" {
            let aliases = try self.deviceDekKeystore.getAliases()
            DispatchQueue.main.async { result(aliases) }
            return
          }
          guard let arguments = call.arguments as? [String: Any],
                let alias = arguments["alias"] as? String else {
            DispatchQueue.main.async {
              result(FlutterError(code: "INVALID_ARGUMENT", message: "alias is required", details: nil))
            }
            return
          }
          switch call.method {
          case "wrap":
            guard let data = (arguments["plaintext"] as? FlutterStandardTypedData)?.data else {
              throw NSError(domain: "DeviceDekKeystore", code: 3)
            }
            do {
              let ciphertext = try self.deviceDekKeystore.wrap(alias: alias, plaintext: data)
              DispatchQueue.main.async {
                result([
                  "ciphertext": FlutterStandardTypedData(bytes: ciphertext),
                  "protection": "iosSecureEnclave",
                ])
              }
            } catch {
              DispatchQueue.main.async {
                result(FlutterError(
                  code: "HARDWARE_UNAVAILABLE",
                  message: error.localizedDescription,
                  details: nil
                ))
              }
            }
          case "unwrap":
            guard let data = (arguments["ciphertext"] as? FlutterStandardTypedData)?.data else {
              throw NSError(domain: "DeviceDekKeystore", code: 4)
            }
            let plaintext = try self.deviceDekKeystore.unwrap(
              alias: alias,
              ciphertext: data
            )
            DispatchQueue.main.async {
              result(FlutterStandardTypedData(bytes: plaintext))
            }
          case "delete":
            try self.deviceDekKeystore.delete(alias: alias)
            DispatchQueue.main.async { result(nil) }
          default:
            DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
          }
        } catch is DeviceDekKeyNotFoundError {
          DispatchQueue.main.async {
            result(FlutterError(code: "KEY_NOT_FOUND", message: "Device key not found", details: nil))
          }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(
              code: "KEYSTORE_FAILED",
              message: error.localizedDescription,
              details: nil
            ))
          }
        }
      }
    }

    bitbox02Handler = Bitbox02MethodHandler(messenger: messenger)
    trezorHandler = TrezorMethodHandler(messenger: messenger)
    yubikeyHandler = YubikeyMethodHandler(messenger: messenger)

    FlutterMethodChannel(
      name: "onl.coconut.wallet/yubikey/recovery-share",
      binaryMessenger: messenger
    ).setMethodCallHandler { [weak self] call, result in
      guard let self else { result(false); return }
      switch call.method {
      case "begin":
        guard self.recoveryShareBackground == nil,
              let scene = self.window?.windowScene,
              scene.activationState == .foregroundActive else {
          result(false)
          return
        }
        self.recoveryShareLeft = false
        self.recoveryShareBackground = NotificationCenter.default.addObserver(
          forName: UIScene.didEnterBackgroundNotification, object: scene, queue: .main
        ) { [weak self] _ in self?.leaveRecoveryShare() }
        self.recoveryShareDisconnect = NotificationCenter.default.addObserver(
          forName: UIScene.didDisconnectNotification, object: scene, queue: .main
        ) { [weak self] _ in self?.leaveRecoveryShare() }
        result(true)
      case "didLeave":
        if self.recoveryShareBackground == nil || self.recoveryShareLeft {
          result(true)
        } else if self.recoveryShareWaiting != nil {
          result(FlutterError(code: "BUSY", message: nil, details: nil))
        } else {
          self.recoveryShareWaiting = result
        }
      case "end":
        let stayed = self.recoveryShareBackground != nil && !self.recoveryShareLeft
        if let observer = self.recoveryShareBackground { NotificationCenter.default.removeObserver(observer) }
        if let observer = self.recoveryShareDisconnect { NotificationCenter.default.removeObserver(observer) }
        self.recoveryShareBackground = nil
        self.recoveryShareDisconnect = nil
        self.recoveryShareWaiting?(!stayed)
        self.recoveryShareWaiting = nil
        result(stayed)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func leaveRecoveryShare() {
    recoveryShareLeft = true
    recoveryShareWaiting?(true)
    recoveryShareWaiting = nil
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey : Any] = [:]
  ) -> Bool {
    guard handleBitcoinUri(url) else {
      return super.application(app, open: url, options: options)
    }
    return true
  }

  @discardableResult
  func handleBitcoinUri(_ url: URL, notifyDart: Bool = true) -> Bool {
    guard url.scheme?.lowercased() == "bitcoin" else {
      return false
    }
    let uri = url.absoluteString
    pendingBitcoinUri = uri
    if notifyDart {
      osMethodChannel?.invokeMethod("onBitcoinUri", arguments: uri)
    }
    return true
  }

}

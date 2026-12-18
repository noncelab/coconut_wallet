package onl.coconut.wallet

import android.content.ComponentName
import android.app.KeyguardManager
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import io.flutter.embedding.android.FlutterView

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "onl.coconut.wallet/os"
    private val CHANNEL_EVENT_ICON = "onl.coconut.wallet/app-event-icon"
    private val CHANNEL_OPEN_APP_SETTINGS = "app-settings"
    private val CHANNEL_BITBOX02 = "bitbox02"
    private val CHANNEL_DEVICE_DEK = "onl.coconut.wallet/device-dek"
    private val CHANNEL_ARK_SYNC_SCHEDULE = "onl.coconut.wallet/ark-sync-schedule"
    private var osChannel: MethodChannel? = null
    private var pendingBitcoinUri: String? = null
    private var bitbox02Handler: Bitbox02MethodHandler? = null
    private var trezorHandler: TrezorMethodHandler? = null
    
    // Activity Alias 이름 (AndroidManifest.xml과 일치해야 함)
    private val EVENT_ICON_ALIAS = "onl.coconut.wallet.MainActivityEventIcon"
    private val MAIN_ACTIVITY = "onl.coconut.wallet.MainActivity"
    private val LIGHTNING_LINK_ALIAS = "onl.coconut.wallet.LightningLinkAlias"

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        osChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        pendingBitcoinUri = extractBitcoinUri(intent)

        osChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getPlatformVersion") {
                val version = Build.VERSION.RELEASE
                result.success(version)
            } else if(call.method == "getSdkVersion"){
                result.success(Build.VERSION.SDK_INT)
            } else if(call.method == "isDevicePasscodeSet"){
                val keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
                result.success(keyguardManager.isDeviceSecure)
            } else if(call.method == "openDeviceSecuritySettings"){
                try {
                    startActivity(Intent(DevicePolicyManager.ACTION_SET_NEW_PASSWORD))
                } catch (_: Exception) {
                    startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
                }
                result.success(null)
            } else if(call.method == "setLightningLinksEnabled"){
                val enabled = call.arguments as? Boolean ?: false
                packageManager.setComponentEnabledSetting(
                    ComponentName(this, LIGHTNING_LINK_ALIAS),
                    if (enabled) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP
                )
                result.success(null)
            } else if(call.method == "getInitialBitcoinUri" || call.method == "getPendingBitcoinUri"){
                result.success(pendingBitcoinUri)
                pendingBitcoinUri = null
            }
            else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_EVENT_ICON).setMethodCallHandler { call, result ->
            when (call.method) {
                "changeAppEventIcon" -> {
                    val args = call.arguments as? Map<*, *>
                    val appEventIconChange = args?.get("app_event_icon_change") as? Boolean
                    
                    if (appEventIconChange == null) {
                        result.error(
                            "INVALID_ARGUMENT",
                            "app_event_icon_change must be a boolean",
                            null
                        )
                        return@setMethodCallHandler
                    }
                    
                    try {
                        changeAppIcon(appEventIconChange)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error(
                            "ICON_CHANGE_FAILED",
                            e.message ?: "Failed to change app icon",
                            null
                        )
                    }
                }
                "getCurrentIconName" -> {
                    try {
                        val currentIconName = getCurrentIconName()
                        result.success(currentIconName)
                    } catch (e: Exception) {
                        result.error(
                            "GET_ICON_FAILED",
                            e.message ?: "Failed to get current icon name",
                            null
                        )
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
        bitbox02Handler = Bitbox02MethodHandler(this, flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_DEVICE_DEK,
        ).setMethodCallHandler(DeviceDekKeystoreHandler())
        trezorHandler = TrezorMethodHandler(this, this, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_ARK_SYNC_SCHEDULE).setMethodCallHandler { call, result ->
            when (call.method) {
                "schedule" -> {
                    ArkSyncWorker.schedule(applicationContext, call.argument<Int>("minutes"))
                    result.success(null)
                }
                "cancel" -> {
                    ArkSyncWorker.cancel(applicationContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_OPEN_APP_SETTINGS).setMethodCallHandler { call, result ->
            if (call.method == "openAppSettings") {
                val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                intent.data = Uri.parse("package:" + applicationContext.packageName)
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                result.success(null)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        val bitcoinUri = extractBitcoinUri(intent) ?: return
        pendingBitcoinUri = bitcoinUri
        osChannel?.invokeMethod("onBitcoinUri", bitcoinUri)
    }
    
    /**
     * 앱 아이콘 변경
     * @param enableEventIcon true면 이벤트 아이콘 활성화, false면 기본 아이콘으로 복구
     */
    private fun changeAppIcon(enableEventIcon: Boolean) {
        val packageManager = packageManager
        val eventIconComponent = ComponentName(this, EVENT_ICON_ALIAS)
        val mainActivityComponent = ComponentName(this, MAIN_ACTIVITY)
        
        if (enableEventIcon) {
            // 이벤트 아이콘 활성화: MainActivity 비활성화, MainActivityEventIcon 활성화
            packageManager.setComponentEnabledSetting(
                mainActivityComponent,
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP
            )
            packageManager.setComponentEnabledSetting(
                eventIconComponent,
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP
            )
        } else {
            // 기본 아이콘으로 복구: MainActivityEventIcon 비활성화, MainActivity 활성화
            packageManager.setComponentEnabledSetting(
                eventIconComponent,
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP
            )
            packageManager.setComponentEnabledSetting(
                mainActivityComponent,
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP
            )
        }
    }
    
    /**
     * 현재 활성화된 아이콘 이름 반환
     * @return 현재 활성화된 아이콘 이름 (이벤트 아이콘이면 "birthday", 기본이면 null)
     */
    private fun getCurrentIconName(): String? {
        val packageManager = packageManager
        val eventIconComponent = ComponentName(this, EVENT_ICON_ALIAS)
        
        val state = packageManager.getComponentEnabledSetting(eventIconComponent)
        return if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
            "birthday"
        } else {
            null
        }
    }

    // 다른 앱 키보드 애니메이션 중 복귀 시 엔진에 남는 키보드 높이 보정
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        val flutterView = findFlutterView(window.decorView) ?: return
        val insets = flutterView.rootWindowInsets ?: return
        if (insets.isVisible(WindowInsets.Type.ime())) return
        flutterView.requestApplyInsets()
    }

    private fun findFlutterView(view: View): FlutterView? {
        if (view is FlutterView) return view
        if (view !is ViewGroup) return null
        for (i in 0 until view.childCount) {
            findFlutterView(view.getChildAt(i))?.let { return it }
        }
        return null
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        trezorHandler?.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        trezorHandler?.dispose()
        trezorHandler = null
        super.onDestroy()
    }

    private fun extractBitcoinUri(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null

        val dataString = intent.dataString ?: return null
        return if (dataString.startsWith("bitcoin:", ignoreCase = true) ||
            dataString.startsWith("lightning:", ignoreCase = true)) {
            dataString
        } else {
            null
        }
    }
}

package onl.coconut.wallet

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.nfc.NfcAdapter
import android.nfc.tech.IsoDep
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import com.yubico.yubikit.android.YubiKitManager
import com.yubico.yubikit.android.transport.nfc.NfcConfiguration
import com.yubico.yubikit.android.transport.nfc.NfcNotAvailable
import com.yubico.yubikit.android.transport.nfc.NfcYubiKeyDevice
import com.yubico.yubikit.android.transport.usb.DeviceFilter
import com.yubico.yubikit.android.transport.usb.UsbConfiguration
import com.yubico.yubikit.android.transport.usb.UsbYubiKeyDevice
import com.yubico.yubikit.android.ui.OtpKeyListener
import com.yubico.yubikit.core.UsbPid
import com.yubico.yubikit.core.YubiKeyDevice
import com.yubico.yubikit.core.application.CommandState
import com.yubico.yubikit.core.application.CommandState.STATUS_PROCESSING
import com.yubico.yubikit.core.application.CommandState.STATUS_UPNEEDED
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/**
 * YubiKey FIDO2 channel (plan/CHANNEL-CONTRACT.md v2): one request at a time, NFC and USB discovery together, the first
 * key wins. Request state lives on the main thread. Key I/O ([YubiKeyCeremony]) runs on one [io] thread, so a request
 * that starts while the previous one is still closing waits for it instead of sharing the key.
 */
class YubiKeyMethodHandler(private val activity: FragmentActivity, engine: FlutterEngine) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler, LifecycleEventObserver {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val yubiKit = YubiKitManager(activity)
    private val methods = MethodChannel(engine.dartExecutor.binaryMessenger, "onl.coconut.wallet/yubikey")
    private val events = EventChannel(engine.dartExecutor.binaryMessenger, "onl.coconut.wallet/yubikey/events")
    private val usbHost = activity.packageManager.hasSystemFeature(PackageManager.FEATURE_USB_HOST)
    private val debuggable = activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
    private var sink: EventChannel.EventSink? = null
    @Volatile private var op: Op? = null // also read by discovery callbacks to tag a key with its request
    private var nfcOn = false
    private var nfcReader = 0 // the reader mode started last; a callback from an earlier one is dropped
    private var usbOn = false
    private var permissionReceiverOn = false
    private var permissionRequests = 0
    private var recentsProtected = false
    private val heldTags = mutableSetOf<NfcYubiKeyDevice>() // used NFC keys not yet lifted: reader mode stays on

    // A plugged-in YubiKey is also a USB keyboard: a touch outside a request types an OTP + Enter into the app.
    // Drop key events from Yubico devices app-wide; other keyboards are untouched. The OTP is never forwarded or logged.
    private val otpBlocker = OtpKeyListener(object : OtpKeyListener.OtpListener {
        override fun onCaptureStarted() = Unit
        override fun onCaptureComplete(capture: String) = Unit
    })

    private val usbPermission = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val o = op ?: return
            val device = o.pendingUsb ?: return
            // Only this request's own dialog for this device: an earlier request's answer may still arrive.
            @Suppress("DEPRECATION")
            val answered = intent.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE)
            val token = intent.getIntExtra(EXTRA_TOKEN, 0)
            if (token != o.permissionToken || answered?.deviceName != device.usbDevice.deviceName) return
            o.pendingUsb = null
            when {
                // The dialog may outlive the app's foreground; a request never goes on in the background.
                !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) -> complete(o, YubiKeyError("CANCELLED"))
                device.hasPermission() -> claim(o, device)
                else -> complete(o, YubiKeyError("USB_PERMISSION_DENIED"))
            }
        }
    }

    init {
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
        activity.lifecycle.addObserver(this)
    }

    private inner class Op(val ceremony: YubiKeyCeremony, val result: MethodChannel.Result) {
        var device: YubiKeyDevice? = null
        var transport: String? = null
        var pendingUsb: UsbYubiKeyDevice? = null
        var permissionToken = 0
        var phase: String? = null
        @Volatile var done = false // the one reply was sent; read by the io thread before every key command
        val deadline = Runnable { complete(this, YubiKeyError("TIMEOUT")) }
        val state = CommandState() // The SDK uses this for cancellation; the transport reader reports status.
        private var lastKeepAlive: Byte = 0

        fun reportKeepAlive(status: Byte) {
            if (status == lastKeepAlive || (status != STATUS_PROCESSING && status != STATUS_UPNEEDED)) return
            lastKeepAlive = status
            if (debuggable) Log.d(TAG, "keepalive $status")
            if (status == STATUS_UPNEEDED) main.post { if (transport == "usb") emit(this, "touchRequired") }
        }
    }

    fun onKeyEvent(event: KeyEvent): Boolean = otpBlocker.onKeyEvent(event)

    fun restoreRecentsIfIdle() {
        if (!recentsProtected || op != null || !activity.hasWindowFocus() ||
            !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.setRecentsScreenshotEnabled(true)
        } else {
            activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        recentsProtected = false
    }

    private fun protectRecents() {
        if (recentsProtected) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.setRecentsScreenshotEnabled(false)
        } else {
            val secure = WindowManager.LayoutParams.FLAG_SECURE
            if (activity.window.attributes.flags and secure != 0) return
            activity.window.addFlags(secure)
        }
        recentsProtected = true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> {
                val nfc = NfcAdapter.getDefaultAdapter(activity)
                result.success(mapOf("nfc" to (nfc != null), "nfcEnabled" to (nfc?.isEnabled == true), "usb" to usbHost))
            }
            "register", "authenticate" -> start(call, result)
            "cancel" -> {
                val id = call.argument<Any>("requestId")
                op?.takeIf { it.ceremony.requestId == id }?.let { complete(it, YubiKeyError("CANCELLED")) }
                result.success(emptyMap<String, Any>())
            }
            "debugRunFixtures" -> runFixtures(result)
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onStateChanged(source: LifecycleOwner, event: Lifecycle.Event) {
        when (event) {
            Lifecycle.Event.ON_RESUME -> {
                restoreRecentsIfIdle()
                startNfc()
            }
            Lifecycle.Event.ON_PAUSE -> stopNfc() // reader mode needs a resumed activity; it restarts on resume
            // Really in the background: CANCELLED. Not while Android's USB permission dialog is up.
            Lifecycle.Event.ON_STOP -> op?.takeIf { it.pendingUsb == null }?.let { complete(it, YubiKeyError("CANCELLED")) }
            Lifecycle.Event.ON_DESTROY -> dispose()
            else -> Unit
        }
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Any>("requestId") as? String
        fun reject(code: String) = result.error(code, null, id?.let { mapOf("requestId" to it) })
        if (op != null) return reject("BUSY")
        val ceremony = try {
            YubiKeyCeremony.parse(call.method, call.arguments as Map<*, *>, { Base64.decode(it, Base64.NO_WRAP) }, ::b64)
        } catch (_: Exception) {
            return reject("INVALID_ARGUMENT")
        }
        // Contract: background is CANCELLED, also for a request that arrives while the app is stopped.
        if (!activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return reject("CANCELLED")
        if (NfcAdapter.getDefaultAdapter(activity)?.isEnabled != true && !usbHost) return reject("NFC_UNAVAILABLE")
        val o = Op(ceremony, result)
        op = o
        // Overview can use the last Flutter frame before Dart paints its privacy screen.
        protectRecents()
        main.postDelayed(o.deadline, ceremony.timeoutMs)
        if (usbHost) {
            usbOn = true // before starting, so complete() also stops a discovery that failed halfway
            try {
                val config = UsbConfiguration().handlePermissions(false).setDeviceFilter(KNOWN_KEYS)
                yubiKit.startUsbDiscovery(config) { device -> main.post { found(o, device) } }
            } catch (_: Exception) {
                return complete(o, YubiKeyError("INTERNAL"))
            }
        }
        startNfc()
        if (usbOn || nfcOn) emit(o, "waiting")
    }

    private fun startNfc() {
        val o = op
        if (nfcOn) return
        if (o == null || !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) return
        try {
            // Reader mode may outlive a request (heldTags), so a tag belongs to the request current when it was found,
            // and only a reader that is still on delivers it.
            val reader = ++nfcReader
            yubiKit.startNfcDiscovery(NfcConfiguration().timeout(15_000).skipNdefCheck(true), activity) { device ->
                val owner = op
                main.post { if (reader == nfcReader && nfcOn) found(owner, device) }
            }
            nfcOn = true
            if (o.device == null) emit(o, "waiting")
        } catch (_: NfcNotAvailable) {
            // No NFC or switched off: USB keeps waiting, and Dart explains with capabilities().
        }
    }

    private fun stopNfc() {
        if (!nfcOn) return
        yubiKit.stopNfcDiscovery(activity)
        nfcOn = false
        heldTags.clear()
    }

    /**
     * A key from discovery started by (USB) or current at (NFC) [owner]. A stale callback never opens a key, and
     * neither does one in the background, where a request lives on only for a USB permission dialog.
     */
    private fun found(owner: Op?, device: YubiKeyDevice) {
        val o = op ?: return
        if (o !== owner || o.device != null || o.done) return
        if (!activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return
        when {
            device is NfcYubiKeyDevice && IsoDep.get(device.tag) == null -> Unit // not ISO-DEP (e.g. a transit card)
            device is UsbYubiKeyDevice && !device.hasPermission() -> askUsbPermission(o, device)
            else -> claim(o, device)
        }
    }

    private fun askUsbPermission(o: Op, device: UsbYubiKeyDevice) {
        if (o.pendingUsb != null) return
        o.pendingUsb = device
        o.permissionToken = ++permissionRequests
        if (!permissionReceiverOn) {
            val filter = IntentFilter(ACTION_USB_PERMISSION)
            ContextCompat.registerReceiver(activity, usbPermission, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
            permissionReceiverOn = true
        }
        // One request code per dialog keeps each PendingIntent, and the token in it, separate.
        val intent = PendingIntent.getBroadcast(
            activity,
            o.permissionToken,
            Intent(ACTION_USB_PERMISSION).setPackage(activity.packageName).putExtra(EXTRA_TOKEN, o.permissionToken),
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        (activity.getSystemService(Context.USB_SERVICE) as UsbManager).requestPermission(device.usbDevice, intent)
    }

    private fun claim(o: Op, device: YubiKeyDevice) {
        o.device = device
        o.pendingUsb = null // a USB permission answer no longer matters
        o.transport = if (device is NfcYubiKeyDevice) "nfc" else "usb"
        if (device is NfcYubiKeyDevice) heldTags += device
        emit(o, "connected")
        if (device is NfcYubiKeyDevice) emit(o, "reading")
        io.execute {
            val outcome: Any = try {
                // Checked before every key command: once the request was answered nothing more reaches the key.
                val r = o.ceremony.perform(device, o.state, o::reportKeepAlive) { if (o.done) throw YubiKeyError("CANCELLED") }
                mapOf(
                    "requestId" to o.ceremony.requestId,
                    "credentialId" to b64(r.credentialId),
                    "signCount" to r.signCount,
                    "transport" to o.transport,
                ) + (r.publicKeyCose?.let { mapOf("publicKeyCose" to b64(it)) } ?: emptyMap())
            } catch (e: Throwable) {
                when {
                    e is YubiKeyError -> e
                    e is IOException -> YubiKeyError("TAG_LOST") // NFC lifted or USB pulled mid-request
                    // A tag that left the field: Android's IsoDep throws SecurityException "Tag ... is out of date".
                    e is SecurityException && device is NfcYubiKeyDevice -> YubiKeyError("TAG_LOST")
                    else -> YubiKeyError("INTERNAL")
                }
            }
            main.post { keyDone(o, outcome) }
        }
    }

    // ---- completion (main thread) ----

    private fun keyDone(o: Op, outcome: Any) {
        complete(o, outcome) // no-op if cancel, timeout or background answered first: that reason wins
        val nfc = o.device as? NfcYubiKeyDevice ?: return
        // The result is already back; reader mode stays on until the key leaves, or Android may open the key's
        // NDEF (OTP) link. It never holds up a reply, and later requests keep it on too.
        try {
            nfc.remove { main.post { lifted(nfc) } }
        } catch (_: RejectedExecutionException) {
            lifted(nfc) // NFC discovery already stopped (activity paused)
        }
    }

    private fun lifted(tag: NfcYubiKeyDevice) {
        heldTags -= tag
        if (op == null && heldTags.isEmpty()) stopNfc()
    }

    private fun complete(o: Op, outcome: Any) {
        if (o.done || op !== o) return
        o.done = true
        op = null
        restoreRecentsIfIdle()
        main.removeCallbacks(o.deadline)
        o.state.cancel() // ends a command still waiting for a touch; no effect once it returned
        if (outcome is YubiKeyError) {
            val details = mutableMapOf<String, Any>("requestId" to o.ceremony.requestId)
            outcome.reason?.let { details["reason"] = it }
            outcome.ctap?.let { details["ctap"] = it }
            o.result.error(outcome.code, null, details)
        } else {
            o.result.success(outcome)
        }
        if (debuggable) Log.d(TAG, "done ${(outcome as? YubiKeyError)?.code ?: "ok"} ${o.transport ?: ""}")
        if (usbOn) {
            yubiKit.stopUsbDiscovery()
            usbOn = false
        }
        if (permissionReceiverOn) {
            activity.unregisterReceiver(usbPermission)
            permissionReceiverOn = false
        }
        if (heldTags.isEmpty()) stopNfc() // a used NFC key keeps reader mode on until it is lifted (lifted())
    }

    private fun emit(o: Op, phase: String) {
        if (op !== o || o.done || o.phase == phase) return
        o.phase = phase
        if (debuggable) Log.d(TAG, "phase $phase ${o.transport ?: ""}")
        val event = mutableMapOf<String, Any>("requestId" to o.ceremony.requestId, "phase" to phase)
        o.transport?.let { event["transport"] = it }
        sink?.success(event)
    }

    private fun runFixtures(result: MethodChannel.Result) {
        // Debug builds only: YubiKeyFixtures.kt (src/debug) and the shared vectors (debug assets) are not in profile
        // or release, which answer notImplemented.
        val run = if (!debuggable) null else try {
            Class.forName("onl.coconut.wallet.YubiKeyFixturesKt")
                .getMethod("runYubiKeyFixtures", String::class.java, Function1::class.java, Function1::class.java)
        } catch (_: ReflectiveOperationException) {
            null
        }
        if (run == null) return result.notImplemented()
        io.execute {
            val value = try {
                val decode: (String) -> ByteArray = { Base64.decode(it, Base64.NO_WRAP) }
                run.invoke(null, activity.assets.open(VECTORS).use { it.readBytes().decodeToString() }, decode, ::b64)
            } catch (e: Exception) {
                mapOf("passed" to 0, "failures" to listOf(e.toString()))
            }
            main.post { result.success(value) }
        }
    }

    fun dispose() {
        op?.let { complete(it, YubiKeyError("CANCELLED")) }
        stopNfc()
        activity.lifecycle.removeObserver(this)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        io.shutdown()
    }

    private companion object {
        const val TAG = "YubiKey"
        const val ACTION_USB_PERMISSION = "onl.coconut.wallet.YUBIKEY_USB_PERMISSION"
        const val EXTRA_TOKEN = "onl.coconut.wallet.YUBIKEY_PERMISSION_TOKEN"
        const val VECTORS = "ctap2-es256.json"

        // The SDK builds a device for every attached Yubico USB device and throws on a product ID it does not know,
        // which ends discovery for all keys, so only product IDs known to YubiKit 3.3.0 get through. Anything else
        // (YubiHSM 2, an old U2F-only key, a YubiKey model newer than the SDK) is skipped and the request keeps waiting
        // for another key until its deadline: the SDK cannot open such a device, and the contract has no event or
        // error for an unknown model. Ending the request early would need a reason like noFido2, which is wrong for a
        // newer FIDO2 model and would also cut off NFC, which still works for it. A YubiKit update adds new IDs.
        val KNOWN_KEYS = object : DeviceFilter() {
            override fun checkVendorProductIds(vendorId: Int, productId: Int) =
                vendorId == 0x1050 && UsbPid.values().any { it.value == productId }
        }

        fun b64(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)
    }
}

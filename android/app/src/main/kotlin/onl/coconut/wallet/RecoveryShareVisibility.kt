package onl.coconut.wallet

import android.app.Activity
import android.app.ActivityManager
import android.app.KeyguardManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.view.View
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Tracks the wallet task while an export-owned system window covers the Flutter activity. */
internal class RecoveryShareVisibility(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "onl.coconut.wallet/yubikey/recovery-share")
    private val handler = Handler(Looper.getMainLooper())
    private val power = activity.getSystemService(PowerManager::class.java)
    private val keyguard = activity.getSystemService(KeyguardManager::class.java)
    private val tasks = activity.getSystemService(ActivityManager::class.java)
    private var observing = false
    private var left = false
    private var waiting: MethodChannel.Result? = null
    private val check = object : Runnable {
        override fun run() {
            if (observing && verifyVisibility()) handler.postDelayed(this, 150)
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "begin" -> {
                    if (observing || !activity.hasWindowFocus() || !screenIsUnlocked()) {
                        result.success(false)
                    } else {
                        observing = true
                        left = false
                        handler.post(check)
                        result.success(true)
                    }
                }
                "didLeave" -> when {
                    !observing || !verifyVisibility() -> result.success(true)
                    waiting != null -> result.error("BUSY", null, null)
                    else -> waiting = result
                }
                "end" -> {
                    val stayed = observing && verifyVisibility()
                    reset()
                    result.success(stayed)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun screenIsUnlocked() = power?.isInteractive == true && keyguard?.isKeyguardLocked == false

    private fun visibleTask(): Boolean {
        if (activity.isFinishing || !screenIsUnlocked()) return false
        // A translucent Sharesheet can keep the host window visible on any supported version.
        if (activity.window.decorView.windowVisibility == View.VISIBLE) return true
        // An opaque chooser or print window may cover the activity but leave its task visible.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S_V2) return false
        return try {
            tasks?.appTasks?.any { task ->
                val info = task.taskInfo
                info != null && info.taskId == activity.taskId && info.isVisible
            } == true
        } catch (_: RuntimeException) {
            false
        }
    }

    private fun verifyVisibility(): Boolean {
        if (!left && !visibleTask()) {
            left = true
            waiting?.success(true)
            waiting = null
        }
        return !left
    }

    private fun reset() {
        handler.removeCallbacks(check)
        observing = false
        waiting?.success(left)
        waiting = null
    }

    fun dispose() {
        left = true
        reset()
        channel.setMethodCallHandler(null)
    }
}

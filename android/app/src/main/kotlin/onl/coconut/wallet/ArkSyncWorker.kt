package onl.coconut.wallet

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** 하루 한 번 Bark Wallet 백그라운드 동기화 */
class ArkSyncWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    companion object {
        private const val UNIQUE_NAME = "ark-sync"
        private const val DONE_CHANNEL = "onl.coconut.wallet/ark-background-sync"
        private const val DEVICE_DEK_CHANNEL = "onl.coconut.wallet/device-dek"
        private const val ARK_ALIAS_PREFIX = "ark_wallet_device_key_"
        private const val ENTRYPOINT_LIBRARY = "package:coconut_wallet/ccos/features/ark/ark_background_sync.dart"
        private const val ENTRYPOINT = "arkBackgroundSyncMain"
        private const val TIMEOUT_MINUTES = 5L

        fun schedule(context: Context, testMinutes: Int?) {
            val builder = if (testMinutes != null && testMinutes >= 15) {
                PeriodicWorkRequestBuilder<ArkSyncWorker>(testMinutes.toLong(), TimeUnit.MINUTES)
            } else {
                PeriodicWorkRequestBuilder<ArkSyncWorker>(1, TimeUnit.DAYS)
            }
            val request = builder
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            WorkManager.getInstance(context)
                .enqueueUniquePeriodicWork(UNIQUE_NAME, ExistingPeriodicWorkPolicy.UPDATE, request)
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(UNIQUE_NAME)
        }
    }

    override fun doWork(): Result {
        val done = CountDownLatch(1)
        val main = Handler(Looper.getMainLooper())
        var engine: FlutterEngine? = null
        main.post {
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(applicationContext)
                loader.ensureInitializationComplete(applicationContext, null)
                val created = FlutterEngine(applicationContext)
                engine = created
                val messenger = created.dartExecutor.binaryMessenger
                val keystore = DeviceDekKeystoreHandler()
                MethodChannel(messenger, DEVICE_DEK_CHANNEL).setMethodCallHandler { call, result ->
                    val alias = call.argument<String>("alias")
                    if (call.method == "unwrap" && alias != null && alias.startsWith(ARK_ALIAS_PREFIX)) {
                        keystore.onMethodCall(call, result)
                    } else {
                        result.error("NOT_ALLOWED", "Only Bark Wallet keys can be unwrapped in the background", null)
                    }
                }
                MethodChannel(messenger, DONE_CHANNEL).setMethodCallHandler { call, result ->
                    result.success(null)
                    if (call.method == "done") done.countDown()
                }
                created.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), ENTRYPOINT_LIBRARY, ENTRYPOINT),
                )
            } catch (_: Exception) {
                done.countDown()
            }
        }
        done.await(TIMEOUT_MINUTES, TimeUnit.MINUTES)
        main.post { engine?.destroy() }
        return Result.success()
    }
}

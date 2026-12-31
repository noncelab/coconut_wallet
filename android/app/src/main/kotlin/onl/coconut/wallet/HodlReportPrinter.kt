package onl.coconut.wallet

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import kotlin.concurrent.thread

internal class HodlReportPrinter(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var presenting = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "printPdf") {
            result.notImplemented()
            return
        }
        val args = call.arguments as? Map<*, *>
        val bytes = args?.get("bytes") as? ByteArray
        val name = args?.get("name") as? String
        if (name.isNullOrBlank() || bytes == null || bytes.size < 5 ||
            String(bytes, 0, 5, Charsets.US_ASCII) != "%PDF-" ||
            presenting || activity.isFinishing || activity.isDestroyed ||
            !activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PRINTING)
        ) {
            result.success(false)
            return
        }

        // A PrintJob means the system dialog was launched, not that the user approved it.
        presenting = try {
            val manager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
            val adapter = ReportAdapter(name, bytes) { presenting = false }
            val attributes = PrintAttributes.Builder().setMediaSize(PrintAttributes.MediaSize.ISO_A4).build()
            manager?.print(name, adapter, attributes) != null
        } catch (_: RuntimeException) {
            false
        }
        result.success(presenting)
    }

    // Spool the complete PDF without creating another copy in app storage.
    private class ReportAdapter(
        name: String,
        private val bytes: ByteArray,
        private val finished: () -> Unit,
    ) : PrintDocumentAdapter() {
        private val document = PrintDocumentInfo.Builder(name)
            .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
            .setPageCount(PrintDocumentInfo.PAGE_COUNT_UNKNOWN)
            .build()

        override fun onLayout(
            oldAttributes: PrintAttributes?,
            newAttributes: PrintAttributes,
            cancellationSignal: CancellationSignal,
            callback: LayoutResultCallback,
            extras: Bundle?,
        ) {
            if (cancellationSignal.isCanceled) callback.onLayoutCancelled()
            else callback.onLayoutFinished(document, oldAttributes == null)
        }

        override fun onWrite(
            pages: Array<out PageRange>,
            destination: ParcelFileDescriptor,
            cancellationSignal: CancellationSignal,
            callback: WriteResultCallback,
        ) {
            thread(name = "hodl-report-print") {
                try {
                    ParcelFileDescriptor.AutoCloseOutputStream(destination).use { out ->
                        var offset = 0
                        while (offset < bytes.size && !cancellationSignal.isCanceled) {
                            val length = minOf(32 * 1024, bytes.size - offset)
                            out.write(bytes, offset, length)
                            offset += length
                        }
                    }
                } catch (_: IOException) {
                    if (cancellationSignal.isCanceled) callback.onWriteCancelled() else callback.onWriteFailed(null)
                    return@thread
                }
                if (cancellationSignal.isCanceled) callback.onWriteCancelled()
                else callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
            }
        }

        override fun onFinish() = finished()
    }
}

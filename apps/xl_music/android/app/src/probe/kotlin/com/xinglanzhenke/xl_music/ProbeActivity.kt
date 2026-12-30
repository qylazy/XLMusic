package com.xinglanzhenke.xl_music

import android.graphics.BitmapFactory
import com.google.zxing.BinaryBitmap
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Compiled only into the standalone emulator harness. Challenges are
 * compared entirely in memory and never returned, displayed or logged. */
class ProbeActivity : MainActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        check(packageName.endsWith(".probe"))
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "xl.probe.qr", io.flutter.plugin.common.StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()).setMethodCallHandler { call, reply ->
            if (call.method == "directGallery") {
                reply.success(android.os.Build.VERSION.SDK_INT >= 29)
                return@setMethodCallHandler
            }
            if (call.method != "roundTrip") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            val valid = runCatching {
                val rendered = read(requireNotNull(call.argument<ByteArray>("png")))
                val original = call.argument<String>("text")?.takeIf { it.isNotEmpty() }
                    ?: read(requireNotNull(call.argument<ByteArray>("source")))
                rendered.isNotBlank() && rendered == original
            }.getOrDefault(false)
            reply.success(valid)
        }
    }

    private fun read(bytes: ByteArray): String {
        val bitmap = requireNotNull(BitmapFactory.decodeByteArray(bytes, 0, bytes.size))
        try {
            val w = bitmap.width
            val h = bitmap.height
            val colors = IntArray(w * h)
            bitmap.getPixels(colors, 0, w, 0, 0, w, h)
            val image = BinaryBitmap(HybridBinarizer(RGBLuminanceSource(w, h, colors)))
            return QRCodeReader().decode(image).text
        } finally {
            bitmap.recycle()
        }
    }
}

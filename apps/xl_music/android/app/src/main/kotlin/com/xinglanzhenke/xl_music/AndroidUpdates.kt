package com.xinglanzhenke.xl_music

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.net.URI
import java.security.MessageDigest
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection

class XlUpdateProvider : FileProvider()

/** Only the user-initiated install operation reaches this channel. Dart and
 * the Rust verifier first authenticate both the release and the SHA-256.
 * No GitHub credential is ever supplied to the installer or the CDN. */
internal class AndroidUpdates(
    private val context: Context,
    private val activity: () -> Activity?,
) {
    private val executor = Executors.newSingleThreadExecutor()
    private val handler = Handler(Looper.getMainLooper())
    private val directory = File(context.cacheDir, "signed-updates")
    private var busy = false
    private var closed = false

    fun install(call: MethodCall, result: MethodChannel.Result) {
        if (closed || busy) return result.error("busy", "更新安装程序正在运行", null)
        require(call.argument<String>("format") == "apk")
        val uri = URI(requireNotNull(call.argument<String>("url")))
        val version = requireNotNull(call.argument<String>("version"))
        val build = requireNotNull(call.argument<Number>("build")).toLong()
        val length = requireNotNull(call.argument<Number>("length")).toLong()
        val digest = requireNotNull(call.argument<String>("sha256"))
        require(uri.scheme == "https" && uri.rawAuthority == uri.host && uri.host in hosts &&
            uri.rawFragment == null && uri.toString().length <= 8192 && uri.rawPath.startsWith("/"))
        require(version.matches(Regex("[0-9]+[.][0-9]+[.][0-9]+")) && build in 1L..999999999L)
        require(length in 0L..maxBytes && digest.matches(Regex("[0-9a-f]{64}")))
        busy = true
        executor.execute {
            // A content URI is immutable for a given signed digest. Never
            // replace a file that an installer may still be reading.
            val candidate = File(directory, "$digest.apk")
            val error = try {
                if (!directory.isDirectory && !directory.mkdirs()) throw IOException()
                directory.listFiles()?.filter { it != candidate && it.isFile }?.forEach { it.delete() }
                if (!candidate.isFile || !matches(candidate, length, digest)) {
                    candidate.delete()
                    val temp = File.createTempFile("update", ".partial", directory)
                    try {
                        download(uri, temp, length)
                        require(matches(temp, length, digest))
                        if (!temp.renameTo(candidate)) throw IOException()
                    } finally {
                        temp.delete()
                    }
                }
                verifyPackage(context, candidate, version, build)
                null
            } catch (_: IOException) {
                "network"
            } catch (_: Exception) {
                candidate.delete()
                "asset"
            }
            handler.post {
                busy = false
                if (closed) return@post
                if (error != null) {
                    result.error(error, "无法取得有效的签名安装包", null)
                    return@post
                }
                val host = activity()
                if (host == null || host.isFinishing || !host.hasWindowFocus()) {
                    result.error("inactive", "请回到前台再次点击安装", null)
                    return@post
                }
                try {
                    val file = FileProvider.getUriForFile(context, context.packageName + ".updates", candidate)
                    // Android owns both the unknown-source prompt and the
                    // final confirmation. Never change that preference here.
                    host.startActivity(Intent(Intent.ACTION_VIEW)
                        .setDataAndType(file, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    result.success(true)
                } catch (_: Exception) {
                    result.error("unavailable", "无法打开系统安装程序", null)
                }
            }
        }
    }

    private fun download(uri: URI, temp: File, length: Long) {
        val connection = uri.toURL().openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 15000
            connection.readTimeout = 30000
            connection.setRequestProperty("Accept-Encoding", "identity")
            if (connection.responseCode != 200) throw IOException()
            val size = connection.contentLengthLong
            require(size <= maxBytes && (size < 0 || length == 0L || size == length))
            require(connection.contentEncoding?.equals("identity", ignoreCase = true) != false)
            val deadline = SystemClock.elapsedRealtime() + 300000
            var total = 0L
            connection.inputStream.use { input ->
                temp.outputStream().buffered().use { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (Thread.interrupted() || SystemClock.elapsedRealtime() > deadline) throw IOException()
                        val n = input.read(buffer)
                        if (n < 0) break
                        total += n
                        require(total <= maxBytes && (length == 0L || total <= length))
                        out.write(buffer, 0, n)
                    }
                }
            }
            require(total > 0 && (size < 0 || total == size) && (length == 0L || total == length))
        } finally {
            connection.disconnect()
        }
    }

    fun close() {
        closed = true
        executor.shutdownNow()
    }

    companion object {
        private const val maxBytes = 256L * 1024 * 1024
        private val hosts = setOf("release-assets.githubusercontent.com", "objects.githubusercontent.com")
        private const val buildKey = "com.xinglanzhenke.xlmusic.build"

        private fun matches(file: File, length: Long, expected: String): Boolean {
            if (file.length() !in 1L..maxBytes || (length > 0 && file.length() != length)) return false
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    val n = input.read(buffer)
                    if (n == -1) break
                    digest.update(buffer, 0, n)
                }
            }
            val bytes = expected.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
            return MessageDigest.isEqual(digest.digest(), bytes)
        }

        @Suppress("DEPRECATION")
        internal fun verifyPackage(context: Context, file: File, version: String, build: Long) {
            val pm = context.packageManager
            val flags = PackageManager.GET_META_DATA or if (Build.VERSION.SDK_INT >= 28)
                PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
            val installed = pm.getPackageInfo(context.packageName, flags)
            // Android 9/10's archive parser collects certificates only when
            // GET_SIGNATURES is set. Still compare the current APK signers
            // from SigningInfo on every release that supports it.
            val archiveFlags = flags or PackageManager.GET_SIGNATURES
            val archive = requireNotNull(pm.getPackageArchiveInfo(file.absolutePath, archiveFlags))
            fun certificates(info: PackageInfo) = if (Build.VERSION.SDK_INT >= 28)
                info.signingInfo?.apkContentsSigners?.toSet() else info.signatures?.toSet()
            fun buildOf(info: PackageInfo) = info.applicationInfo?.metaData?.getInt(buildKey)?.toLong() ?: 0L
            require(archive.packageName == context.packageName && archive.versionName == version)
            require(buildOf(archive) == build && build > buildOf(installed))
            require(PackageInfoCompat.getLongVersionCode(archive) > PackageInfoCompat.getLongVersionCode(installed))
            val trusted = certificates(installed)
            require(!trusted.isNullOrEmpty() && certificates(archive) == trusted)
        }
    }
}

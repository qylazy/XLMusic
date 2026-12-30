package com.xinglanzhenke.xl_music

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.edit
import androidx.core.net.toUri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future

/** A removed SD card or revoked grant shouldn't prevent other trees from
 * updating. Retain partial results and remember exactly which trees to retry.
 * Unknown exceptions still abort the operation and surface as an error. */
internal fun scanMusicFolders(trees: Set<String>, collect: (String) -> Unit): Set<String> {
    val failed = linkedSetOf<String>()
    for (tree in trees) {
        try {
            collect(tree)
        } catch (error: Exception) {
            if (error !is SecurityException && error !is IOException && error !is IllegalArgumentException) {
                throw error
            }
            failed.add(tree)
        }
    }
    return failed
}

/** Never convert a document URI into a guessed file path. Audio returned by
 * the system picker is streamed once and indexed from an app-owned location.
 * A MediaStore scan uses existing readable files without duplicating them. */
internal class AndroidDocuments(
    private val context: Context,
    private val executor: ExecutorService,
    private val library: MethodChannel,
) {
    private data class Pending(val action: String, val result: MethodChannel.Result, val bytes: ByteArray? = null)
    private var pending: Pending? = null
    private val resolver get() = context.contentResolver
    private val main = Handler(context.mainLooper)
    private var lastProgress = 0L
    private val copyBuffer = object : ThreadLocal<ByteArray>() {
        override fun initialValue() = ByteArray(128 * 1024)
    }
    private val preferences = context.getSharedPreferences("music-folders", Context.MODE_PRIVATE)
    private val permission get() = if (Build.VERSION.SDK_INT >= 33) {
        Manifest.permission.READ_MEDIA_AUDIO
    } else {
        Manifest.permission.READ_EXTERNAL_STORAGE
    }

    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) return result.error("busy", "请先完成当前选择", null)
        val intent = when (call.method) {
            "scan" -> {
                if (context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
                    return background(result) { scan() }
                }
                pending = Pending("scan", result)
                try {
                    activity.requestPermissions(arrayOf(permission), mediaRequest)
                } catch (failure: Exception) {
                    pending = null
                    throw failure
                }
                return
            }
            "folders" -> return background(result) {
                val unavailable = preferences.getStringSet("unavailable", emptySet()).orEmpty()
                preferences.getStringSet("trees", emptySet()).orEmpty().map {
                    val name = DocumentsContract.getTreeDocumentId(it.toUri())
                        .substringAfter(':').substringAfterLast('/')
                    mapOf("uri" to it, "name" to name, "unavailable" to (it in unavailable))
                }
            }
            "forgetFolder" -> return background(result) {
                val tree = call.argument<String>("uri")
                val saved = preferences.getStringSet("trees", emptySet()).orEmpty()
                if (tree != null && tree in saved) {
                    val prefix = "file:$tree/document/"
                    preferences.edit {
                        putStringSet("trees", saved - tree)
                        putStringSet("unavailable", preferences.getStringSet("unavailable", emptySet()).orEmpty() - tree)
                        for (key in preferences.all.keys) if (key.startsWith(prefix)) remove(key)
                    }
                    runCatching { resolver.releasePersistableUriPermission(tree.toUri(), Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                }
                null
            }
            "rescan" -> return background(result) {
                val trees = preferences.getStringSet("trees", emptySet()).orEmpty()
                if (trees.isEmpty()) return@background emptyList<String>()
                val paths = linkedSetOf<String>()
                val failed = scanMusicFolders(trees) { collectTree(it.toUri(), paths) }
                if (failed != preferences.getStringSet("unavailable", emptySet())) {
                    preferences.edit { putStringSet("unavailable", failed) }
                }
                paths.toList()
            }
            "pick" -> if (call.argument<Boolean>("folder") == true) {
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
                )
            } else {
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    type = "*/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            }
            "pickPlugin" -> Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                type = "*/*"
                addCategory(Intent.CATEGORY_OPENABLE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            "loginImageCounts" -> return background(result) {
                if (Build.VERSION.SDK_INT >= 29) LoginImages(context).counts() else emptyMap<String, Int>()
            }
            "cleanLoginImages" -> return background(result) {
                if (Build.VERSION.SDK_INT >= 29) {
                    LoginImages(context).clean(requireNotNull(call.argument<String>("provider")))
                } else 0
            }
            "exportLog", "saveQr" -> {
                val qr = call.method == "saveQr"
                val data = requireNotNull(call.argument<ByteArray>(if (qr) "png" else "bytes"))
                require(data.size <= 4 * 1024 * 1024)
                if (qr) {
                    require(data.take(8).toByteArray().contentEquals(pngSignature))
                    if (Build.VERSION.SDK_INT >= 29) {
                        val provider = requireNotNull(call.argument<String>("provider"))
                        return background(result) { LoginImages(context).save(provider, data) }
                    }
                }
                Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = if (qr) "image/png" else "text/plain"
                    putExtra(Intent.EXTRA_TITLE, if (qr) newImageName() else "XLMusic.log")
                }
            }
            else -> return result.notImplemented()
        }
        pending = Pending(
            if (intent.action == Intent.ACTION_OPEN_DOCUMENT_TREE) "tree" else call.method,
            result, call.argument<ByteArray>("png") ?: call.argument<ByteArray>("bytes"),
        )
        try {
            activity.startActivityForResult(intent, documentRequest)
        } catch (failure: Exception) {
            pending = null
            throw failure
        }
    }

    private fun newImageName() = "XLMusic-${System.currentTimeMillis()}.png"

    fun permission(code: Int, grants: IntArray): Boolean {
        if (code != mediaRequest) return false
        val request = pending ?: return false
        pending = null
        if (grants.firstOrNull() != PackageManager.PERMISSION_GRANTED) {
            request.result.error("permission", "未获得音乐访问权限，仍可手动选择文件或文件夹", null)
        } else {
            background(request.result) { scan() }
        }
        return true
    }

    fun documents(code: Int, outcome: Int, data: Intent?): Boolean {
        if (code != documentRequest) return false
        val request = pending ?: return false
        pending = null
        if (outcome != Activity.RESULT_OK || data == null) {
            request.result.success(if (request.bytes != null) false else null)
            return true
        }
        background(request.result) {
            val uris = linkedSetOf<Uri>()
            data.data?.let(uris::add)
            data.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let(uris::add)
            }
            require(uris.isNotEmpty() && uris.all { it.scheme == "content" })
            when (request.action) {
                "saveQr", "exportLog" -> {
                    requireNotNull(resolver.openOutputStream(uris.first(), "wt")).use { it.write(request.bytes!!) }
                    true
                }
                "pickPlugin" -> {
                    val uri = uris.single()
                    require(nameOf(uri).endsWith(".xlplugin", ignoreCase = true))
                    requireNotNull(resolver.openInputStream(uri)).use { it.limited(256 * 1024) }
                }
                "tree" -> {
                    val tree = uris.single()
                    runCatching {
                        resolver.takePersistableUriPermission(tree, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        val existing = preferences.getStringSet("trees", emptySet()).orEmpty()
                        preferences.edit { putStringSet("trees", existing + tree.toString()) }
                    }
                    val paths = linkedSetOf<String>()
                    collectTree(tree, paths)
                    val unavailable = preferences.getStringSet("unavailable", emptySet()).orEmpty()
                    if (tree.toString() in unavailable) {
                        preferences.edit { putStringSet("unavailable", unavailable - tree.toString()) }
                    }
                    paths.toList()
                }
                else -> {
                    val paths = uris.mapNotNull { uri -> safeCopy(uri, nameOf(uri)) }.distinct()
                    if (paths.isEmpty()) throw IOException()
                    paths
                }
            }
        }
        return true
    }

    private fun nameOf(uri: Uri): String = resolver.query(
        uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
    )?.use { if (it.moveToFirst()) it.getString(0) else null }.orEmpty()

    private fun scan(): List<String> {
        val audio = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val paths = linkedSetOf<String>()
        val cols = arrayOf(MediaStore.Audio.Media._ID, MediaStore.Audio.Media.DISPLAY_NAME, MediaStore.Audio.Media.DATA)
        resolver.query(audio, cols, "${MediaStore.Audio.Media.IS_MUSIC} != 0", null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                val name = cursor.getString(1) ?: continue
                if (!accepted(name)) continue
                val file = cursor.getString(2)?.let(::File)
                // The native indexer already verifies each file type and stat.
                // Avoid an extra trip through the Android storage layer here.
                if (file != null && file.isAbsolute && file.canRead()) {
                    paths.add(file.absolutePath)
                } else {
                    safeCopy(ContentUris.withAppendedId(audio, cursor.getLong(0)), name)?.let(paths::add)
                }
                progress(paths.size)
            }
        }
        return paths.toList()
    }

    /** Overlap local provider round trips, but never prefetch network drives.
     * Bound both open files and queued requests, and emit in directory order. */
    private inner class TreeCopies(tree: Uri, private val paths: MutableSet<String>) : AutoCloseable {
        private val parallelism = (Runtime.getRuntime().availableProcessors() - 1).coerceIn(1, 3)
        private val pool = if (tree.authority == "com.android.externalstorage.documents" && parallelism > 1) {
            Executors.newFixedThreadPool(parallelism) { job ->
                Thread({
                    android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
                    job.run()
                }, "XL music import")
            }
        } else null
        private val queue = ArrayDeque<Future<String?>>()
        private val changes = LinkedHashMap<String, String>()

        fun copy(uri: Uri, name: String, size: Long, modified: Long) {
            if (pool == null) return add(safeCopy(uri, name, size, modified, this))
            queue.add(pool.submit<String?> { safeCopy(uri, name, size, modified, this) })
            if (queue.size >= parallelism * 2) consume()
        }

        private fun add(path: String?) {
            if (path != null && paths.add(path)) progress(paths.size)
        }

        private fun consume() {
            try {
                add(queue.removeFirst().get())
            } catch (error: ExecutionException) {
                throw error.cause ?: error
            }
        }

        fun finish() {
            while (queue.isNotEmpty()) consume()
        }

        // A preferences write serializes the whole file. Checkpoint batches
        // instead of writing thousands of increasingly large XML documents.
        @Synchronized fun remember(key: String, value: String) {
            changes[key] = value
            if (changes.size >= 256) flush()
        }
        private fun flush() {
            if (changes.isEmpty()) return
            preferences.edit {
                for ((key, value) in changes) putString(key, value)
            }
            changes.clear()
        }
        override fun close() {
            pool?.shutdown()
            // An exception can leave a few in-flight copies. Drain them before
            // the next scan or a folder revocation, preserving the first error.
            for (job in queue) runCatching { job.get() }
            flush()
        }
    }

    private fun collectTree(tree: Uri, paths: MutableSet<String>) = TreeCopies(tree, paths).use { copies ->
        val folders = ArrayDeque<String>()
        val visited = hashSetOf<String>()
        folders.add(DocumentsContract.getTreeDocumentId(tree))
        val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE, Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED)
        while (folders.isNotEmpty()) {
            val folder = folders.removeFirst()
            if (!visited.add(folder)) continue
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, folder)
            resolver.query(children, columns, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val id = cursor.getString(0) ?: continue
                    val name = cursor.getString(2) ?: continue
                    if (cursor.getString(1) == Document.MIME_TYPE_DIR) {
                        folders.add(id)
                    } else if (accepted(name)) {
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
                        copies.copy(uri, name, cursor.getLong(3), cursor.getLong(4))
                    }
                }
            } ?: throw IOException()
        }
        copies.finish()
    }

    private fun progress(count: Int) {
        // The exact final count accompanies the returned paths. During a fast
        // cached pass only send progress often enough for a readable counter.
        val now = SystemClock.uptimeMillis()
        if (count > 0 && (count == 1 || now - lastProgress >= 80)) {
            lastProgress = now
            main.post { library.invokeMethod("progress", count) }
        }
    }

    private fun accepted(name: String) =
        name.isNotBlank() && !name.contains('/') && !name.contains('\\') && !name.contains('\u0000') &&
            name.substringAfterLast('.', "").lowercase() in formats

    private fun safeCopy(
        uri: Uri, name: String, size: Long = 0, modified: Long = 0, cache: TreeCopies? = null,
    ): String? {
        if (!accepted(name)) return null
        val root = File(context.filesDir, "imports")
        val cacheKey = if (cache != null && size > 0 && modified > 0) "file:$uri" else null
        val key = cacheKey?.let { preferences.getString(it, null) }
        if (key != null && key.startsWith("$size:$modified:")) {
            val digest = key.substringAfterLast(':')
            if (digest.matches(digestPattern)) {
                val previous = File(File(root, digest), name)
                if (previous.isFile && previous.length() == size) return previous.path
            }
        }
        if (!root.isDirectory && !root.mkdirs() && !root.isDirectory) throw IOException()
        val temp = File.createTempFile(".incoming-", ".tmp", root)
        try {
            val hash = MessageDigest.getInstance("SHA-256")
            val stream = try { resolver.openInputStream(uri) } catch (_: java.io.FileNotFoundException) { null }
            stream?.use { input ->
                temp.outputStream().buffered().use { out ->
                    val bytes = requireNotNull(copyBuffer.get())
                    while (true) {
                        val count = input.read(bytes)
                        if (count < 0) break
                        hash.update(bytes, 0, count)
                        out.write(bytes, 0, count)
                    }
                }
            } ?: return null
            if (temp.length() == 0L || (size > 0 && size != temp.length())) return null
            val digest = hash.digest().toHexString()
            val folder = File(root, digest)
            if (!folder.isDirectory && !folder.mkdirs() && !folder.isDirectory) throw IOException()
            val destination = File(folder, name)
            if (!destination.isFile && !temp.renameTo(destination)) throw IOException()
            if (cacheKey != null) cache?.remember(cacheKey, "$size:$modified:$digest")
            return destination.path
        } finally {
            temp.delete()
        }
    }

    private fun InputStream.limited(limit: Int): ByteArray {
        val buffer = ByteArray(8192)
        val output = ByteArrayOutputStream()
        while (true) {
            val count = read(buffer)
            if (count < 0) break
            require(output.size() + count <= limit)
            output.write(buffer, 0, count)
        }
        return output.toByteArray()
    }

    fun cancel() {
        pending?.result?.success(null)
        pending = null
    }

    private fun background(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                result.success(block())
            } catch (_: SecurityException) {
                result.error("permission", "无法读取此位置，请重新选择文件夹", null)
            } catch (_: Exception) {
                result.error("documents", "无法读取或保存文件，请检查格式、权限和剩余空间", null)
            }
        }
    }

    private companion object {
        const val documentRequest = 7132
        const val mediaRequest = 7133
        val digestPattern = Regex("[a-f0-9]{64}")
        val pngSignature = byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)
        val formats = ("mp3 mp2 mp1 m4b aifc webm eac3 dts amr au ra rm adts flac wav m4a aac aif aiff ape " +
            "ogg opus oga wv mp4 mka mpc wma caf ac3 spx dsf dff alac tak tta").split(' ').toSet()
    }
}

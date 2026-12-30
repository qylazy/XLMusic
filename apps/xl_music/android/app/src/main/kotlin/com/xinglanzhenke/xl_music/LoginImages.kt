package com.xinglanzhenke.xl_music

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.provider.MediaStore.Images.Media
import androidx.annotation.RequiresApi
import androidx.core.content.edit
import java.security.MessageDigest
import java.util.UUID

/** Only records our own MediaStore inserts. No photo permission, gallery
 * enumeration, login payload, or caller-supplied file URI is needed. */
@RequiresApi(29)
internal class LoginImages(private val context: Context) {
    private val resolver = context.contentResolver
    private val index = context.getSharedPreferences("login-images", Context.MODE_PRIVATE)
    private val collection = Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
    private val folder = "${Environment.DIRECTORY_PICTURES}/XLMusic/"
    private val providers = setOf("netease", "qq", "kugou", "soda")

    fun save(provider: String, bytes: ByteArray): Boolean {
        require(provider in providers)
        val name = "XLMusic-${UUID.randomUUID()}.png"
        val fields = ContentValues().apply {
            put(Media.DISPLAY_NAME, name)
            put(Media.MIME_TYPE, "image/png")
            put(Media.RELATIVE_PATH, folder)
            put(Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, fields) ?: return false
        val key = "$provider/${ContentUris.parseId(uri)}"
        try {
            requireNotNull(resolver.openOutputStream(uri)).use { it.write(bytes) }
            val digest = hex(MessageDigest.getInstance("SHA-256").digest(bytes))
            // Persist the receipt before publishing. A process death just as
            // the scanner opens must never leave an untracked public image.
            check(index.edit().putString(key, "$name|${bytes.size}|$digest").commit())
            fields.clear()
            fields.put(Media.IS_PENDING, 0)
            check(resolver.update(uri, fields, null, null) == 1)
            return true
        } catch (failure: Exception) {
            if (runCatching { resolver.delete(uri, null, null) }.getOrNull() == 1) {
                index.edit { remove(key) }
            }
            throw failure
        }
    }

    fun counts(): Map<String, Int> = index.all.keys.groupingBy { it.substringBefore('/') }.eachCount()

    /** Explicit user action. Discard stale receipts for photos that have been
     * deleted, moved, renamed or edited. Leave those photos untouched. */
    fun clean(provider: String): Int {
        require(provider in providers)
        var removed = 0
        index.edit {
            for ((key, value) in index.all) {
                if (!key.startsWith("$provider/")) continue
                val id = key.substringAfter('/').toLongOrNull() ?: continue
                val uri = ContentUris.withAppendedId(collection, id)
                try {
                    val parts = (value as? String)?.split('|').orEmpty()
                    if (parts.size == 3 && unchanged(uri, parts)) {
                        if (resolver.delete(uri, "${Media.DISPLAY_NAME} = ?", arrayOf(parts[0])) != 1) continue
                        removed++
                    }
                    remove(key)
                } catch (_: Exception) {
                    // Keep the receipt on transient media-provider failures.
                }
            }
        }
        return removed
    }

    private fun unchanged(uri: Uri, parts: List<String>): Boolean {
        val cols = arrayOf(Media.DISPLAY_NAME, Media.RELATIVE_PATH, Media.SIZE, Media.OWNER_PACKAGE_NAME)
        val size = parts[1].toLongOrNull() ?: return false
        if (size !in 1L..(4L * 1024 * 1024)) return false
        val key = arrayOf(ContentUris.parseId(uri).toString())
        // Query by id in our app-visible rows. Some devices reject direct
        // queries against a URI the user has already deleted from Photos.
        checkNotNull(resolver.query(collection, cols, "${Media._ID} = ?", key, null)).use {
            if (!it.moveToFirst() || it.getString(0) != parts[0] || it.getString(1) != folder ||
                it.getLong(2) != size || it.getString(3) != context.packageName) return false
        }
        val hash = MessageDigest.getInstance("SHA-256")
        checkNotNull(resolver.openInputStream(uri)).use { input ->
            val buffer = ByteArray(16384)
            var total = 0L
            while (true) {
                val length = input.read(buffer)
                if (length < 0) break
                total += length
                if (total > size) return false
                hash.update(buffer, 0, length)
            }
            if (total != size) return false
        }
        return hex(hash.digest()) == parts[2]
    }

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }
}

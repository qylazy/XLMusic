package com.xinglanzhenke.xl_music

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import io.flutter.plugin.common.MethodCall
import java.io.File
import java.io.FileNotFoundException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Only opaque, authenticated records go to disk. Their labels bind them to
 * one account or AI provider. There is no plaintext fallback or cloud backup. */
internal class CredentialStore(context: Context) {
    private val directory = File(context.noBackupFilesDir, "xl-accounts")
    private val keyStore by lazy { KeyStore.getInstance("AndroidKeyStore").apply { load(null) } }

    private fun key(alias: String, create: Boolean): SecretKey {
        (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
        check(create)
        val spec = KeyGenParameterSpec.Builder(
            alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        ).setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }.generateKey()
    }

    // Called on the host's serial storage thread, including refresh-token rotation.
    fun handle(call: MethodCall): Any? {
        val provider = requireNotNull(call.argument<String>("provider"))
        val ai = call.method.startsWith("aiSecret")
        require(provider in if (ai) aiProviders else platforms)
        val label = "xl.v1.${if (ai) "ai" else "music"}.$provider"
        val operation = call.method.removePrefix(if (ai) "aiSecret" else "secret")
        return record(label, operation, call.argument("value"))
    }

    fun updateToken(call: MethodCall): Any? {
        val operation = when (call.method) {
            "readCredential" -> "Read"
            "writeCredential" -> "Write"
            "deleteCredential" -> "Delete"
            else -> throw IllegalArgumentException()
        }
        val token = call.argument<String>("token")
        if (operation == "Write") require(token?.matches(Regex("github_pat_[A-Za-z0-9_]{24,220}")) == true)
        return record("xl.v1.updates.github", operation, token)
    }

    private fun record(label: String, operation: String, value: String?): Any? {
        val aad = label.toByteArray()
        val file = AtomicFile(File(directory, label))
        return when (operation) {
            "Write" -> {
                val data = requireNotNull(value).toByteArray()
                require(data.size in 1..limit)
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, key(label, true))
                cipher.updateAAD(aad)
                val body = cipher.doFinal(data)
                check(cipher.iv.size == 12)
                check(directory.isDirectory || directory.mkdirs())
                val output = file.startWrite()
                try {
                    output.write(cipher.iv)
                    output.write(body)
                    file.finishWrite(output)
                } catch (failure: Exception) {
                    file.failWrite(output)
                    throw failure
                }
                true
            }
            "Read" -> {
                val data = try {
                    file.openRead().use { input ->
                        require(input.channel.size() in 29L..(limit + 28L))
                        input.readBytes()
                    }
                } catch (_: FileNotFoundException) {
                    return null
                }
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.DECRYPT_MODE, key(label, false), GCMParameterSpec(128, data, 0, 12))
                cipher.updateAAD(aad)
                cipher.doFinal(data, 12, data.size - 12).toString(Charsets.UTF_8)
            }
            "Delete" -> {
                file.delete()
                if (keyStore.containsAlias(label)) keyStore.deleteEntry(label)
                check(!file.baseFile.exists())
                true
            }
            else -> throw IllegalArgumentException()
        }
    }

    private companion object {
        const val limit = 256 * 1024
        val platforms = setOf("spotify", "netease", "qq", "kugou", "soda", "apple")
        val aiProviders = setOf(
            "chatgpt", "openai", "anthropic", "gemini", "deepseek", "qwen", "moonshot",
            "zhipu", "doubao", "openrouter", "ollama", "custom",
        )
    }
}

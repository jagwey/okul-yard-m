package com.studysync.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

object VaultCrypto {
    private const val KEY_ALIAS = "studysync_vault_aes_key"
    private const val PREFS_NAME = "studysync_encrypted_vault"
    private val keyLock = Any()

    private fun getOrCreateKey(): SecretKey {
        synchronized(keyLock) {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
            val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            val spec = KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
            keyGen.init(spec)
            return keyGen.generateKey()
        }
    }

    fun putSecret(context: Context, key: String, plaintext: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        val encoded = Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(ciphertext, Base64.NO_WRAP)
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(key, encoded)
            .apply()
    }

    fun getSecret(context: Context, key: String): String? {
        val stored = context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(key, null) ?: return null
        val parts = stored.split(":")
        if (parts.size != 2) return null
        return try {
            val iv = Base64.decode(parts[0], Base64.NO_WRAP)
            val ciphertext = Base64.decode(parts[1], Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    fun deleteSecret(context: Context, key: String) {
        context.applicationContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(key)
            .apply()
    }
}

object WorkspaceFileLock {
    const val WORKSPACE_FILENAME = "studysync_workspace.json"
    private val lock = Any()

    fun readWorkspaceJson(context: Context): String? {
        synchronized(lock) {
            val file = File(context.applicationContext.filesDir, WORKSPACE_FILENAME)
            return if (file.exists()) {
                try {
                    file.readText(Charsets.UTF_8)
                } catch (_: Exception) {
                    null
                }
            } else {
                null
            }
        }
    }

    fun writeWorkspaceJson(context: Context, json: String) {
        synchronized(lock) {
            val dir = context.applicationContext.filesDir
            val target = File(dir, WORKSPACE_FILENAME)
            val tmp = File(dir, "$WORKSPACE_FILENAME.tmp")
            tmp.writeText(json, Charsets.UTF_8)
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
        }
    }

    fun updateWorkspaceAtomically(
        context: Context,
        transform: (JSONObject) -> Unit
    ): JSONObject {
        synchronized(lock) {
            val raw = readWorkspaceJson(context)
            val root = if (!raw.isNullOrBlank()) {
                try {
                    JSONObject(raw)
                } catch (_: Exception) {
                    JSONObject()
                }
            } else {
                JSONObject()
            }
            transform(root)
            writeWorkspaceJson(context, root.toString())
            return root
        }
    }
}

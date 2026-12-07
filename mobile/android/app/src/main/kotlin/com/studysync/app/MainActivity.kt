package com.studysync.app

import android.app.Activity
import android.app.Dialog
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_KEYSTORE = "com.studysync/keystore"
        private const val CHANNEL_FILES = "com.studysync/files"
        private const val CHANNEL_LMS_WEBVIEW = "com.studysync/lms_webview"
        private const val KEY_ALIAS = "studysync_vault_aes_key"
        private const val PREFS_NAME = "studysync_encrypted_vault"
        private const val REQ_OPEN_TREE = 4102
    }

    private var pendingSharedPaths: MutableList<String> = mutableListOf()
    private var pendingSafResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        handleIncomingShareIntent(intent)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_KEYSTORE)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "putSecret" -> {
                        val key = call.argument<String>("key")
                        val value = call.argument<String>("value")
                        if (key == null || value == null) {
                            result.error("INVALID_ARGS", "key ve value zorunludur", null)
                        } else {
                            putEncryptedSecret(key, value)
                            result.success(true)
                        }
                    }
                    "getSecret" -> {
                        val key = call.argument<String>("key")
                        if (key == null) {
                            result.error("INVALID_ARGS", "key zorunludur", null)
                        } else {
                            result.success(getEncryptedSecret(key))
                        }
                    }
                    "deleteSecret" -> {
                        val key = call.argument<String>("key")
                        if (key != null) {
                            getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
                                .edit()
                                .remove(key)
                                .apply()
                        }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_FILES)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeSharedFiles" -> {
                        val copy = pendingSharedPaths.toList()
                        pendingSharedPaths.clear()
                        result.success(copy)
                    }
                    "pickSafDirectory" -> {
                        pendingSafResult = result
                        val treeIntent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        }
                        startActivityForResult(treeIntent, REQ_OPEN_TREE)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_LMS_WEBVIEW)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openLoginWebView" -> {
                        val loginUrl = call.argument<String>("loginUrl")
                        val targetDomain = call.argument<String>("baseUrl") ?: loginUrl
                        if (loginUrl == null) {
                            result.error("INVALID_ARGS", "loginUrl zorunludur", null)
                        } else {
                            showLmsLoginDialog(loginUrl, targetDomain ?: loginUrl, result)
                        }
                    }
                    "getCookiesForUrl" -> {
                        val url = call.argument<String>("url")
                        if (url == null) {
                            result.success("")
                        } else {
                            result.success(CookieManager.getInstance().getCookie(url) ?: "")
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingShareIntent(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_OPEN_TREE) {
            val callback = pendingSafResult
            pendingSafResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val treeUri = data.data!!
                contentResolver.takePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
                callback?.success(treeUri.toString())
            } else {
                callback?.success(null)
            }
        }
    }

    private fun handleIncomingShareIntent(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val uri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                uri?.let { copyUriToCache(it) }?.let { pendingSharedPaths.add(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                uris?.forEach { u ->
                    copyUriToCache(u)?.let { pendingSharedPaths.add(it) }
                }
            }
        }
    }

    private fun copyUriToCache(uri: Uri): String? {
        val fileName = resolveDisplayName(uri) ?: "shared_note_${System.currentTimeMillis()}"
        val destDir = File(cacheDir, "shared_notes").apply { mkdirs() }
        val destFile = File(destDir, fileName)
        return try {
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output)
                }
            }
            destFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && cursor.moveToFirst()) {
                return cursor.getString(idx)
            }
        }
        return uri.lastPathSegment
    }

    private fun getOrCreateKey(): SecretKey {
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

    private fun putEncryptedSecret(key: String, plaintext: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(plaintext.toByteArray(Charsets.UTF_8))
        val encoded = Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(ciphertext, Base64.NO_WRAP)
        getSharedPreferences(PREFS_NAME, MODE_PRIVATE)
            .edit()
            .putString(key, encoded)
            .apply()
    }

    private fun getEncryptedSecret(key: String): String? {
        val stored = getSharedPreferences(PREFS_NAME, MODE_PRIVATE).getString(key, null) ?: return null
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

    private fun showLmsLoginDialog(
        loginUrl: String,
        baseUrl: String,
        result: MethodChannel.Result
    ) {
        runOnUiThread {
            var completed = false
            val dialog = Dialog(this, android.R.style.Theme_DeviceDefault_Light_NoActionBar_Fullscreen)
            val webView = WebView(this).apply {
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                CookieManager.getInstance().setAcceptCookie(true)
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                webViewClient = object : WebViewClient() {
                    override fun onPageFinished(view: WebView?, url: String?) {
                        super.onPageFinished(view, url)
                        val currentUrl = url ?: return
                        if (!currentUrl.contains("login", ignoreCase = true) &&
                            !currentUrl.contains("cas", ignoreCase = true) &&
                            !currentUrl.contains("shibboleth", ignoreCase = true)
                        ) {
                            val cookieStr = CookieManager.getInstance().getCookie(baseUrl) ?: ""
                            if (cookieStr.isNotBlank() && !completed) {
                                completed = true
                                CookieManager.getInstance().flush()
                                dialog.dismiss()
                                result.success(cookieStr)
                            }
                        }
                    }
                }
            }
            dialog.setOnCancelListener {
                if (!completed) {
                    completed = true
                    val fallbackCookies = CookieManager.getInstance().getCookie(baseUrl) ?: ""
                    result.success(fallbackCookies)
                }
            }
            dialog.setContentView(webView)
            dialog.show()
            webView.loadUrl(loginUrl)
        }
    }
}

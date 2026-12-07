package com.studysync.app

import android.app.Activity
import android.app.Dialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.speech.tts.TextToSpeech
import android.util.Base64
import android.view.Gravity
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.security.KeyStore
import java.util.Locale
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_KEYSTORE = "com.studysync/keystore"
        private const val CHANNEL_STORAGE = "com.studysync/storage"
        private const val CHANNEL_FILES = "com.studysync/files"
        private const val CHANNEL_LMS_WEBVIEW = "com.studysync/lms_webview"
        private const val CHANNEL_TTS = "com.studysync/tts"
        private const val CHANNEL_AUTOMATION = "com.studysync/automation"

        private const val KEY_ALIAS = "studysync_vault_aes_key"
        private const val PREFS_NAME = "studysync_encrypted_vault"
        private const val WORKSPACE_FILENAME = "studysync_workspace.json"
        private const val REQ_OPEN_TREE = 4102
        private const val REQ_OPEN_DOC = 4103
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val pendingSharedPaths: MutableList<String> = mutableListOf()
    private var pendingSafResult: MethodChannel.Result? = null
    private var pendingDocResult: MethodChannel.Result? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        handleIncomingShareIntent(intent)
        initTts()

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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_STORAGE)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "readWorkspaceJson" -> {
                        ioExecutor.execute {
                            val file = File(filesDir, WORKSPACE_FILENAME)
                            val content = if (file.exists()) {
                                file.readText(Charsets.UTF_8)
                            } else {
                                null
                            }
                            runOnUiThread { result.success(content) }
                        }
                    }
                    "writeWorkspaceJson" -> {
                        val json = call.argument<String>("json")
                        if (json == null) {
                            result.error("INVALID_ARGS", "json zorunludur", null)
                        } else {
                            ioExecutor.execute {
                                val target = File(filesDir, WORKSPACE_FILENAME)
                                val tmp = File(filesDir, "$WORKSPACE_FILENAME.tmp")
                                tmp.writeText(json, Charsets.UTF_8)
                                tmp.renameTo(target)
                                runOnUiThread { result.success(true) }
                            }
                        }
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
                    "pickNoteFile" -> {
                        pendingDocResult = result
                        val openIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/pdf",
                                    "application/zip",
                                    "application/octet-stream"
                                )
                            )
                        }
                        startActivityForResult(openIntent, REQ_OPEN_DOC)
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
                    "scanSafDirectory" -> {
                        val treeUriStr = call.argument<String>("treeUri")
                        val keyword = call.argument<String>("keyword") ?: ""
                        if (treeUriStr.isNullOrBlank()) {
                            result.success(emptyList<String>())
                        } else {
                            ioExecutor.execute {
                                val scanned = AutomationScheduler.scanSafTreeRecursive(
                                    this,
                                    Uri.parse(treeUriStr),
                                    keyword
                                )
                                runOnUiThread { result.success(scanned) }
                            }
                        }
                    }
                    "saveTempFile" -> {
                        val filename = call.argument<String>("filename")
                        val bytesB64 = call.argument<String>("bytesBase64")
                        if (filename.isNullOrBlank() || bytesB64 == null) {
                            result.error("INVALID_ARGS", "filename ve bytesBase64 zorunludur", null)
                        } else {
                            ioExecutor.execute {
                                val savedPath = AutomationScheduler.saveBase64TempFile(this, filename, bytesB64)
                                runOnUiThread { result.success(savedPath) }
                            }
                        }
                    }
                    "parseNoteFile" -> {
                        val filePath = call.argument<String>("filePath")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "filePath zorunludur", null)
                        } else {
                            ioExecutor.execute {
                                try {
                                    val json = NoteParserEngine.parseFileToJson(File(filePath), cacheDir)
                                    runOnUiThread { result.success(json) }
                                } catch (e: Exception) {
                                    runOnUiThread {
                                        result.error("PARSE_ERROR", e.message ?: "Ayrıştırma hatası", null)
                                    }
                                }
                            }
                        }
                    }
                    "shareText" -> {
                        val text = call.argument<String>("text") ?: ""
                        val subject = call.argument<String>("subject") ?: "StudySync"
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_SUBJECT, subject)
                            putExtra(Intent.EXTRA_TEXT, text)
                        }
                        startActivity(Intent.createChooser(sendIntent, "Paylaş"))
                        result.success(true)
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
                    "openWebWorkspace" -> {
                        val url = call.argument<String>("url")
                        val title = call.argument<String>("title") ?: "Gemini / NotebookLM"
                        if (url == null) {
                            result.error("INVALID_ARGS", "url zorunludur", null)
                        } else {
                            showWebWorkspaceDialog(url, title, result)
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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_TTS)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "speak" -> {
                        val text = call.argument<String>("text") ?: ""
                        speakTurkish(text)
                        result.success(true)
                    }
                    "stop" -> {
                        tts?.stop()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_AUTOMATION)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "syncRules" -> {
                        val rulesJson = call.argument<String>("rulesJson") ?: "[]"
                        ioExecutor.execute {
                            AutomationScheduler.syncRules(this, rulesJson)
                            runOnUiThread { result.success(true) }
                        }
                    }
                    "cancelAll" -> {
                        AutomationScheduler.cancelAllAlarms(this)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        tts?.stop()
        tts?.shutdown()
        ioExecutor.shutdown()
        super.onDestroy()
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
                try {
                    contentResolver.takePersistableUriPermission(
                        treeUri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION
                    )
                } catch (_: Exception) {
                }
                callback?.success(treeUri.toString())
            } else {
                callback?.success(null)
            }
        } else if (requestCode == REQ_OPEN_DOC) {
            val callback = pendingDocResult
            pendingDocResult = null
            if (resultCode == Activity.RESULT_OK && data?.data != null) {
                val uri = data.data!!
                ioExecutor.execute {
                    val copied = copyUriToCache(uri, "picked_notes")
                    runOnUiThread { callback?.success(copied) }
                }
            } else {
                callback?.success(null)
            }
        }
    }

    private fun initTts() {
        tts = TextToSpeech(this) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val trRes = tts?.setLanguage(Locale.forLanguageTag("tr-TR"))
                ttsReady = trRes != TextToSpeech.LANG_MISSING_DATA &&
                    trRes != TextToSpeech.LANG_NOT_SUPPORTED
                if (!ttsReady) {
                    tts?.language = Locale.getDefault()
                    ttsReady = true
                }
            }
        }
    }

    private fun speakTurkish(text: String) {
        val engine = tts ?: return
        if (!ttsReady || text.isBlank()) return
        engine.stop()
        val maxLen = TextToSpeech.getMaxSpeechInputLength().coerceAtLeast(1000) - 100
        var start = 0
        var idx = 0
        while (start < text.length) {
            val end = (start + maxLen).coerceAtMost(text.length)
            val chunk = text.substring(start, end)
            val mode = if (idx == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
            engine.speak(chunk, mode, null, "studysync_$idx")
            start = end
            idx++
        }
    }

    private fun scanSafTree(treeUri: Uri): List<String> {
        val results = mutableListOf<String>()
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            treeUri,
            DocumentsContract.getTreeDocumentId(treeUri)
        )
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE
        )
        try {
            contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val docId = cursor.getString(0)
                    val displayName = cursor.getString(1) ?: ""
                    val mime = cursor.getString(2) ?: ""
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) continue
                    val lower = displayName.lowercase(Locale.ROOT)
                    if (lower.endsWith(".nsa") || lower.endsWith(".pdf") || lower.endsWith(".goodnotes")) {
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                        copyUriToCache(docUri, "saf_notes", displayName)?.let { results.add(it) }
                    }
                }
            }
        } catch (_: Exception) {
        }
        return results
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
                uri?.let { copyUriToCache(it, "shared_notes") }?.let { pendingSharedPaths.add(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris: ArrayList<Uri>? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                uris?.forEach { u ->
                    copyUriToCache(u, "shared_notes")?.let { pendingSharedPaths.add(it) }
                }
            }
        }
    }

    private fun copyUriToCache(uri: Uri, folder: String, overrideName: String? = null): String? {
        val rawName = overrideName ?: resolveDisplayName(uri) ?: "note_${System.currentTimeMillis()}"
        val safeName = File(rawName).name
        val destDir = File(cacheDir, folder).apply { mkdirs() }
        val destFile = File(destDir, safeName)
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
            val root = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            }
            val bar = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setBackgroundColor(Color.parseColor("#1F4E5F"))
                setPadding(32, 20, 32, 20)
            }
            val titleView = TextView(this).apply {
                text = "Üniversite LMS Girişi"
                setTextColor(Color.WHITE)
                textSize = 16f
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            }
            val doneBtn = Button(this).apply {
                text = "Tamam"
                setOnClickListener {
                    if (!completed) {
                        completed = true
                        CookieManager.getInstance().flush()
                        val cookieStr = CookieManager.getInstance().getCookie(baseUrl) ?: ""
                        dialog.dismiss()
                        result.success(cookieStr)
                    }
                }
            }
            bar.addView(titleView)
            bar.addView(doneBtn)

            val webView = WebView(this).apply {
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    0,
                    1f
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
                            !currentUrl.contains("shibboleth", ignoreCase = true) &&
                            !currentUrl.contains("giris", ignoreCase = true)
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
            root.addView(bar)
            root.addView(webView)
            dialog.setOnCancelListener {
                if (!completed) {
                    completed = true
                    val fallbackCookies = CookieManager.getInstance().getCookie(baseUrl) ?: ""
                    result.success(fallbackCookies)
                }
            }
            dialog.setContentView(root)
            dialog.show()
            webView.loadUrl(loginUrl)
        }
    }

    private fun showWebWorkspaceDialog(
        url: String,
        title: String,
        result: MethodChannel.Result
    ) {
        runOnUiThread {
            var completed = false
            val dialog = Dialog(this, android.R.style.Theme_DeviceDefault_Light_NoActionBar_Fullscreen)
            val root = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                layoutParams = ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            }
            val bar = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setBackgroundColor(Color.parseColor("#1F4E5F"))
                setPadding(24, 16, 24, 16)
            }
            val titleView = TextView(this).apply {
                text = title
                setTextColor(Color.WHITE)
                textSize = 15f
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            }
            val importClipBtn = Button(this).apply {
                text = "Panoyu Aktar"
                setOnClickListener {
                    if (!completed) {
                        completed = true
                        val clip = readClipboardText()
                        dialog.dismiss()
                        result.success(clip)
                    }
                }
            }
            val closeBtn = Button(this).apply {
                text = "Kapat"
                setOnClickListener {
                    if (!completed) {
                        completed = true
                        dialog.dismiss()
                        result.success("")
                    }
                }
            }
            bar.addView(titleView)
            bar.addView(importClipBtn)
            bar.addView(closeBtn)

            val webView = WebView(this).apply {
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    0,
                    1f
                )
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                webViewClient = WebViewClient()
            }
            root.addView(bar)
            root.addView(webView)
            dialog.setOnCancelListener {
                if (!completed) {
                    completed = true
                    result.success(readClipboardText())
                }
            }
            dialog.setContentView(root)
            dialog.show()
            webView.loadUrl(url)
        }
    }

    private fun readClipboardText(): String {
        val cm = getSystemService(CLIPBOARD_SERVICE) as? ClipboardManager ?: return ""
        val clip: ClipData = cm.primaryClip ?: return ""
        if (clip.itemCount == 0) return ""
        return clip.getItemAt(0).coerceToText(this)?.toString() ?: ""
    }
}

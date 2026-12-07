package com.studysync.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.File
import java.io.FileOutputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.min

class AutomationWorker(
    appContext: Context,
    workerParams: WorkerParameters
) : Worker(appContext, workerParams) {

    companion object {
        private const val CHANNEL_ID = "studysync_automation"
        private const val DRIVE_API_ROOT = "https://www.googleapis.com/drive/v3"
        private const val NOTEBOOK_API_ROOT = "https://notebook.googleapis.com/v1"
        private const val GEMINI_API_ROOT = "https://generativelanguage.googleapis.com/v1beta/models"
        private const val OAUTH_TOKEN_URL = "https://oauth2.googleapis.com/token"
        private const val DEDUP_WINDOW_MS = 90_000L
        private const val MAX_DRIVE_DEPTH = 4
        private const val MAX_DRIVE_FILES = 12
        private const val HTTP_CONNECT_TIMEOUT_MS = 20_000
        private const val HTTP_READ_TIMEOUT_MS = 90_000
    }

    private data class CandidateFile(
        val cachePath: String,
        val relativePath: String,
        val displayName: String
    )

    private data class HttpResponse(
        val statusCode: Int,
        val body: String
    )

    override fun doWork(): Result {
        val ruleId = inputData.getString(AutomationScheduler.EXTRA_RULE_ID)
            ?.takeIf { it.isNotBlank() } ?: return Result.success()

        val initialRaw = WorkspaceFileLock.readWorkspaceJson(applicationContext)
        val initialWorkspace = if (!initialRaw.isNullOrBlank()) {
            try {
                JSONObject(initialRaw)
            } catch (_: Exception) {
                JSONObject()
            }
        } else {
            JSONObject()
        }

        val targetRule = findRule(initialWorkspace, ruleId)
            ?: return Result.success()
        if (!targetRule.optBoolean("enabled", true)) {
            return Result.success()
        }

        // Dedup check: avoid duplicate trigger within 90 seconds
        val lastRunAtStr = targetRule.optString("last_run_at", "")
        val lastRunMs = parseIsoToEpochMs(lastRunAtStr)
        if (lastRunMs != null) {
            val elapsed = System.currentTimeMillis() - lastRunMs
            if (elapsed in 0 until DEDUP_WINDOW_MS) {
                AutomationScheduler.scheduleRule(applicationContext, targetRule)
                return Result.success()
            }
        }

        val ruleName = targetRule.optString("name", "Not Otomasyonu")
        val keyword = targetRule.optString("keyword_filter", "")
        val source = targetRule.optString("source", "safFolder")
        val action = targetRule.optString("action", "importOnly")
        val driveFolderName = targetRule.optString("drive_folder_name", "GoodNotes")
            .trim()
            .ifEmpty { "GoodNotes" }
        val settings = initialWorkspace.optJSONObject("settings") ?: JSONObject()

        var configError: String? = null
        val candidates = mutableListOf<CandidateFile>()

        if (source == "googleDrive") {
            val driveToken = getValidOAuthToken(applicationContext, "google_drive_token")
            if (driveToken.isNullOrBlank()) {
                configError = "Google Drive OAuth tokenı ayarlı değil."
            } else {
                try {
                    candidates.addAll(
                        scanGoogleDriveRecursive(
                            accessToken = driveToken,
                            folderName = driveFolderName,
                            keywordFilter = keyword
                        )
                    )
                } catch (e: Exception) {
                    configError = "Google Drive tarama hatası: ${e.message ?: "bilinmeyen hata"}"
                }
            }
        } else {
            val safUriStr = settings.optString("saf_folder_uri", "").trim()
            if (safUriStr.isBlank()) {
                configError = "SAF klasörü seçili değil."
            } else {
                val entries = AutomationScheduler.scanSafTreeEntries(
                    context = applicationContext,
                    treeUri = Uri.parse(safUriStr),
                    keywordFilter = keyword
                )
                for (entry in entries) {
                    candidates.add(
                        CandidateFile(
                            cachePath = entry.cachePath,
                            relativePath = entry.relativePath,
                            displayName = entry.displayName
                        )
                    )
                }
            }
        }

        // Snapshot existing notes & announcements before network/parsing work
        val existingNoteById = linkedMapOf<String, JSONObject>()
        val existingNotesArr = initialWorkspace.optJSONArray("notes")
        if (existingNotesArr != null) {
            for (i in 0 until existingNotesArr.length()) {
                val rec = existingNotesArr.optJSONObject(i) ?: continue
                val nbId = rec.optJSONObject("notebook")?.optString("notebook_id") ?: continue
                if (nbId.isNotBlank()) {
                    existingNoteById[nbId] = rec
                }
            }
        }
        val announcements = initialWorkspace.optJSONArray("announcements") ?: JSONArray()

        val updatedNoteRecords = linkedMapOf<String, JSONObject>()
        val createdBundles = mutableListOf<JSONObject>()
        var importedCount = 0
        var synthesizedCount = 0

        if (configError == null) {
            val nowIso = utcNowIso()
            for (candidate in candidates) {
                try {
                    val file = File(candidate.cachePath)
                    if (!file.exists()) continue

                    val displayNameWithoutExt = File(candidate.displayName)
                        .nameWithoutExtension
                        .ifBlank { candidate.displayName }

                    val parsedStr = NoteParserEngine.parseFileToJson(
                        file = file,
                        cacheDir = applicationContext.cacheDir,
                        overrideTitle = displayNameWithoutExt,
                        stableKey = candidate.relativePath
                    )
                    val parsedNb = JSONObject(parsedStr)
                    val nbId = parsedNb.optString("notebook_id")
                    if (nbId.isBlank()) continue

                    val title = parsedNb.optString("title", displayNameWithoutExt)
                    if (!AutomationScheduler.matchesKeyword("$title ${candidate.relativePath}", keyword)) {
                        continue
                    }

                    // Change detection (Bug #7): skip if existing note has identical page hashes
                    val existingRec = updatedNoteRecords[nbId] ?: existingNoteById[nbId]
                    val newPagesArr = parsedNb.optJSONArray("pages") ?: JSONArray()
                    val newPageHashes = extractPageHashes(newPagesArr)
                    if (existingRec != null) {
                        val existingPagesArr = existingRec.optJSONObject("notebook")?.optJSONArray("pages")
                        val existingPageHashes = extractPageHashes(existingPagesArr)
                        if (existingPageHashes.isNotEmpty() && existingPageHashes == newPageHashes) {
                            continue
                        }
                    }

                    val committedHashes = extractCommittedHashes(existingRec)
                    val selectedResult = selectDiffPages(newPagesArr, committedHashes)
                    val selectedPages = selectedResult.first
                    val diffSavingsPercent = selectedResult.second

                    val newRec = JSONObject().apply {
                        put("notebook", parsedNb)
                        put("updated_at", nowIso)
                        put(
                            "last_diff_savings_percent",
                            existingRec?.optDouble("last_diff_savings_percent", 0.0) ?: 0.0
                        )
                        val prevNlmUrl = existingRec?.optNonNullString("notebooklm_url", "")
                        if (!prevNlmUrl.isNullOrBlank()) {
                            put("notebooklm_url", prevNlmUrl)
                        }
                        val prevCommitted = existingRec?.optJSONObject("committed_hashes")
                        if (prevCommitted != null) {
                            put("committed_hashes", JSONObject(prevCommitted.toString()))
                        } else {
                            put("committed_hashes", JSONObject())
                        }
                    }

                    // Execute configured AI / NotebookLM action (Bug #2)
                    if (action == "importAndGemini") {
                        val apiKey = VaultCrypto.getSecret(applicationContext, "gemini_api_key")?.trim()
                        if (!apiKey.isNullOrBlank()) {
                            val bundleJson = runGeminiSynthesis(
                                apiKey = apiKey,
                                notebook = parsedNb,
                                selectedPages = selectedPages,
                                announcements = announcements,
                                diffSavingsPercent = diffSavingsPercent
                            )
                            if (bundleJson != null) {
                                createdBundles.add(bundleJson)
                                newRec.put("committed_hashes", mapToJsonObject(newPageHashes))
                                newRec.put("last_diff_savings_percent", diffSavingsPercent)
                                synthesizedCount++
                            }
                        }
                    } else if (action == "importAndNotebookLm") {
                        val nlmToken = getValidOAuthToken(applicationContext, "gemini_notebook_token")
                        val projectId = VaultCrypto.getSecret(applicationContext, "gcp_project_id")?.trim()
                        if (!nlmToken.isNullOrBlank()) {
                            val nlmUrl = pushToNotebookLm(
                                accessToken = nlmToken,
                                projectId = projectId,
                                notebook = parsedNb,
                                selectedPages = selectedPages,
                                announcements = announcements
                            )
                            if (!nlmUrl.isNullOrBlank()) {
                                newRec.put("notebooklm_url", nlmUrl)
                                newRec.put("committed_hashes", mapToJsonObject(newPageHashes))
                                newRec.put("last_diff_savings_percent", diffSavingsPercent)
                                synthesizedCount++
                            }
                        }
                    }

                    updatedNoteRecords[nbId] = newRec
                    importedCount++
                } catch (_: Exception) {
                }
            }
        }

        val summary = when {
            configError != null -> configError
            importedCount > 0 && synthesizedCount > 0 ->
                "$importedCount not otomatik alındı, $synthesizedCount özet/NotebookLM işlendi."
            importedCount > 0 ->
                "$importedCount not otomatik alındı."
            else ->
                "Yeni eşleşen not bulunamadı."
        }

        val completedIso = utcNowIso()
        val savedRulesFallback = AutomationScheduler.loadSavedRules(applicationContext)

        WorkspaceFileLock.updateWorkspaceAtomically(applicationContext) { wsJson ->
            if (updatedNoteRecords.isNotEmpty()) {
                val mergedNotes = linkedMapOf<String, JSONObject>()
                val currentNotes = wsJson.optJSONArray("notes")
                if (currentNotes != null) {
                    for (i in 0 until currentNotes.length()) {
                        val rec = currentNotes.optJSONObject(i) ?: continue
                        val nbId = rec.optJSONObject("notebook")?.optString("notebook_id") ?: continue
                        if (nbId.isNotBlank()) {
                            mergedNotes[nbId] = rec
                        }
                    }
                }
                for ((nbId, rec) in updatedNoteRecords) {
                    mergedNotes[nbId] = rec
                }
                val outNotes = JSONArray()
                mergedNotes.values.forEach { outNotes.put(it) }
                wsJson.put("notes", outNotes)
            }

            if (createdBundles.isNotEmpty()) {
                val outBundles = JSONArray()
                for (b in createdBundles.reversed()) {
                    outBundles.put(b)
                }
                val existingBundles = wsJson.optJSONArray("bundles")
                if (existingBundles != null) {
                    for (i in 0 until existingBundles.length()) {
                        outBundles.put(existingBundles.get(i))
                    }
                }
                wsJson.put("bundles", outBundles)
            }

            val wsAutos = wsJson.optJSONArray("automations") ?: savedRulesFallback
            for (i in 0 until wsAutos.length()) {
                val obj = wsAutos.optJSONObject(i) ?: continue
                if (obj.optString("id") == ruleId) {
                    obj.put("last_run_at", completedIso)
                    obj.put("last_run_summary", summary)
                    obj.put("imported_count", obj.optInt("imported_count", 0) + importedCount)
                }
            }
            wsJson.put("automations", wsAutos)
        }

        AutomationScheduler.scheduleRule(applicationContext, targetRule)
        MainActivity.notifyWorkspaceUpdated()

        if (importedCount > 0) {
            postNotification(applicationContext, "StudySync: $ruleName", summary)
        }

        return Result.success()
    }

    private fun findRule(workspaceJson: JSONObject, ruleId: String): JSONObject? {
        val wsRules = workspaceJson.optJSONArray("automations")
        if (wsRules != null) {
            for (i in 0 until wsRules.length()) {
                val obj = wsRules.optJSONObject(i) ?: continue
                if (obj.optString("id") == ruleId) return obj
            }
        }
        val diskRules = AutomationScheduler.loadSavedRules(applicationContext)
        for (i in 0 until diskRules.length()) {
            val obj = diskRules.optJSONObject(i) ?: continue
            if (obj.optString("id") == ruleId) return obj
        }
        return null
    }

    private fun getValidOAuthToken(
        context: Context,
        primarySecretKey: String,
        forceRefresh: Boolean = false
    ): String? {
        val currentToken = VaultCrypto.getSecret(context, primarySecretKey)?.trim()
        val expiryRaw = VaultCrypto.getSecret(context, "google_oauth_access_token_expiry")?.trim()
        val expiryMs = parseExpiryToEpochMs(expiryRaw)
        val isExpiredOrExpiring = expiryMs != null && System.currentTimeMillis() >= (expiryMs - 60_000L)

        if (!forceRefresh && !currentToken.isNullOrBlank() && !isExpiredOrExpiring) {
            return currentToken
        }

        val refreshToken = VaultCrypto.getSecret(context, "google_oauth_refresh_token")?.trim()
        val clientId = VaultCrypto.getSecret(context, "google_oauth_client_id")?.trim()
        val clientSecret = VaultCrypto.getSecret(context, "google_oauth_client_secret")?.trim()

        if (!refreshToken.isNullOrBlank() && !clientId.isNullOrBlank()) {
            val formParts = mutableListOf(
                "grant_type=refresh_token",
                "refresh_token=${URLEncoder.encode(refreshToken, "UTF-8")}",
                "client_id=${URLEncoder.encode(clientId, "UTF-8")}"
            )
            if (!clientSecret.isNullOrBlank()) {
                formParts.add("client_secret=${URLEncoder.encode(clientSecret, "UTF-8")}")
            }
            val resp = httpRequest(
                method = "POST",
                url = OAUTH_TOKEN_URL,
                headers = mapOf("Content-Type" to "application/x-www-form-urlencoded"),
                body = formParts.joinToString("&")
            )
            if (resp.statusCode in 200..299) {
                try {
                    val decoded = JSONObject(resp.body)
                    val newToken = decoded.optString("access_token", "").trim()
                    if (newToken.isNotEmpty()) {
                        val expiresInSec = decoded.optLong("expires_in", 3600L).coerceAtLeast(60L)
                        val newExpiryIso = epochMsToIso(System.currentTimeMillis() + expiresInSec * 1000L)
                        VaultCrypto.putSecret(context, "google_drive_token", newToken)
                        VaultCrypto.putSecret(context, "gemini_notebook_token", newToken)
                        VaultCrypto.putSecret(context, "google_oauth_access_token_expiry", newExpiryIso)
                        return newToken
                    }
                } catch (_: Exception) {
                }
            }
        }

        return currentToken?.takeIf { it.isNotEmpty() }
    }

    private fun scanGoogleDriveRecursive(
        accessToken: String,
        folderName: String,
        keywordFilter: String
    ): List<CandidateFile> {
        var token = accessToken
        val out = mutableListOf<CandidateFile>()

        var rootFolderId: String? = null
        if (folderName.isNotBlank()) {
            val escapedName = folderName.replace("\\", "\\\\").replace("'", "\\'")
            val q = URLEncoder.encode(
                "mimeType='application/vnd.google-apps.folder' and name='$escapedName' and trashed=false",
                "UTF-8"
            )
            var folderResp = httpRequest(
                method = "GET",
                url = "$DRIVE_API_ROOT/files?q=$q&fields=files(id,name)&pageSize=5",
                headers = mapOf(
                    "Authorization" to "Bearer $token",
                    "Accept" to "application/json"
                )
            )
            if (folderResp.statusCode == 401) {
                val refreshed = getValidOAuthToken(applicationContext, "google_drive_token", forceRefresh = true)
                if (!refreshed.isNullOrBlank()) {
                    token = refreshed
                    folderResp = httpRequest(
                        method = "GET",
                        url = "$DRIVE_API_ROOT/files?q=$q&fields=files(id,name)&pageSize=5",
                        headers = mapOf(
                            "Authorization" to "Bearer $token",
                            "Accept" to "application/json"
                        )
                    )
                }
            }
            if (folderResp.statusCode == 401 || folderResp.statusCode == 403) {
                throw IllegalStateException("Google Drive yetkilendirme hatası (HTTP ${folderResp.statusCode}).")
            }
            if (folderResp.statusCode in 200..299) {
                val files = JSONObject(folderResp.body).optJSONArray("files")
                if (files != null && files.length() > 0) {
                    rootFolderId = files.optJSONObject(0)?.optNonNullString("id")?.takeIf { it.isNotBlank() }
                }
            }
        }

        if (rootFolderId != null) {
            traverseDriveFolder(
                accessToken = token,
                folderId = rootFolderId,
                relPrefix = folderName,
                keywordFilter = keywordFilter,
                depth = 0,
                out = out
            )
        } else {
            // Fallback: list top-level recent files when named folder is absent
            val q = URLEncoder.encode("trashed=false", "UTF-8")
            val resp = httpRequest(
                method = "GET",
                url = "$DRIVE_API_ROOT/files?q=$q&fields=files(id,name,mimeType,modifiedTime)&orderBy=modifiedTime%20desc&pageSize=50",
                headers = mapOf(
                    "Authorization" to "Bearer $token",
                    "Accept" to "application/json"
                )
            )
            if (resp.statusCode in 200..299) {
                val files = JSONObject(resp.body).optJSONArray("files") ?: JSONArray()
                for (i in 0 until files.length()) {
                    if (out.size >= MAX_DRIVE_FILES) break
                    val item = files.optJSONObject(i) ?: continue
                    val mime = item.optString("mimeType", "")
                    if (mime == "application/vnd.google-apps.folder") continue
                    val fileId = item.optString("id", "")
                    val name = item.optString("name", "")
                    val modifiedTime = item.optString("modifiedTime", "")
                    if (fileId.isBlank() || name.isBlank()) continue
                    if (!isSupportedNoteName(name)) continue
                    val relPath = if (folderName.isNotBlank()) "$folderName/$name" else name
                    if (!AutomationScheduler.matchesKeyword(relPath, keywordFilter)) continue
                    streamDownloadDriveFile(token, fileId, name, modifiedTime)?.let { localPath ->
                        out.add(CandidateFile(localPath, relPath, name))
                    }
                }
            }
        }

        return out
    }

    private fun traverseDriveFolder(
        accessToken: String,
        folderId: String,
        relPrefix: String,
        keywordFilter: String,
        depth: Int,
        out: MutableList<CandidateFile>
    ) {
        if (depth > MAX_DRIVE_DEPTH || out.size >= MAX_DRIVE_FILES) return
        val q = URLEncoder.encode("'$folderId' in parents and trashed=false", "UTF-8")
        var pageToken: String? = null
        var pageCount = 0

        do {
            val tokenParam = if (!pageToken.isNullOrBlank()) {
                "&pageToken=${URLEncoder.encode(pageToken, "UTF-8")}"
            } else {
                ""
            }
            val resp = httpRequest(
                method = "GET",
                url = "$DRIVE_API_ROOT/files?q=$q&fields=nextPageToken,files(id,name,mimeType,modifiedTime)&orderBy=modifiedTime%20desc&pageSize=50$tokenParam",
                headers = mapOf(
                    "Authorization" to "Bearer $accessToken",
                    "Accept" to "application/json"
                )
            )
            if (resp.statusCode !in 200..299) break
            val decoded = try {
                JSONObject(resp.body)
            } catch (_: Exception) {
                break
            }
            val files = decoded.optJSONArray("files") ?: JSONArray()
            for (i in 0 until files.length()) {
                if (out.size >= MAX_DRIVE_FILES) return
                val item = files.optJSONObject(i) ?: continue
                val fileId = item.optString("id", "")
                val name = item.optString("name", "")
                val mime = item.optString("mimeType", "")
                val modifiedTime = item.optString("modifiedTime", "")
                if (fileId.isBlank() || name.isBlank()) continue

                val relPath = if (relPrefix.isEmpty()) name else "$relPrefix/$name"
                if (mime == "application/vnd.google-apps.folder") {
                    traverseDriveFolder(
                        accessToken = accessToken,
                        folderId = fileId,
                        relPrefix = relPath,
                        keywordFilter = keywordFilter,
                        depth = depth + 1,
                        out = out
                    )
                    continue
                }

                if (!isSupportedNoteName(name)) continue
                if (!AutomationScheduler.matchesKeyword(relPath, keywordFilter)) continue

                streamDownloadDriveFile(accessToken, fileId, name, modifiedTime)?.let { localPath ->
                    out.add(CandidateFile(localPath, relPath, name))
                }
            }
            pageToken = decoded.optNonNullString("nextPageToken").takeIf { it.isNotBlank() }
            pageCount++
        } while (pageToken != null && pageCount < 4 && out.size < MAX_DRIVE_FILES)
    }

    private fun streamDownloadDriveFile(
        accessToken: String,
        fileId: String,
        displayName: String,
        modifiedTimeIso: String
    ): String? {
        val safeName = File(displayName).name
        val destDir = File(applicationContext.cacheDir, "drive_notes").apply { mkdirs() }
        val destFile = File(destDir, "${fileId}_$safeName")
        val tmpFile = File(destDir, "${fileId}_$safeName.part")
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL("$DRIVE_API_ROOT/files/$fileId?alt=media").openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = HTTP_CONNECT_TIMEOUT_MS
                readTimeout = HTTP_READ_TIMEOUT_MS
                setRequestProperty("Authorization", "Bearer $accessToken")
            }
            if (conn.responseCode !in 200..299) {
                return null
            }
            conn.inputStream.use { input ->
                FileOutputStream(tmpFile).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                    }
                }
            }
            if (!tmpFile.renameTo(destFile)) {
                tmpFile.copyTo(destFile, overwrite = true)
                tmpFile.delete()
            }
            parseIsoToEpochMs(modifiedTimeIso)?.let { ms ->
                if (ms > 0L) {
                    try {
                        destFile.setLastModified(ms)
                    } catch (_: Exception) {
                    }
                }
            }
            destFile.absolutePath
        } catch (_: Exception) {
            tmpFile.delete()
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun runGeminiSynthesis(
        apiKey: String,
        notebook: JSONObject,
        selectedPages: List<JSONObject>,
        announcements: JSONArray,
        diffSavingsPercent: Double
    ): JSONObject? {
        val pages = if (selectedPages.isNotEmpty()) {
            selectedPages
        } else {
            jsonArrayToObjectList(notebook.optJSONArray("pages"))
        }
        if (pages.isEmpty()) return null

        val hasHeavy = pages.any { p ->
            val img = p.optNonNullString("image_bytes_b64")
            if (img.isNotBlank()) return@any true
            val anns = p.optJSONArray("annotations") ?: return@any false
            for (i in 0 until anns.length()) {
                val role = anns.optJSONObject(i)?.optNonNullString("role")?.uppercase(Locale.ROOT) ?: ""
                if (role == "HOMEWORK_TASK" || role == "CONFUSED_EXPLAIN" || role == "FORMULA_THEOREM") {
                    return@any true
                }
            }
            false
        }

        val isHeavy = hasHeavy || pages.size >= 3
        val candidateModels = if (isHeavy) {
            listOf(
                "gemini-3.6-flash",
                "gemini-3.5-flash",
                "gemini-3.5-flash-lite",
                "gemini-flash-lite-latest"
            )
        } else {
            listOf(
                "gemini-3.5-flash-lite",
                "gemini-3.5-flash",
                "gemini-flash-lite-latest"
            )
        }
        val prompt = buildSynthesisPrompt(notebook, pages, announcements)

        val partsArr = JSONArray().apply {
            put(JSONObject().put("text", prompt))
            for (p in pages) {
                val imgB64 = p.optNonNullString("image_bytes_b64")
                if (imgB64.isNotBlank()) {
                    put(
                        JSONObject().put(
                            "inlineData",
                            JSONObject().apply {
                                put("mimeType", "image/jpeg")
                                put("data", imgB64)
                            }
                        )
                    )
                }
            }
        }

        val payload = JSONObject().apply {
            put(
                "contents",
                JSONArray().put(JSONObject().put("parts", partsArr))
            )
            put(
                "generationConfig",
                JSONObject().put("responseMimeType", "application/json")
            )
        }.toString()

        var usedModel = candidateModels.first()
        var resp = HttpResponse(0, "")
        for (modelCandidate in candidateModels) {
            usedModel = modelCandidate
            resp = callGeminiModel(modelCandidate, apiKey, payload)
            if (resp.statusCode in 200..299) break
            if (resp.statusCode != 404 && resp.statusCode != 429 && resp.statusCode != 503) {
                break
            }
        }
        if (resp.statusCode !in 200..299) return null

        val decoded = try {
            JSONObject(resp.body)
        } catch (_: Exception) {
            return null
        }
        val candidates = decoded.optJSONArray("candidates") ?: return null
        if (candidates.length() == 0) return null
        val respParts = candidates.optJSONObject(0)
            ?.optJSONObject("content")
            ?.optJSONArray("parts") ?: return null

        val textBuilder = StringBuilder()
        for (i in 0 until respParts.length()) {
            val part = respParts.optJSONObject(i) ?: continue
            if (part.optBoolean("thought", false)) continue
            val t = part.optString("text", "")
            if (t.isNotBlank()) {
                if (textBuilder.isNotEmpty()) textBuilder.append('\n')
                textBuilder.append(t)
            }
        }

        val rawText = textBuilder.toString().trim()
        if (rawText.isEmpty()) return null
        val parsedMap = extractJsonObject(rawText) ?: return null

        val courseName = effectiveCourseName(notebook)
        val noteId = notebook.optString("notebook_id")
        return buildStudyBundleJson(
            data = parsedMap,
            courseName = courseName,
            noteId = noteId,
            provider = "gemini_api ($usedModel)",
            diffSavingsPercent = diffSavingsPercent
        )
    }

    private fun callGeminiModel(model: String, apiKey: String, payload: String): HttpResponse {
        return httpRequest(
            method = "POST",
            url = "$GEMINI_API_ROOT/$model:generateContent",
            headers = mapOf(
                "Content-Type" to "application/json",
                "x-goog-api-key" to apiKey
            ),
            body = payload
        )
    }

    private fun pushToNotebookLm(
        accessToken: String,
        projectId: String?,
        notebook: JSONObject,
        selectedPages: List<JSONObject>,
        announcements: JSONArray
    ): String? {
        val pages = if (selectedPages.isNotEmpty()) {
            selectedPages
        } else {
            jsonArrayToObjectList(notebook.optJSONArray("pages"))
        }
        val course = effectiveCourseName(notebook)
        var token = accessToken

        fun authHeaders(tok: String): Map<String, String> {
            val map = linkedMapOf(
                "Authorization" to "Bearer $tok",
                "Content-Type" to "application/json"
            )
            if (!projectId.isNullOrBlank()) {
                map["x-goog-user-project"] = projectId
            }
            return map
        }

        var listResp = httpRequest(
            method = "GET",
            url = "$NOTEBOOK_API_ROOT/notebooks?pageSize=50",
            headers = authHeaders(token)
        )
        if (listResp.statusCode == 401) {
            val refreshed = getValidOAuthToken(applicationContext, "gemini_notebook_token", forceRefresh = true)
            if (!refreshed.isNullOrBlank()) {
                token = refreshed
                listResp = httpRequest(
                    method = "GET",
                    url = "$NOTEBOOK_API_ROOT/notebooks?pageSize=50",
                    headers = authHeaders(token)
                )
            }
        }
        if (listResp.statusCode !in 200..299) return null

        var targetNotebook: JSONObject? = null
        val targetLower = course.trim().lowercase(Locale.ROOT)
        val notebooksArr = try {
            JSONObject(listResp.body).optJSONArray("notebooks")
        } catch (_: Exception) {
            null
        }
        if (notebooksArr != null) {
            for (i in 0 until notebooksArr.length()) {
                val nb = notebooksArr.optJSONObject(i) ?: continue
                val name = nb.optNonNullString("displayName")
                    .ifBlank { nb.optNonNullString("display_name") }
                    .trim()
                if (name.lowercase(Locale.ROOT) == targetLower) {
                    targetNotebook = nb
                    break
                }
            }
        }

        if (targetNotebook == null) {
            val createResp = httpRequest(
                method = "POST",
                url = "$NOTEBOOK_API_ROOT/notebooks",
                headers = authHeaders(token),
                body = JSONObject().put("display_name", course.trim()).toString()
            )
            if (createResp.statusCode !in 200..299) return null
            targetNotebook = try {
                JSONObject(createResp.body)
            } catch (_: Exception) {
                return null
            }
        }

        val nbName = targetNotebook.optString("name", "").trim()
        if (nbName.isEmpty()) return null
        val nbId = nbName.substringAfterLast('/')

        val markdown = buildContextMarkdown(notebook, pages, announcements)
        val sourceUrl = "$NOTEBOOK_API_ROOT/${nbName.removePrefix("/")}/sources"
        val sourceBody = JSONObject().apply {
            put("display_name", "$course — StudySync Notları")
            put("mime_type", "text/markdown")
            put("text_content", JSONObject().put("content", markdown))
        }.toString()

        var srcResp = httpRequest(
            method = "POST",
            url = sourceUrl,
            headers = authHeaders(token),
            body = sourceBody
        )
        if (srcResp.statusCode == 400 && srcResp.body.contains("mime_type", ignoreCase = true)) {
            val fallbackBody = JSONObject().apply {
                put("display_name", "$course — StudySync Notları")
                put("text_content", JSONObject().put("content", markdown))
            }.toString()
            srcResp = httpRequest(
                method = "POST",
                url = sourceUrl,
                headers = authHeaders(token),
                body = fallbackBody
            )
        }
        if (srcResp.statusCode !in 200..299) return null

        return "https://notebook.google/notebook/$nbId"
    }

    private fun buildContextMarkdown(
        notebook: JSONObject,
        selectedPages: List<JSONObject>,
        announcements: JSONArray
    ): String {
        val sb = StringBuilder()
        val course = effectiveCourseName(notebook)
        val title = notebook.optString("title", course)
        val sourceFormat = notebook.optString("source_format", "noteshelf")
        val totalPages = notebook.optJSONArray("pages")?.length() ?: selectedPages.size

        sb.appendLine("# StudySync Ders Bağlamı: $course")
        sb.appendLine("- Defter: $title ($sourceFormat)")
        sb.appendLine("- Toplam sayfa: $totalPages | Seçilen: ${selectedPages.size}")
        sb.appendLine()

        for (p in selectedPages) {
            val pageIndex = p.optInt("page_index", 1)
            val sessionDate = p.optNonNullString("session_date").takeIf { it.isNotBlank() }
            val datePart = if (sessionDate != null) " | Tarih: $sessionDate" else ""
            sb.appendLine("## Sayfa $pageIndex$datePart")
            val textContent = p.optNonNullString("text_content").trim()
            if (textContent.isNotEmpty()) {
                sb.appendLine(textContent)
            }
            val anns = p.optJSONArray("annotations")
            if (anns != null && anns.length() > 0) {
                sb.appendLine("Anlamsal İşaretler:")
                for (i in 0 until anns.length()) {
                    val ann = anns.optJSONObject(i) ?: continue
                    val roleLabel = roleTurkishLabel(ann.optNonNullString("role"))
                    val strokes = ann.optInt("stroke_count", 1)
                    val hint = ann.optNonNullString("text_hint").takeIf { it.isNotBlank() }
                    val hintPart = if (hint != null) " — $hint" else ""
                    sb.appendLine("- [$roleLabel] (vuruş=$strokes)$hintPart")
                }
            }
            sb.appendLine()
        }

        if (announcements.length() > 0) {
            sb.appendLine("## Son LMS Duyuruları")
            val limit = min(announcements.length(), 8)
            for (i in 0 until limit) {
                val ann = announcements.optJSONObject(i) ?: continue
                val aTitle = ann.optString("title", "Duyuru")
                val aCourse = ann.optString("course", "")
                val aBody = ann.optString("body", "")
                sb.appendLine("- **$aTitle** ($aCourse): $aBody")
            }
            sb.appendLine()
        }

        return sb.toString().trim()
    }

    private fun buildSynthesisPrompt(
        notebook: JSONObject,
        selectedPages: List<JSONObject>,
        announcements: JSONArray
    ): String {
        val context = buildContextMarkdown(notebook, selectedPages, announcements)
        return """Sen uzman bir üniversite akademik asistanısın. Aşağıdaki ders notu sayfalarını ve LMS duyurularını analiz et.
Yeşil ödevler için doğrudan çözümden önce hint_1_method ve hint_2_first_step ipuçlarını doldur.
Tahtadan kopyalarken yapılmış olası işaret/sınır hatalarını board_error_flags içinde belirt ve her ödev için verification_check ({"lhs": "...", "rhs": "...", "variable": "x"}) alanını ekle.

Yalnızca aşağıdaki şemaya uygun geçerli JSON döndür:
{
  "feynman_summary": ["Cümle 1", "Cümle 2", "Cümle 3"],
  "key_examples_and_proofs": ["Örnek veya ispat..."],
  "board_error_flags": [{"page_index": 1, "student_wrote": "...", "likely_intended": "...", "explanation": "..."}],
  "socratic_homeworks": [{"source_page": 1, "problem_summary": "...", "hint_1_method": "...", "hint_2_first_step": "...", "full_solution_latex": "...", "verification_check": {"lhs": "(x-1)*(x+1)", "rhs": "x^2 - 1", "variable": "x"}}],
  "confused_explanations": ["Kırmızı işaretli kısımlar için sıfırdan anlatım"],
  "formulas_and_theorems": ["Mavi formül/teoremler"],
  "matched_past_questions": ["Konuyla eşleşen çıkmış soru"],
  "active_recall_cards": [{"front": "Soru", "back": "Cevap", "tags": ["konu"], "exam_trap_warning": "Varsa tuzak"}],
  "exam_traps": ["Sınav tuzakları"],
  "lms_briefing": ["Günün LMS özeti"]
}

--- DERS VERİSİ ---
$context"""
    }

    private fun buildStudyBundleJson(
        data: JSONObject,
        courseName: String,
        noteId: String,
        provider: String,
        diffSavingsPercent: Double
    ): JSONObject {
        val nowMs = System.currentTimeMillis()
        val resolvedCourse = data.optNonNullString("course_name").trim().ifEmpty { courseName }

        fun stringArray(key: String): JSONArray {
            val out = JSONArray()
            val arr = data.optJSONArray(key) ?: return out
            for (i in 0 until arr.length()) {
                if (arr.isNull(i)) continue
                val s = arr.optString(i, "").trim()
                if (s.isNotEmpty()) out.put(s)
            }
            return out
        }

        val boardErrors = JSONArray()
        val rawErrors = data.optJSONArray("board_error_flags")
        if (rawErrors != null) {
            for (i in 0 until rawErrors.length()) {
                val obj = rawErrors.optJSONObject(i) ?: continue
                boardErrors.put(
                    JSONObject().apply {
                        put("page_index", obj.optInt("page_index", 1))
                        put("student_wrote", obj.optString("student_wrote", ""))
                        put("likely_intended", obj.optString("likely_intended", ""))
                        put("explanation", obj.optString("explanation", ""))
                    }
                )
            }
        }

        val homeworks = JSONArray()
        val rawHws = data.optJSONArray("socratic_homeworks")
        if (rawHws != null) {
            for (i in 0 until rawHws.length()) {
                val obj = rawHws.optJSONObject(i) ?: continue
                homeworks.put(
                    JSONObject().apply {
                        put("source_page", obj.optInt("source_page", 1))
                        put("problem_summary", obj.optString("problem_summary", ""))
                        put("hint_1_method", obj.optString("hint_1_method", ""))
                        put("hint_2_first_step", obj.optString("hint_2_first_step", ""))
                        put("full_solution_latex", obj.optString("full_solution_latex", ""))
                        put("verification", JSONObject.NULL)
                    }
                )
            }
        }

        val cards = JSONArray()
        val rawCards = data.optJSONArray("active_recall_cards")
        if (rawCards != null) {
            for (i in 0 until rawCards.length()) {
                val obj = rawCards.optJSONObject(i) ?: continue
                val tagsOut = JSONArray()
                val rawTags = obj.optJSONArray("tags")
                if (rawTags != null) {
                    for (tIdx in 0 until rawTags.length()) {
                        val tag = rawTags.optString(tIdx, "").trim()
                        if (tag.isNotEmpty()) tagsOut.put(tag)
                    }
                }
                cards.put(
                    JSONObject().apply {
                        put("front", obj.optNonNullString("front"))
                        put("back", obj.optNonNullString("back"))
                        put("tags", tagsOut)
                        val trap = obj.optNonNullString("exam_trap_warning").takeIf { it.isNotBlank() }
                        put("exam_trap_warning", trap ?: JSONObject.NULL)
                    }
                )
            }
        }

        return JSONObject().apply {
            put("id", "bundle_$nowMs")
            put("note_id", noteId)
            put("provider", provider)
            put("course_name", resolvedCourse)
            put("generated_at", epochMsToIso(nowMs))
            put("feynman_summary", stringArray("feynman_summary"))
            put("key_examples_and_proofs", stringArray("key_examples_and_proofs"))
            put("board_error_flags", boardErrors)
            put("socratic_homeworks", homeworks)
            put("confused_explanations", stringArray("confused_explanations"))
            put("formulas_and_theorems", stringArray("formulas_and_theorems"))
            put("matched_past_questions", stringArray("matched_past_questions"))
            put("active_recall_cards", cards)
            put("exam_traps", stringArray("exam_traps"))
            put("lms_briefing", stringArray("lms_briefing"))
            put("deadlines", JSONArray())
            put("diff_savings_percent", diffSavingsPercent)
        }
    }

    private fun extractJsonObject(rawText: String): JSONObject? {
        val trimmed = rawText.trim()
        val fenceRegex = Regex("```(?:json)?\\s*([\\s\\S]*?)```", RegexOption.IGNORE_CASE)
        fenceRegex.find(trimmed)?.groupValues?.getOrNull(1)?.trim()?.let { inside ->
            try {
                return JSONObject(inside)
            } catch (_: Exception) {
            }
        }
        val start = trimmed.indexOf('{')
        val end = trimmed.lastIndexOf('}')
        if (start >= 0 && end > start) {
            try {
                return JSONObject(trimmed.substring(start, end + 1))
            } catch (_: Exception) {
            }
        }
        return null
    }

    private fun selectDiffPages(
        pagesArr: JSONArray,
        committedHashes: Map<String, String>
    ): Pair<List<JSONObject>, Double> {
        val allPages = jsonArrayToObjectList(pagesArr)
        val total = allPages.size
        if (total == 0) return emptyList<JSONObject>() to 0.0

        val changed = allPages.filter { p ->
            val pid = p.optString("page_id")
            val hash = p.optString("content_hash")
            committedHashes[pid] != hash
        }
        if (changed.isEmpty()) return allPages to 0.0

        val changedIds = changed.map { it.optString("page_id") }.toSet()
        val nonChanged = allPages.filter { it.optString("page_id") !in changedIds }

        val contextPages = if (nonChanged.isNotEmpty()) {
            val minChangedIdx = changed.minOf { it.optInt("page_index", 1) }
            val preceding = nonChanged
                .filter { it.optInt("page_index", 1) < minChangedIdx }
                .sortedBy { it.optInt("page_index", 1) }
            if (preceding.isNotEmpty()) {
                preceding.takeLast(2)
            } else {
                nonChanged.take(2)
            }
        } else {
            emptyList()
        }

        val selectedMap = linkedMapOf<String, JSONObject>()
        contextPages.forEach { selectedMap[it.optString("page_id")] = it }
        changed.forEach { selectedMap[it.optString("page_id")] = it }
        val selected = selectedMap.values.sortedBy { it.optInt("page_index", 1) }

        val rawSavings = (1.0 - (selected.size.toDouble() / total.toDouble())) * 100.0
        val savings = rawSavings.coerceIn(0.0, 95.0)
        return selected to savings
    }

    private fun extractPageHashes(pagesArr: JSONArray?): Map<String, String> {
        val map = linkedMapOf<String, String>()
        if (pagesArr == null) return map
        for (i in 0 until pagesArr.length()) {
            val p = pagesArr.optJSONObject(i) ?: continue
            val pid = p.optString("page_id")
            if (pid.isNotEmpty()) {
                map[pid] = p.optString("content_hash", "")
            }
        }
        return map
    }

    private fun extractCommittedHashes(noteRec: JSONObject?): Map<String, String> {
        val map = linkedMapOf<String, String>()
        val obj = noteRec?.optJSONObject("committed_hashes") ?: return map
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            map[k] = obj.optString(k, "")
        }
        return map
    }

    private fun mapToJsonObject(map: Map<String, String>): JSONObject {
        val obj = JSONObject()
        for ((k, v) in map) {
            obj.put(k, v)
        }
        return obj
    }

    private fun jsonArrayToObjectList(arr: JSONArray?): List<JSONObject> {
        if (arr == null) return emptyList()
        val list = mutableListOf<JSONObject>()
        for (i in 0 until arr.length()) {
            arr.optJSONObject(i)?.let { list.add(it) }
        }
        return list
    }

    private fun effectiveCourseName(notebook: JSONObject): String {
        val course = notebook.optNonNullString("course_name").trim()
        if (course.isNotEmpty()) return course
        return notebook.optNonNullString("title", "Ders").trim().ifEmpty { "Ders" }
    }

    private fun JSONObject.optNonNullString(key: String, fallback: String = ""): String {
        return if (isNull(key)) fallback else optString(key, fallback)
    }

    private fun roleTurkishLabel(role: String): String {
        return when (role.uppercase(Locale.ROOT)) {
            "HOMEWORK_TASK", "HOMEWORKTASK" -> "Ödev"
            "CONFUSED_EXPLAIN", "CONFUSEDEXPLAIN" -> "Anlaşılmayan"
            "EXAM_IMPORTANT", "EXAMIMPORTANT" -> "Sınavda Çıkar"
            "FORMULA_THEOREM", "FORMULATHEOREM" -> "Formül"
            else -> "Normal"
        }
    }

    private fun isSupportedNoteName(name: String): Boolean {
        val lower = name.lowercase(Locale.ROOT)
        return lower.endsWith(".pdf") || lower.endsWith(".goodnotes") || lower.endsWith(".nsa")
    }

    private fun httpRequest(
        method: String,
        url: String,
        headers: Map<String, String> = emptyMap(),
        body: String? = null
    ): HttpResponse {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = method
                connectTimeout = HTTP_CONNECT_TIMEOUT_MS
                readTimeout = HTTP_READ_TIMEOUT_MS
                for ((k, v) in headers) {
                    setRequestProperty(k, v)
                }
                if (body != null) {
                    doOutput = true
                    OutputStreamWriter(outputStream, Charsets.UTF_8).use { writer ->
                        writer.write(body)
                    }
                }
            }
            val code = conn.responseCode
            val stream = if (code >= 400) conn.errorStream else conn.inputStream
            val text = if (stream != null) {
                BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { it.readText() }
            } else {
                ""
            }
            HttpResponse(code, text)
        } catch (e: Exception) {
            HttpResponse(0, e.message ?: "Network error")
        } finally {
            conn?.disconnect()
        }
    }

    private fun postNotification(context: Context, title: String, body: String) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "StudySync Not Otomasyonu",
                NotificationManager.IMPORTANCE_DEFAULT
            )
            nm.createNotificationChannel(channel)
        }
        try {
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val contentIntent = PendingIntent.getActivity(
                context,
                title.hashCode(),
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            val notification = builder
                .setContentTitle(title)
                .setContentText(body)
                .setSmallIcon(android.R.drawable.ic_menu_agenda)
                .setContentIntent(contentIntent)
                .setAutoCancel(true)
                .build()
            nm.notify(title.hashCode(), notification)
        } catch (_: SecurityException) {
        }
    }

    private fun parseExpiryToEpochMs(raw: String?): Long? {
        if (raw.isNullOrBlank()) return null
        raw.toLongOrNull()?.let { num ->
            return if (num > 1_000_000_000_000L) num else num * 1000L
        }
        return parseIsoToEpochMs(raw)
    }

    private fun parseIsoToEpochMs(iso: String?): Long? {
        val trimmed = iso?.trim() ?: return null
        if (trimmed.isEmpty()) return null
        return try {
            Instant.parse(trimmed).toEpochMilli()
        } catch (_: Exception) {
            try {
                OffsetDateTime.parse(trimmed).toInstant().toEpochMilli()
            } catch (_: Exception) {
                try {
                    LocalDateTime.parse(trimmed).toInstant(ZoneOffset.UTC).toEpochMilli()
                } catch (_: Exception) {
                    null
                }
            }
        }
    }

    private fun utcNowIso(): String = epochMsToIso(System.currentTimeMillis())

    private fun epochMsToIso(ms: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date(ms))
    }
}

package com.studysync.app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.util.Calendar
import java.util.Locale

data class SafScanEntry(
    val cachePath: String,
    val relativePath: String,
    val displayName: String,
    val lastModified: Long
)

object AutomationScheduler {
    const val AUTOMATIONS_FILENAME = "studysync_automations.json"
    const val ACTION_RUN_AUTOMATION = "com.studysync.app.ACTION_RUN_AUTOMATION"
    const val EXTRA_RULE_ID = "rule_id"

    private val whitespaceRegex = Regex("\\s+")

    fun normalizeTurkish(input: String): String {
        val sb = StringBuilder(input.length)
        for (ch in input) {
            when (ch) {
                'İ', 'ı', 'I', 'i' -> sb.append('i')
                'Ö', 'ö' -> sb.append('o')
                'Ü', 'ü' -> sb.append('u')
                'Ç', 'ç' -> sb.append('c')
                'Ş', 'ş' -> sb.append('s')
                'Ğ', 'ğ' -> sb.append('g')
                else -> sb.append(ch.lowercaseChar())
            }
        }
        return sb.toString()
    }

    fun matchesKeyword(relativePath: String, keywordFilter: String): Boolean {
        val trimmed = keywordFilter.trim()
        if (trimmed.isEmpty()) return true
        val normTarget = normalizeTurkish(relativePath)
        val groups = trimmed.split(',', ';', '|')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
        if (groups.isEmpty()) return true
        return groups.any { group ->
            val words = group.split(whitespaceRegex)
                .map { normalizeTurkish(it.trim()) }
                .filter { it.isNotEmpty() }
            if (words.isEmpty()) return@any false
            val multiCharWords = words.filter { it.length >= 2 }
            val effectiveWords = if (multiCharWords.isNotEmpty()) multiCharWords else words
            effectiveWords.all { word -> normTarget.contains(word) }
        }
    }

    fun scanSafTreeEntries(
        context: Context,
        treeUri: Uri,
        keywordFilter: String = "",
        maxDepth: Int = 4
    ): List<SafScanEntry> {
        val results = mutableListOf<SafScanEntry>()
        val rootDocId = try {
            DocumentsContract.getTreeDocumentId(treeUri)
        } catch (_: Exception) {
            return results
        }
        traverseTree(context, treeUri, rootDocId, "", keywordFilter, 0, maxDepth, results)
        return results
    }

    fun scanSafTreeRecursive(
        context: Context,
        treeUri: Uri,
        keywordFilter: String = "",
        maxDepth: Int = 4
    ): List<String> {
        return scanSafTreeEntries(context, treeUri, keywordFilter, maxDepth).map { it.cachePath }
    }

    private fun traverseTree(
        context: Context,
        treeUri: Uri,
        docId: String,
        relPrefix: String,
        keywordFilter: String,
        depth: Int,
        maxDepth: Int,
        out: MutableList<SafScanEntry>
    ) {
        if (depth > maxDepth) return
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        try {
            context.contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val childId = cursor.getString(0) ?: continue
                    val displayName = cursor.getString(1) ?: ""
                    val mime = cursor.getString(2) ?: ""
                    val lastModified = if (!cursor.isNull(3)) cursor.getLong(3) else 0L
                    val relPath = if (relPrefix.isEmpty()) displayName else "$relPrefix/$displayName"

                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        traverseTree(
                            context,
                            treeUri,
                            childId,
                            relPath,
                            keywordFilter,
                            depth + 1,
                            maxDepth,
                            out
                        )
                        continue
                    }

                    val lower = displayName.lowercase(Locale.ROOT)
                    if (lower.endsWith(".nsa") || lower.endsWith(".pdf") || lower.endsWith(".goodnotes")) {
                        if (!matchesKeyword(relPath, keywordFilter)) continue
                        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, childId)
                        copyDocUriToCache(
                            context = context,
                            uri = docUri,
                            folder = "saf_notes",
                            displayName = displayName,
                            uniqueKey = childId,
                            lastModified = lastModified
                        )?.let { cachePath ->
                            out.add(
                                SafScanEntry(
                                    cachePath = cachePath,
                                    relativePath = relPath,
                                    displayName = displayName,
                                    lastModified = lastModified
                                )
                            )
                        }
                    }
                }
            }
        } catch (_: Exception) {
        }
    }

    fun copyDocUriToCache(
        context: Context,
        uri: Uri,
        folder: String,
        displayName: String,
        uniqueKey: String? = null,
        lastModified: Long = 0L
    ): String? {
        val safeName = File(displayName).name
        val destName = if (!uniqueKey.isNullOrBlank()) {
            "${uniqueKey.hashCode().toUInt().toString(16)}_$safeName"
        } else {
            safeName
        }
        val destDir = File(context.cacheDir, folder).apply { mkdirs() }
        val destFile = File(destDir, destName)
        return try {
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null
            if (lastModified > 0L) {
                try {
                    destFile.setLastModified(lastModified)
                } catch (_: Exception) {
                }
            }
            destFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    fun saveBase64TempFile(context: Context, filename: String, bytesBase64: String): String? {
        return try {
            val safeName = File(filename).name
            val destDir = File(context.cacheDir, "drive_notes").apply { mkdirs() }
            val destFile = File(destDir, safeName)
            val decoded = Base64.decode(bytesBase64, Base64.DEFAULT)
            destFile.writeBytes(decoded)
            destFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    fun canScheduleExactAlarms(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            ?: return false
        return alarmManager.canScheduleExactAlarms()
    }

    fun syncRules(context: Context, rulesJson: String) {
        val prevArray = loadSavedRules(context)
        cancelAllAlarms(context, prevArray)

        val file = File(context.filesDir, AUTOMATIONS_FILENAME)
        val tmp = File(context.filesDir, "$AUTOMATIONS_FILENAME.tmp")
        tmp.writeText(rulesJson, Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            tmp.copyTo(file, overwrite = true)
            tmp.delete()
        }

        val array = try {
            JSONArray(rulesJson)
        } catch (_: Exception) {
            JSONArray()
        }
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            if (obj.optBoolean("enabled", true)) {
                scheduleRule(context, obj)
            }
        }
    }

    fun rescheduleAllFromDisk(context: Context) {
        val array = loadSavedRules(context)
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            if (obj.optBoolean("enabled", true)) {
                scheduleRule(context, obj)
            }
        }
    }

    fun loadSavedRules(context: Context): JSONArray {
        val file = File(context.filesDir, AUTOMATIONS_FILENAME)
        if (!file.exists()) return JSONArray()
        return try {
            JSONArray(file.readText(Charsets.UTF_8))
        } catch (_: Exception) {
            JSONArray()
        }
    }

    fun cancelAllAlarms(context: Context, rules: JSONArray? = null) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val array = rules ?: loadSavedRules(context)
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val id = obj.optString("id")
            if (id.isNotEmpty()) {
                val pi = buildPendingIntent(context, id, PendingIntent.FLAG_NO_CREATE)
                if (pi != null) {
                    alarmManager.cancel(pi)
                    pi.cancel()
                }
            }
        }
    }

    fun scheduleRule(context: Context, ruleObj: JSONObject) {
        val id = ruleObj.optString("id")
        if (id.isBlank()) return
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val triggerAt = computeNextTriggerMillis(ruleObj)
        val pi = buildPendingIntent(context, id, PendingIntent.FLAG_UPDATE_CURRENT) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            if (alarmManager.canScheduleExactAlarms()) {
                try {
                    alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
                } catch (_: SecurityException) {
                    alarmManager.setWindow(AlarmManager.RTC_WAKEUP, triggerAt, 60_000L, pi)
                }
            } else {
                alarmManager.setWindow(AlarmManager.RTC_WAKEUP, triggerAt, 60_000L, pi)
            }
        } else {
            alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pi)
        }
    }

    fun computeNextTriggerMillis(ruleObj: JSONObject): Long {
        val hour = ruleObj.optInt("hour", 21).coerceIn(0, 23)
        val minute = ruleObj.optInt("minute", 0).coerceIn(0, 59)
        val daysArr = ruleObj.optJSONArray("weekdays")
        val targetDays = mutableSetOf<Int>()
        if (daysArr != null) {
            for (i in 0 until daysArr.length()) {
                val dartDay = daysArr.optInt(i, -1)
                if (dartDay in 1..7) {
                    // Dart: 1=Mon..7=Sun -> Calendar: 2=Mon..7=Sat, 1=Sun
                    val calDay = if (dartDay == 7) Calendar.SUNDAY else dartDay + 1
                    targetDays.add(calDay)
                }
            }
        }
        if (targetDays.isEmpty()) {
            targetDays.addAll(
                listOf(
                    Calendar.MONDAY,
                    Calendar.TUESDAY,
                    Calendar.WEDNESDAY,
                    Calendar.THURSDAY,
                    Calendar.FRIDAY,
                    Calendar.SATURDAY,
                    Calendar.SUNDAY
                )
            )
        }

        val now = Calendar.getInstance()
        val candidate = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, hour)
            set(Calendar.MINUTE, minute)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }

        for (offset in 0..7) {
            val probe = candidate.clone() as Calendar
            probe.add(Calendar.DAY_OF_YEAR, offset)
            val dow = probe.get(Calendar.DAY_OF_WEEK)
            if (dow in targetDays && probe.timeInMillis > now.timeInMillis + 5_000L) {
                return probe.timeInMillis
            }
        }
        candidate.add(Calendar.DAY_OF_YEAR, 1)
        return candidate.timeInMillis
    }

    private fun buildPendingIntent(context: Context, ruleId: String, extraFlags: Int): PendingIntent? {
        val intent = Intent(context, AutomationReceiver::class.java).apply {
            action = ACTION_RUN_AUTOMATION
            putExtra(EXTRA_RULE_ID, ruleId)
        }
        return PendingIntent.getBroadcast(
            context,
            ruleId.hashCode(),
            intent,
            extraFlags or PendingIntent.FLAG_IMMUTABLE
        )
    }
}

package com.studysync.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors

class AutomationReceiver : BroadcastReceiver() {
    companion object {
        private const val CHANNEL_ID = "studysync_automation"
        private const val WORKSPACE_FILENAME = "studysync_workspace.json"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            AutomationScheduler.rescheduleAllFromDisk(context)
            return
        }
        if (intent.action != AutomationScheduler.ACTION_RUN_AUTOMATION) return

        val ruleId = intent.getStringExtra(AutomationScheduler.EXTRA_RULE_ID) ?: return
        val pendingResult = goAsync()
        Executors.newSingleThreadExecutor().execute {
            try {
                executeRuleInBackground(context, ruleId)
            } finally {
                pendingResult.finish()
            }
        }
    }

    private fun executeRuleInBackground(context: Context, ruleId: String) {
        val rules = AutomationScheduler.loadSavedRules(context)
        var targetRule: JSONObject? = null
        for (i in 0 until rules.length()) {
            val obj = rules.optJSONObject(i) ?: continue
            if (obj.optString("id") == ruleId) {
                targetRule = obj
                break
            }
        }
        if (targetRule == null || !targetRule.optBoolean("enabled", true)) return

        val workspaceFile = File(context.filesDir, WORKSPACE_FILENAME)
        val workspaceJson = if (workspaceFile.exists()) {
            try {
                JSONObject(workspaceFile.readText(Charsets.UTF_8))
            } catch (_: Exception) {
                JSONObject()
            }
        } else {
            JSONObject()
        }

        val settings = workspaceJson.optJSONObject("settings") ?: JSONObject()
        val safUriStr = settings.optString("saf_folder_uri", "")
        val ruleName = targetRule.optString("name", "Not Otomasyonu")
        val keyword = targetRule.optString("keyword_filter", "")

        var importedCount = 0
        if (safUriStr.isNotBlank()) {
            val scanned = AutomationScheduler.scanSafTreeRecursive(
                context,
                Uri.parse(safUriStr),
                keyword
            )
            val existingNotes = workspaceJson.optJSONArray("notes") ?: JSONArray()
            val noteById = linkedMapOf<String, JSONObject>()
            for (i in 0 until existingNotes.length()) {
                val rec = existingNotes.optJSONObject(i) ?: continue
                val nbId = rec.optJSONObject("notebook")?.optString("notebook_id") ?: continue
                noteById[nbId] = rec
            }

            val nowIso = utcNowIso()
            for (path in scanned) {
                try {
                    val parsedStr = NoteParserEngine.parseFileToJson(File(path), context.cacheDir)
                    val parsedNb = JSONObject(parsedStr)
                    val nbId = parsedNb.optString("notebook_id")
                    if (nbId.isBlank()) continue

                    val prev = noteById[nbId]
                    val newRec = JSONObject().apply {
                        put("notebook", parsedNb)
                        put("updated_at", nowIso)
                        put("last_diff_savings_percent", prev?.optDouble("last_diff_savings_percent", 0.0) ?: 0.0)
                        if (prev?.has("notebooklm_url") == true) {
                            put("notebooklm_url", prev.optString("notebooklm_url"))
                        }
                        if (prev?.has("committed_hashes") == true) {
                            put("committed_hashes", prev.optJSONObject("committed_hashes"))
                        }
                    }
                    noteById[nbId] = newRec
                    importedCount++
                } catch (_: Exception) {
                }
            }

            val updatedNotes = JSONArray()
            noteById.values.forEach { updatedNotes.put(it) }
            workspaceJson.put("notes", updatedNotes)
        }

        val summary = if (safUriStr.isBlank()) {
            "SAF klasörü seçili değil."
        } else if (importedCount > 0) {
            "$importedCount not otomatik alındı."
        } else {
            "Yeni eşleşen not bulunamadı."
        }

        val wsAutos = workspaceJson.optJSONArray("automations") ?: rules
        for (i in 0 until wsAutos.length()) {
            val obj = wsAutos.optJSONObject(i) ?: continue
            if (obj.optString("id") == ruleId) {
                obj.put("last_run_at", utcNowIso())
                obj.put("last_run_summary", summary)
                obj.put("imported_count", obj.optInt("imported_count", 0) + importedCount)
            }
        }
        workspaceJson.put("automations", wsAutos)

        val tmpWs = File(context.filesDir, "$WORKSPACE_FILENAME.tmp")
        tmpWs.writeText(workspaceJson.toString(), Charsets.UTF_8)
        tmpWs.renameTo(workspaceFile)

        AutomationScheduler.scheduleRule(context, targetRule)

        if (importedCount > 0) {
            postNotification(context, "StudySync: $ruleName", summary)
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
                .setAutoCancel(true)
                .build()
            nm.notify(title.hashCode(), notification)
        } catch (_: SecurityException) {
        }
    }

    private fun utcNowIso(): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date())
    }
}

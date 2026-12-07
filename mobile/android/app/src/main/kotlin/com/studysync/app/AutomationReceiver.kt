package com.studysync.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequest
import androidx.work.WorkManager

class AutomationReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AutomationScheduler.ACTION_RUN_AUTOMATION) return
        val ruleId = intent.getStringExtra(AutomationScheduler.EXTRA_RULE_ID)
            ?.takeIf { it.isNotBlank() } ?: return

        val inputData = Data.Builder()
            .putString(AutomationScheduler.EXTRA_RULE_ID, ruleId)
            .build()

        val request = OneTimeWorkRequest.Builder(AutomationWorker::class.java)
            .setInputData(inputData)
            .build()

        WorkManager.getInstance(context).enqueueUniqueWork(
            "studysync_auto_$ruleId",
            ExistingWorkPolicy.KEEP,
            request
        )
    }
}

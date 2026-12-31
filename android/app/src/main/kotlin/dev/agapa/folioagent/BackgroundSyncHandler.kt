package dev.agapa.folioagent

import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import androidx.work.Constraints
import androidx.work.Data
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.TimeUnit

/**
 * Android `WorkManager` worker triggering battery-aware periodic library rescans.
 *
 * When the app UI engine is live, dispatches directly over `BackgroundSyncHandler.activeChannel`;
 * otherwise records a pending rescan marker in shared preferences so the next app resume
 * reconciles immediately without consuming excess battery or violating Doze.
 */
class LibraryRescanWorker(
    appContext: Context,
    workerParams: WorkerParameters,
) : Worker(appContext, workerParams) {
    override fun doWork(): Result {
        val reason = inputData.getString(KEY_REASON) ?: "workmanager_periodic"
        val dispatched = BackgroundSyncHandler.dispatchRescanFromWorker(reason)
        if (!dispatched) {
            applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putLong(KEY_PENDING_RESCAN_EPOCH_MS, System.currentTimeMillis())
                .putString(KEY_PENDING_RESCAN_REASON, reason)
                .apply()
        }
        return Result.success()
    }

    companion object {
        const val KEY_REASON = "reason"
        const val PREFS_NAME = "folio_background_sync"
        const val KEY_PENDING_RESCAN_EPOCH_MS = "pending_rescan_epoch_ms"
        const val KEY_PENDING_RESCAN_REASON = "pending_rescan_reason"
    }
}

/**
 * Android MethodChannel handler for `WorkManager` periodic rescans, SAF
 * `ContentObserver` hints, and [FolioForegroundSyncService].
 */
class BackgroundSyncHandler(
    private val context: Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val safObservers = mutableMapOf<String, ContentObserver>()

    init {
        activeInstance = this
        FolioForegroundSyncService.onUserCancelRequested = { taskId ->
            mainHandler.post {
                channel.invokeMethod("onForegroundTaskCancelled", mapOf("taskId" to taskId))
            }
        }
        flushPendingWorkerRescanIfAny()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "schedulePeriodicRescan" -> {
                val intervalMinutes = (call.argument<Int>("intervalMinutes") ?: 60).coerceAtLeast(15)
                val requireCharging = call.argument<Boolean>("requireCharging") ?: true
                val requireBatteryNotLow = call.argument<Boolean>("requireBatteryNotLow") ?: true
                schedulePeriodicRescan(intervalMinutes, requireCharging, requireBatteryNotLow)
                result.success(null)
            }
            "cancelPeriodicRescan" -> {
                cancelPeriodicRescan()
                result.success(null)
            }
            "triggerImmediateRescan" -> {
                val reason = call.argument<String>("reason") ?: "manual"
                val request = OneTimeWorkRequestBuilder<LibraryRescanWorker>()
                    .setInputData(Data.Builder().putString(LibraryRescanWorker.KEY_REASON, reason).build())
                    .build()
                WorkManager.getInstance(context).enqueue(request)
                result.success(true)
            }
            "startForegroundTask", "updateForegroundTask" -> {
                val taskId = call.argument<String>("taskId") ?: "folio_library_indexing"
                val kind = call.argument<String>("kind") ?: "indexing"
                val title = call.argument<String>("title") ?: "Indexing local documents"
                val detail = call.argument<String>("detail") ?: ""
                val progress = call.argument<Int>("progress") ?: 0
                val maxProgress = call.argument<Int>("maxProgress") ?: 100
                val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                val cancellable = call.argument<Boolean>("cancellable") ?: true

                val entry = FolioForegroundSyncService.ActiveTaskEntry(
                    taskId = taskId,
                    kind = kind,
                    title = title,
                    detail = detail,
                    progress = progress,
                    maxProgress = maxProgress,
                    indeterminate = indeterminate,
                    cancellable = cancellable,
                )
                if (FolioForegroundSyncService.updateRunningTaskIfActive(entry)) {
                    result.success(true)
                    return
                }

                val intent = Intent(context, FolioForegroundSyncService::class.java).apply {
                    action = FolioForegroundSyncService.ACTION_START_OR_UPDATE
                    putExtra(FolioForegroundSyncService.EXTRA_TASK_ID, taskId)
                    putExtra(FolioForegroundSyncService.EXTRA_TASK_KIND, kind)
                    putExtra(FolioForegroundSyncService.EXTRA_TITLE, title)
                    putExtra(FolioForegroundSyncService.EXTRA_DETAIL, detail)
                    putExtra(FolioForegroundSyncService.EXTRA_PROGRESS, progress)
                    putExtra(FolioForegroundSyncService.EXTRA_MAX_PROGRESS, maxProgress)
                    putExtra(FolioForegroundSyncService.EXTRA_INDETERMINATE, indeterminate)
                    putExtra(FolioForegroundSyncService.EXTRA_CANCELLABLE, cancellable)
                }
                var started = false
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(intent)
                    } else {
                        context.startService(intent)
                    }
                    started = true
                } catch (_: Exception) {
                    // Android 12+ may restrict background foreground-service starts when app is not visible.
                }
                result.success(started)
            }
            "finishForegroundTask" -> {
                val taskId = call.argument<String>("taskId") ?: "folio_library_indexing"
                if (FolioForegroundSyncService.stopTaskIfActive(taskId)) {
                    result.success(null)
                    return
                }
                val intent = Intent(context, FolioForegroundSyncService::class.java).apply {
                    action = FolioForegroundSyncService.ACTION_STOP
                    putExtra(FolioForegroundSyncService.EXTRA_TASK_ID, taskId)
                }
                try {
                    context.startService(intent)
                } catch (_: Exception) {}
                result.success(null)
            }
            "registerSafObserver" -> {
                val folderId = call.argument<String>("folderId")
                val treeUri = call.argument<String>("treeUri")
                if (!folderId.isNullOrBlank() && !treeUri.isNullOrBlank()) {
                    registerSafObserver(folderId, treeUri)
                }
                result.success(null)
            }
            "unregisterSafObserver" -> {
                val folderId = call.argument<String>("folderId")
                if (!folderId.isNullOrBlank()) {
                    unregisterSafObserver(folderId)
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun schedulePeriodicRescan(
        intervalMinutes: Int,
        requireCharging: Boolean,
        requireBatteryNotLow: Boolean,
    ) {
        val prefs = context.getSharedPreferences(LibraryRescanWorker.PREFS_NAME, Context.MODE_PRIVATE)
        val sameSchedule =
            prefs.getInt(KEY_SCHEDULED_INTERVAL_MINUTES, -1) == intervalMinutes &&
                prefs.getBoolean(KEY_SCHEDULED_REQUIRE_CHARGING, !requireCharging) == requireCharging &&
                prefs.getBoolean(KEY_SCHEDULED_REQUIRE_BATTERY_NOT_LOW, !requireBatteryNotLow) == requireBatteryNotLow

        val constraints = Constraints.Builder()
            .setRequiresCharging(requireCharging)
            .setRequiresBatteryNotLow(requireBatteryNotLow)
            .build()

        val request = PeriodicWorkRequestBuilder<LibraryRescanWorker>(
            intervalMinutes.toLong(),
            TimeUnit.MINUTES,
        )
            .setInitialDelay(intervalMinutes.toLong(), TimeUnit.MINUTES)
            .setConstraints(constraints)
            .setInputData(Data.Builder().putString(LibraryRescanWorker.KEY_REASON, "workmanager_periodic").build())
            .build()

        // Keep an unchanged schedule across app restarts so opening the app never
        // resets the timer or triggers an immediate rescan; when the schedule
        // changes, re-enqueue with an explicit initial delay.
        val policy = if (sameSchedule) {
            ExistingPeriodicWorkPolicy.KEEP
        } else {
            ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE
        }

        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            UNIQUE_PERIODIC_WORK_NAME,
            policy,
            request,
        )

        if (!sameSchedule) {
            prefs.edit()
                .putInt(KEY_SCHEDULED_INTERVAL_MINUTES, intervalMinutes)
                .putBoolean(KEY_SCHEDULED_REQUIRE_CHARGING, requireCharging)
                .putBoolean(KEY_SCHEDULED_REQUIRE_BATTERY_NOT_LOW, requireBatteryNotLow)
                .apply()
        }
    }

    private fun cancelPeriodicRescan() {
        WorkManager.getInstance(context).cancelUniqueWork(UNIQUE_PERIODIC_WORK_NAME)
        context.getSharedPreferences(LibraryRescanWorker.PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_SCHEDULED_INTERVAL_MINUTES)
            .remove(KEY_SCHEDULED_REQUIRE_CHARGING)
            .remove(KEY_SCHEDULED_REQUIRE_BATTERY_NOT_LOW)
            .remove(LibraryRescanWorker.KEY_PENDING_RESCAN_EPOCH_MS)
            .remove(LibraryRescanWorker.KEY_PENDING_RESCAN_REASON)
            .apply()
    }

    private fun registerSafObserver(folderId: String, treeUriString: String) {
        unregisterSafObserver(folderId)
        try {
            val treeUri = Uri.parse(treeUriString)
            val docId = DocumentsContract.getTreeDocumentId(treeUri)
            val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, docId)
            val observer = object : ContentObserver(mainHandler) {
                override fun onChange(selfChange: Boolean) {
                    channel.invokeMethod(
                        "onSafTreeChanged",
                        mapOf("folderId" to folderId, "treeUri" to treeUriString),
                    )
                }
            }
            context.contentResolver.registerContentObserver(childrenUri, true, observer)
            safObservers[folderId] = observer
        } catch (_: Exception) {
            // Some SAF providers do not support child-document ContentObservers; scheduled rescan handles them cleanly.
        }
    }

    private fun unregisterSafObserver(folderId: String) {
        val existing = safObservers.remove(folderId) ?: return
        try {
            context.contentResolver.unregisterContentObserver(existing)
        } catch (_: Exception) {}
    }

    private fun flushPendingWorkerRescanIfAny() {
        val prefs = context.getSharedPreferences(LibraryRescanWorker.PREFS_NAME, Context.MODE_PRIVATE)
        val pendingEpoch = prefs.getLong(LibraryRescanWorker.KEY_PENDING_RESCAN_EPOCH_MS, 0L)
        if (pendingEpoch > 0L) {
            val reason = prefs.getString(LibraryRescanWorker.KEY_PENDING_RESCAN_REASON, "workmanager_deferred")
                ?: "workmanager_deferred"
            prefs.edit()
                .remove(LibraryRescanWorker.KEY_PENDING_RESCAN_EPOCH_MS)
                .remove(LibraryRescanWorker.KEY_PENDING_RESCAN_REASON)
                .apply()
            mainHandler.post {
                channel.invokeMethod("onWorkManagerRescanTriggered", mapOf("reason" to reason))
            }
        }
    }

    fun dispose() {
        for (observer in safObservers.values) {
            try {
                context.contentResolver.unregisterContentObserver(observer)
            } catch (_: Exception) {}
        }
        safObservers.clear()
        FolioForegroundSyncService.onUserCancelRequested = null
        if (activeInstance === this) {
            activeInstance = null
        }
    }

    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/background_sync"
        const val UNIQUE_PERIODIC_WORK_NAME = "folio_agent_periodic_library_rescan"
        private const val KEY_SCHEDULED_INTERVAL_MINUTES = "scheduled_interval_minutes"
        private const val KEY_SCHEDULED_REQUIRE_CHARGING = "scheduled_require_charging"
        private const val KEY_SCHEDULED_REQUIRE_BATTERY_NOT_LOW = "scheduled_require_battery_not_low"

        @Volatile
        private var activeInstance: BackgroundSyncHandler? = null

        fun dispatchRescanFromWorker(reason: String): Boolean {
            val handler = activeInstance ?: return false
            handler.mainHandler.post {
                handler.channel.invokeMethod("onWorkManagerRescanTriggered", mapOf("reason" to reason))
            }
            return true
        }
    }
}

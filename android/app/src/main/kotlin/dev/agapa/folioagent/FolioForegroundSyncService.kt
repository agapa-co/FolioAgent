package dev.agapa.folioagent

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import java.util.LinkedHashMap

/**
 * Multi-task foreground service keeping long-running offline operations alive
 * across Android app switches and screen lock.
 *
 * Tracks active tasks by `taskId` (indexing, embedding, AI assistant generation,
 * model downloads) so completing one task never kills the foreground service
 * while another task is still executing. Holds a `PARTIAL_WAKE_LOCK` while any
 * task is active and a `WifiLock` while network-backed tasks run.
 */
class FolioForegroundSyncService : Service() {
    data class ActiveTaskEntry(
        val taskId: String,
        val kind: String,
        val title: String,
        val detail: String,
        val progress: Int,
        val maxProgress: Int,
        val indeterminate: Boolean,
        val cancellable: Boolean,
    )

    companion object {
        const val CHANNEL_ID = "folio_indexing"
        const val CHANNEL_NAME = "Background processing & sync"
        const val NOTIFICATION_ID = 4101
        private const val REQUEST_CODE_OPEN_APP = 4100
        private const val REQUEST_CODE_CANCEL_ONE = 4102
        private const val REQUEST_CODE_CANCEL_ALL = 4103
        private const val WAKE_LOCK_TIMEOUT_MS = 4L * 60L * 60L * 1000L

        const val ACTION_START_OR_UPDATE = "dev.agapa.folioagent.action.FOREGROUND_SYNC_UPDATE"
        const val ACTION_STOP = "dev.agapa.folioagent.action.FOREGROUND_SYNC_STOP"
        const val ACTION_USER_CANCEL = "dev.agapa.folioagent.action.FOREGROUND_SYNC_USER_CANCEL"
        const val ACTION_USER_CANCEL_ALL = "dev.agapa.folioagent.action.FOREGROUND_SYNC_USER_CANCEL_ALL"

        const val EXTRA_TASK_ID = "taskId"
        const val EXTRA_TASK_KIND = "kind"
        const val EXTRA_TITLE = "title"
        const val EXTRA_DETAIL = "detail"
        const val EXTRA_PROGRESS = "progress"
        const val EXTRA_MAX_PROGRESS = "maxProgress"
        const val EXTRA_INDETERMINATE = "indeterminate"
        const val EXTRA_CANCELLABLE = "cancellable"

        @Volatile
        var onUserCancelRequested: ((String) -> Unit)? = null

        @Volatile
        var activeInstance: FolioForegroundSyncService? = null

        private val mainHandler = Handler(Looper.getMainLooper())

        fun updateRunningTaskIfActive(entry: ActiveTaskEntry): Boolean {
            val service = activeInstance ?: return false
            mainHandler.post {
                service.applyTaskUpdate(entry)
            }
            return true
        }

        fun stopTaskIfActive(taskId: String): Boolean {
            val service = activeInstance ?: return false
            mainHandler.post {
                service.applyTaskStop(taskId)
            }
            return true
        }
    }

    private val activeTasks = LinkedHashMap<String, ActiveTaskEntry>()
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        activeInstance = this
        val action = intent?.action
        val taskId = intent?.getStringExtra(EXTRA_TASK_ID) ?: "folio_library_indexing"

        when (action) {
            ACTION_USER_CANCEL -> {
                onUserCancelRequested?.invoke(taskId)
                applyTaskStop(taskId)
                return START_NOT_STICKY
            }
            ACTION_USER_CANCEL_ALL -> {
                val ids = activeTasks.keys.toList()
                activeTasks.clear()
                for (id in ids) {
                    onUserCancelRequested?.invoke(id)
                }
                stopSelfCleanly()
                return START_NOT_STICKY
            }
            ACTION_STOP -> {
                applyTaskStop(taskId)
                return START_NOT_STICKY
            }
        }

        val entry = ActiveTaskEntry(
            taskId = taskId,
            kind = intent?.getStringExtra(EXTRA_TASK_KIND) ?: "indexing",
            title = intent?.getStringExtra(EXTRA_TITLE) ?: "FolioAgent background task",
            detail = intent?.getStringExtra(EXTRA_DETAIL) ?: "Working offline...",
            progress = intent?.getIntExtra(EXTRA_PROGRESS, 0) ?: 0,
            maxProgress = intent?.getIntExtra(EXTRA_MAX_PROGRESS, 100) ?: 100,
            indeterminate = intent?.getBooleanExtra(EXTRA_INDETERMINATE, false) ?: false,
            cancellable = intent?.getBooleanExtra(EXTRA_CANCELLABLE, true) ?: true,
        )
        applyTaskUpdate(entry)
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        val ids = activeTasks.keys.toList()
        activeTasks.clear()
        for (id in ids) {
            onUserCancelRequested?.invoke(id)
        }
        stopSelfCleanly()
        super.onTimeout(startId, fgsType)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val ids = activeTasks.keys.toList()
        activeTasks.clear()
        for (id in ids) {
            onUserCancelRequested?.invoke(id)
        }
        stopSelfCleanly()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        activeTasks.clear()
        if (activeInstance === this) {
            activeInstance = null
        }
        super.onDestroy()
    }

    private fun applyTaskUpdate(entry: ActiveTaskEntry) {
        activeTasks[entry.taskId] = entry
        syncLocks()
        publishNotification()
    }

    private fun applyTaskStop(taskId: String) {
        activeTasks.remove(taskId)
        if (activeTasks.isEmpty()) {
            stopSelfCleanly()
        } else {
            syncLocks()
            publishNotification()
        }
    }

    private fun publishNotification() {
        ensureChannel()
        val tasks = activeTasks.values.toList()
        if (tasks.isEmpty()) {
            stopSelfCleanly()
            return
        }

        val contentPendingIntent = FolioNotificationStyle.createLaunchPendingIntent(this, REQUEST_CODE_OPEN_APP)
        val primary = tasks.first()
        val palette = FolioNotificationStyle.paletteForTaskKind(this, primary.kind)
        val largeIcon = FolioNotificationStyle.getLargeIcon(this, palette)

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_folio)
            .setColor(palette.accent)
            .setLargeIcon(largeIcon)
            .setContentIntent(contentPendingIntent)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)

        if (tasks.size == 1) {
            val single = tasks.first()
            val detailText = single.detail.ifBlank { "Working offline..." }
            val subText = if (!single.indeterminate && single.maxProgress > 0) {
                "${FolioNotificationStyle.subTextForTaskKind(single.kind)} · ${FolioNotificationStyle.flooredPercent(single.progress, single.maxProgress)}%"
            } else {
                FolioNotificationStyle.subTextForTaskKind(single.kind)
            }
            builder
                .setContentTitle(single.title)
                .setContentText(detailText)
                .setSubText(subText)
                .setStyle(NotificationCompat.BigTextStyle().bigText(detailText))
                .setProgress(single.maxProgress.coerceAtLeast(1), single.progress.coerceAtLeast(0), single.indeterminate)

            if (single.cancellable) {
                val cancelIntent = Intent(this, FolioForegroundSyncService::class.java).apply {
                    action = ACTION_USER_CANCEL
                    putExtra(EXTRA_TASK_ID, single.taskId)
                }
                val cancelPendingIntent = PendingIntent.getService(
                    this,
                    REQUEST_CODE_CANCEL_ONE,
                    cancelIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                val actionLabel = if (single.kind == "aiGeneration") "Stop" else "Cancel"
                builder.addAction(0, actionLabel, cancelPendingIntent)
            }
        } else {
            val summaryLines = tasks.map { task ->
                val pctPart = if (!task.indeterminate && task.maxProgress > 0) {
                    " (${FolioNotificationStyle.flooredPercent(task.progress, task.maxProgress)}%)"
                } else {
                    ""
                }
                if (task.detail.isNotBlank()) "${task.title}$pctPart · ${task.detail}" else "${task.title}$pctPart"
            }
            val inbox = NotificationCompat.InboxStyle()
                .setBigContentTitle("${tasks.size} background tasks running")
                .setSummaryText("${tasks.size} active")
            for (line in summaryLines.take(5)) {
                inbox.addLine(line)
            }
            builder
                .setContentTitle("FolioAgent · ${tasks.size} tasks running")
                .setContentText(summaryLines.joinToString(" · "))
                .setSubText("${tasks.size} active tasks")
                .setStyle(inbox)
                .setProgress(primary.maxProgress.coerceAtLeast(1), primary.progress.coerceAtLeast(0), primary.indeterminate)

            if (tasks.any { it.cancellable }) {
                val cancelAllIntent = Intent(this, FolioForegroundSyncService::class.java).apply {
                    action = ACTION_USER_CANCEL_ALL
                }
                val cancelAllPendingIntent = PendingIntent.getService(
                    this,
                    REQUEST_CODE_CANCEL_ALL,
                    cancelAllIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                builder.addAction(0, "Cancel all", cancelAllPendingIntent)
            }
        }

        val notification = builder.build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun syncLocks() {
        if (activeTasks.isEmpty()) {
            releaseLocks()
            return
        }

        try {
            val lock = wakeLock ?: (applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager)
                ?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FolioAgent::BackgroundTaskWakeLock")
                ?.apply { setReferenceCounted(false) }
                ?.also { wakeLock = it }
            if (lock != null && !lock.isHeld) {
                lock.acquire(WAKE_LOCK_TIMEOUT_MS)
            }
        } catch (_: Throwable) {}

        val needsWifi = activeTasks.values.any { it.kind == "modelDownload" || it.kind == "aiGeneration" }
        try {
            if (needsWifi) {
                val wifiMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                val wLock = wifiLock ?: (applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager)
                    ?.createWifiLock(wifiMode, "FolioAgent::BackgroundTaskWifiLock")
                    ?.apply { setReferenceCounted(false) }
                    ?.also { wifiLock = it }
                if (wLock != null && !wLock.isHeld) {
                    wLock.acquire()
                }
            } else {
                wifiLock?.let { if (it.isHeld) it.release() }
            }
        } catch (_: Throwable) {}
    }

    private fun releaseLocks() {
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {}
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {}
    }

    private fun stopSelfCleanly() {
        releaseLocks()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val existing = manager.getNotificationChannel(CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Ongoing progress for offline document indexing, embeddings, AI generation, and model downloads"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }
}

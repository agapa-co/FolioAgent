package dev.agapa.folioagent

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Android notification channel & progress/completion handler.
 */
class NotificationHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkPermission" -> {
                result.success(if (hasPermission()) "granted" else "denied")
            }
            "requestPermission" -> {
                if (hasPermission()) {
                    result.success(true)
                    return
                }
                if (pendingPermissionResult != null) {
                    result.success(false)
                    return
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    pendingPermissionResult = result
                    ActivityCompat.requestPermissions(
                        activity,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQUEST_CODE_NOTIFICATIONS,
                    )
                } else {
                    result.success(true)
                }
            }
            "showNotification", "showProgress" -> {
                if (!hasPermission()) {
                    result.success(null)
                    return
                }
                val id = call.argument<Int>("id") ?: 9001
                val channelId = call.argument<String>("channelId") ?: "folio_indexing"
                val channelName = call.argument<String>("channelName") ?: "Document indexing"
                val channelDescription = call.argument<String>("channelDescription") ?: ""
                val title = call.argument<String>("title") ?: "FolioAgent"
                val body = call.argument<String>("body") ?: ""
                val progress = call.argument<Int>("progress")
                val maxProgress = call.argument<Int>("maxProgress")
                val indeterminate = call.argument<Boolean>("indeterminate") ?: false
                val ongoing = call.argument<Boolean>("ongoing") ?: false

                ensureChannel(channelId, channelName, channelDescription)

                val palette = FolioNotificationStyle.paletteForChannel(activity, channelId)
                val largeIcon = FolioNotificationStyle.getLargeIcon(activity, palette)
                val contentIntent = FolioNotificationStyle.createLaunchPendingIntent(activity, REQUEST_CODE_OPEN_APP + (id and 0xFF))
                val hasDeterminateProgress = !indeterminate && progress != null && maxProgress != null && maxProgress > 0
                val subText = if (hasDeterminateProgress) {
                    "${FolioNotificationStyle.flooredPercent(progress!!, maxProgress!!)}%"
                } else {
                    FolioNotificationStyle.subTextForChannel(channelId)
                }

                val builder = NotificationCompat.Builder(activity, channelId)
                    .setSmallIcon(R.drawable.ic_stat_folio)
                    .setColor(palette.accent)
                    .setLargeIcon(largeIcon)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setSubText(subText)
                    .setContentIntent(contentIntent)
                    .setCategory(FolioNotificationStyle.categoryForChannel(channelId, ongoing))
                    .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                    .setShowWhen(true)
                    .setOngoing(ongoing)
                    .setAutoCancel(!ongoing)
                    .setOnlyAlertOnce(ongoing)
                    .setPriority(if (ongoing) NotificationCompat.PRIORITY_LOW else NotificationCompat.PRIORITY_DEFAULT)

                if (body.isNotBlank()) {
                    builder.setStyle(NotificationCompat.BigTextStyle().bigText(body))
                }

                if (progress != null && maxProgress != null && maxProgress > 0) {
                    builder.setProgress(maxProgress, progress.coerceIn(0, maxProgress), indeterminate)
                } else if (indeterminate) {
                    builder.setProgress(0, 0, true)
                }

                try {
                    NotificationManagerCompat.from(activity).notify(id, builder.build())
                } catch (_: SecurityException) {}
                result.success(null)
            }
            "cancelNotification" -> {
                val id = call.argument<Int>("id") ?: return result.success(null)
                NotificationManagerCompat.from(activity).cancel(id)
                result.success(null)
            }
            "cancelAll" -> {
                NotificationManagerCompat.from(activity).cancelAll()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != REQUEST_CODE_NOTIFICATIONS) return false
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    private fun hasPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun ensureChannel(id: String, name: String, description: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = activity.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            if (manager.getNotificationChannel(id) == null) {
                val importance = if (id == "folio_watcher") {
                    NotificationManager.IMPORTANCE_DEFAULT
                } else {
                    NotificationManager.IMPORTANCE_LOW
                }
                val channel = NotificationChannel(id, name, importance).apply {
                    this.description = description
                    enableLights(true)
                    lightColor = FolioNotificationStyle.paletteForChannel(activity, id).accent
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    fun dispose() {
        pendingPermissionResult = null
    }

    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/notifications"
        const val REQUEST_CODE_NOTIFICATIONS = 9411
        private const val REQUEST_CODE_OPEN_APP = 9500
    }
}

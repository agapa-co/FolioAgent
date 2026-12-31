package dev.agapa.folioagent

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android battery & OS Power Saver monitor (`IPowerMonitor`).
 *
 * Reads live charge level, plugged/charging state (`BatteryManager`), and OS
 * Battery Saver (`PowerManager.isPowerSaveMode`), pushing updates over the
 * MethodChannel whenever battery or Power Saver state changes.
 */
class PowerHandler(
    private val context: Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/power"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var receiverRegistered = false

    private val powerReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            val state = collectPowerState(intent)
            mainHandler.post {
                try {
                    channel.invokeMethod("onPowerStateChanged", state)
                } catch (_: Throwable) {
                    // Ignore if Dart side detached during teardown.
                }
            }
        }
    }

    init {
        registerReceiver()
    }

    private fun registerReceiver() {
        if (receiverRegistered) return
        try {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_BATTERY_CHANGED)
                addAction(Intent.ACTION_POWER_CONNECTED)
                addAction(Intent.ACTION_POWER_DISCONNECTED)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                    addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
                }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(powerReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("DEPRECATION")
                context.registerReceiver(powerReceiver, filter)
            }
            receiverRegistered = true
        } catch (_: Throwable) {
            receiverRegistered = false
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPowerState" -> result.success(collectPowerState(null))
            else -> result.notImplemented()
        }
    }

    private fun collectPowerState(receivedIntent: Intent?): Map<String, Any?> {
        val batteryIntent = if (receivedIntent?.action == Intent.ACTION_BATTERY_CHANGED) {
            receivedIntent
        } else {
            try {
                context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            } catch (_: Throwable) {
                null
            }
        }

        val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val percent = if (level >= 0 && scale > 0) {
            ((level * 100) / scale).coerceIn(0, 100)
        } else {
            null
        }

        val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val plugged = batteryIntent?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0
        val present = batteryIntent?.getBooleanExtra(BatteryManager.EXTRA_PRESENT, true) ?: (percent != null)
        val isCharging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL ||
            plugged != 0

        val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val isPowerSaveMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            powerManager?.isPowerSaveMode == true
        } else {
            false
        }

        return mapOf(
            "batteryPercent" to percent,
            "isCharging" to isCharging,
            "hasBattery" to present,
            "isPowerSaveMode" to isPowerSaveMode,
        )
    }

    fun dispose() {
        if (receiverRegistered) {
            try {
                context.unregisterReceiver(powerReceiver)
            } catch (_: Throwable) {
                // Ignore if already unregistered.
            }
            receiverRegistered = false
        }
    }
}

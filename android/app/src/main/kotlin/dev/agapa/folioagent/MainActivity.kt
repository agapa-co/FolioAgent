package dev.agapa.folioagent

import android.content.Intent
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var safHandler: SafHandler? = null
    private var ocrHandler: OcrHandler? = null
    private var hardwareHandler: HardwareHandler? = null
    private var backgroundSyncHandler: BackgroundSyncHandler? = null
    private var notificationHandler: NotificationHandler? = null
    private var powerHandler: PowerHandler? = null
    private var appUpdateHandler: AppUpdateHandler? = null
    private var shareCaptureHandler: ShareCaptureHandler? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        val safChannel = MethodChannel(messenger, SafHandler.CHANNEL_NAME)
        val handler = SafHandler(this, safChannel)
        safHandler = handler
        safChannel.setMethodCallHandler(handler)

        val ocr = OcrHandler(this)
        ocrHandler = ocr
        MethodChannel(messenger, OcrHandler.CHANNEL_NAME)
            .setMethodCallHandler(ocr)

        val hardware = HardwareHandler(this)
        hardwareHandler = hardware
        MethodChannel(messenger, HardwareHandler.CHANNEL_NAME)
            .setMethodCallHandler(hardware)

        val bgChannel = MethodChannel(messenger, BackgroundSyncHandler.CHANNEL_NAME)
        val bgHandler = BackgroundSyncHandler(this, bgChannel)
        backgroundSyncHandler = bgHandler
        bgChannel.setMethodCallHandler(bgHandler)

        val notifications = NotificationHandler(this)
        notificationHandler = notifications
        MethodChannel(messenger, NotificationHandler.CHANNEL_NAME)
            .setMethodCallHandler(notifications)

        val powerChannel = MethodChannel(messenger, PowerHandler.CHANNEL_NAME)
        val power = PowerHandler(this, powerChannel)
        powerHandler = power
        powerChannel.setMethodCallHandler(power)

        val updateHandler = AppUpdateHandler(this)
        appUpdateHandler = updateHandler
        MethodChannel(messenger, AppUpdateHandler.CHANNEL_NAME)
            .setMethodCallHandler(updateHandler)

        val shareChannel = MethodChannel(messenger, ShareCaptureHandler.CHANNEL_NAME)
        val shareHandler = ShareCaptureHandler(this, shareChannel)
        shareCaptureHandler = shareHandler
        shareChannel.setMethodCallHandler(shareHandler)
        shareHandler.handleIncomingIntent(intent, isWarmStart = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        shareCaptureHandler?.handleIncomingIntent(intent, isWarmStart = true)
    }

    @Deprecated("Overrides FlutterActivity.onActivityResult for SAF pickers")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (safHandler?.onActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (notificationHandler?.onRequestPermissionsResult(requestCode, grantResults) == true) {
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onDestroy() {
        safHandler?.dispose()
        safHandler = null
        ocrHandler?.dispose()
        ocrHandler = null
        hardwareHandler = null
        backgroundSyncHandler?.dispose()
        backgroundSyncHandler = null
        notificationHandler?.dispose()
        notificationHandler = null
        powerHandler?.dispose()
        powerHandler = null
        appUpdateHandler = null
        shareCaptureHandler?.dispose()
        shareCaptureHandler = null
        super.onDestroy()
    }
}

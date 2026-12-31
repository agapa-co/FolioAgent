package dev.agapa.folioagent

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native Android bridge for GitHub Releases updates:
 * - Opens HTTPS release/download URLs in the system browser
 * - Exposes `Build.SUPPORTED_ABIS` for exact split-APK selection
 * - Checks/requests `REQUEST_INSTALL_PACKAGES` and launches `FileProvider`-backed
 * APK installation scoped strictly to `cacheDir/updates/`.
 */
class AppUpdateHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/app_update"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openUrl" -> {
                val url = call.argument<String>("url")?.trim()
                if (url.isNullOrEmpty() || (!url.startsWith("https://") && !url.startsWith("http://"))) {
                    result.error("INVALID_URL", "Expected an http or https URL.", null)
                    return
                }
                try {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(intent)
                    result.success(null)
                } catch (_: ActivityNotFoundException) {
                    result.error("NO_BROWSER", "No browser app is available to open this link.", null)
                } catch (e: Throwable) {
                    result.error("OPEN_URL_FAILED", e.message ?: "Failed to open URL.", null)
                }
            }

            "getSupportedAbis" -> {
                val abis = Build.SUPPORTED_ABIS?.toList() ?: emptyList()
                result.success(abis)
            }

            "canInstallPackages" -> {
                val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    activity.packageManager.canRequestPackageInstalls()
                } else {
                    true
                }
                result.success(allowed)
            }

            "openUnknownSourcesSettings" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    try {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:${activity.packageName}"),
                        ).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        activity.startActivity(intent)
                        result.success(null)
                    } catch (e: Throwable) {
                        result.error("SETTINGS_FAILED", e.message ?: "Could not open install permission settings.", null)
                    }
                } else {
                    result.success(null)
                }
            }

            "installApk" -> {
                val filePath = call.argument<String>("filePath")?.trim()
                if (filePath.isNullOrEmpty()) {
                    result.error("INVALID_PATH", "Missing APK file path.", null)
                    return
                }
                val apkFile = File(filePath)
                if (!apkFile.exists() || !apkFile.isFile || !apkFile.name.endsWith(".apk", ignoreCase = true)) {
                    result.error("INVALID_APK", "APK file does not exist or is invalid.", null)
                    return
                }
                try {
                    val authority = "${activity.packageName}.updateprovider"
                    val contentUri = FileProvider.getUriForFile(activity, authority, apkFile)
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(contentUri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    activity.startActivity(intent)
                    result.success(null)
                } catch (e: Throwable) {
                    result.error("INSTALL_FAILED", e.message ?: "Failed to launch Android package installer.", null)
                }
            }

            else -> result.notImplemented()
        }
    }
}

package dev.agapa.folioagent

import android.app.ActivityManager
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.StatFs
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Native Android hardware capability detector.
 *
 * Inspects live RAM (`ActivityManager.MemoryInfo`), free storage (`StatFs`),
 * CPU cores/ABI/NEON features, and Vulkan hardware support without assuming any
 * specific chipset or making network calls.
 */
class HardwareHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/hardware"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getHardwareCapabilities" -> {
                val storagePath = call.argument<String>("storagePath")
                result.success(collectCapabilities(storagePath))
            }
            else -> result.notImplemented()
        }
    }

    private fun collectCapabilities(storagePath: String?): Map<String, Any?> {
        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        activityManager?.getMemoryInfo(memInfo)

        val totalRamBytes = memInfo.totalMem
        val availableRamBytes = memInfo.availMem
        val lowMemory = memInfo.lowMemory || (activityManager?.isLowRamDevice == true)

        val freeDiskBytes = queryFreeDiskBytes(storagePath)
        val cpuCores = Runtime.getRuntime().availableProcessors()
        val abis = Build.SUPPORTED_ABIS ?: emptyArray()
        val primaryAbi = abis.firstOrNull() ?: "unknown"
        val arch = when {
            primaryAbi.contains("arm64") -> "arm64"
            primaryAbi.contains("x86_64") -> "x64"
            primaryAbi.contains("armeabi") -> "armv7"
            primaryAbi.contains("x86") -> "x86"
            else -> primaryAbi
        }

        val simd = mutableListOf<String>()
        if (arch == "arm64") {
            simd.add("NEON")
        }

        val pm = context.packageManager
        val vulkanSupported = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            pm.hasSystemFeature(PackageManager.FEATURE_VULKAN_HARDWARE_LEVEL)
        } else {
            false
        }
        var vulkanVersion: String? = null
        if (vulkanSupported && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val feature = pm.systemAvailableFeatures.firstOrNull {
                it.name == PackageManager.FEATURE_VULKAN_HARDWARE_VERSION
            }
            val ver = feature?.version ?: 0
            if (ver > 0) {
                val major = (ver shr 22) and 0x3FF
                val minor = (ver shr 12) and 0x3FF
                vulkanVersion = "$major.$minor"
            }
        }

        val openClSupported = hasAnyNativeLibraryPath(
            listOf(
                "/vendor/lib64/libOpenCL.so",
                "/system/vendor/lib64/libOpenCL.so",
                "/system/lib64/libOpenCL.so",
                "/vendor/lib64/egl/libGLES_mali.so",
                "/vendor/lib/libOpenCL.so",
            )
        )
        val fastRpcSupported = hasAnyNativeLibraryPath(
            listOf(
                "/vendor/lib64/libcdsprpc.so",
                "/system/vendor/lib64/libcdsprpc.so",
                "/vendor/lib/libcdsprpc.so",
                "/dev/adsprpc-smd",
                "/dev/fastrpc-cdsp",
            )
        )
        val socManufacturer = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MANUFACTURER.takeIf { it.isNotBlank() && it != Build.UNKNOWN }
        } else {
            null
        }
        val socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MODEL.takeIf { it.isNotBlank() && it != Build.UNKNOWN }
        } else {
            null
        }

        return mapOf(
            "totalRamBytes" to totalRamBytes,
            "availableRamBytes" to availableRamBytes,
            "lowMemory" to lowMemory,
            "freeDiskBytes" to freeDiskBytes,
            "cpuCores" to cpuCores,
            "cpuArchitecture" to arch,
            "simdFeatures" to simd,
            "vulkanSupported" to vulkanSupported,
            "vulkanVersion" to vulkanVersion,
            "openClSupported" to openClSupported,
            "fastRpcSupported" to fastRpcSupported,
            "socManufacturer" to socManufacturer,
            "socModel" to socModel,
            "sdkInt" to Build.VERSION.SDK_INT,
        )
    }

    private fun hasAnyNativeLibraryPath(paths: List<String>): Boolean {
        return try {
            paths.any { File(it).exists() }
        } catch (_: Throwable) {
            false
        }
    }

    private fun queryFreeDiskBytes(storagePath: String?): Long? {
        return try {
            val target = if (!storagePath.isNullOrBlank()) {
                val file = File(storagePath)
                if (file.exists()) file else (file.parentFile ?: context.filesDir)
            } else {
                context.filesDir
            }
            StatFs(target.absolutePath).availableBytes
        } catch (_: Throwable) {
            null
        }
    }
}

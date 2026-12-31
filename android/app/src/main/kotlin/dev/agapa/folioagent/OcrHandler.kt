package dev.agapa.folioagent

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Strictly offline on-device Android OCR bridge (`dev.folioagent.app/ocr`).
 *
 * Guarantees zero cloud or network transmission. When an optional
 * on-device bundled recognizer (such as Google ML Kit Text Recognition Latin bundled
 * artifact) is present on the classpath, it executes locally on a background executor;
 * otherwise reports clean unavailability so Flutter indexing degrades gracefully.
 */
class OcrHandler(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL_NAME = "dev.folioagent.app/ocr"
        private const val ENGINE_NAME = "Android On-Device OCR"
    }

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getStatus" -> handleGetStatus(call, result)
            "getAvailableLanguages" -> handleGetAvailableLanguages(call, result)
            "recognize" -> handleRecognize(call, result)
            "dispose" -> {
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun dispose() {
        executor.shutdownNow()
    }

    private fun isBundledMlKitPresent(): Boolean {
        return try {
            Class.forName("com.google.mlkit.vision.text.TextRecognition")
            Class.forName("com.google.mlkit.vision.text.latin.TextRecognizerOptions")
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun isBundledTesseractPresent(): Boolean {
        return try {
            Class.forName("com.googlecode.tesseract.android.TessBaseAPI")
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun scanManagedTessdataLanguages(tessdataDir: String?): List<Map<String, Any>> {
        if (tessdataDir.isNullOrBlank()) return emptyList()
        val dir = File(tessdataDir)
        if (!dir.exists() || !dir.isDirectory) return emptyList()
        val packs = mutableListOf<Map<String, Any>>()
        val files = dir.listFiles() ?: return emptyList()
        for (file in files) {
            if (!file.isFile) continue
            val name = file.name
            if (!name.endsWith(".traineddata", ignoreCase = true)) continue
            val code = name.substring(0, name.length - ".traineddata".length).lowercase()
            if (code.isBlank() || code == "osd" || code == "equ") continue
            packs.add(
                mapOf(
                    "code" to code,
                    "displayName" to if (code == "fas") "Persian (Farsi)" else code,
                    "isInstalled" to true,
                    "source" to "FolioAgent in-app pack"
                )
            )
        }
        return packs
    }

    private fun handleGetStatus(call: MethodCall, result: MethodChannel.Result) {
        val tessdataDir = call.argument<String>("tessdataDir")
        val mlKitReady = isBundledMlKitPresent()
        val tessReady = isBundledTesseractPresent()
        val managedPacks = scanManagedTessdataLanguages(tessdataDir)

        val languages = mutableListOf<Map<String, Any>>()
        if (mlKitReady) {
            languages.add(
                mapOf(
                    "code" to "eng",
                    "displayName" to "English (Latin script)",
                    "isInstalled" to true,
                    "source" to "Android On-Device ML Kit"
                )
            )
        }
        for (pack in managedPacks) {
            val code = pack["code"] as? String ?: continue
            if (languages.none { it["code"] == code }) {
                languages.add(pack)
            }
        }

        val isAvailable = mlKitReady || (tessReady && managedPacks.isNotEmpty())
        val statusMessage = when {
            tessReady && managedPacks.isNotEmpty() && mlKitReady ->
                "Ready offline (ML Kit + Tesseract in-app packs: ${managedPacks.size})"
            tessReady && managedPacks.isNotEmpty() ->
                "Ready offline (Android Tesseract with ${managedPacks.size} in-app pack(s))"
            mlKitReady && managedPacks.isNotEmpty() ->
                "Ready offline for Latin script; ${managedPacks.size} in-app .traineddata pack(s) stored locally"
            mlKitReady ->
                "Ready offline (Android on-device text recognition)"
            managedPacks.isNotEmpty() ->
                "Stored ${managedPacks.size} in-app OCR pack(s); bundle Tesseract Android runtime to execute non-Latin OCR on-device."
            else ->
                "No offline Android OCR engine is bundled in this build."
        }
        result.success(
            mapOf(
                "isAvailable" to isAvailable,
                "engineName" to ENGINE_NAME,
                "statusMessage" to statusMessage,
                "availableLanguages" to languages
            )
        )
    }

    private fun handleGetAvailableLanguages(call: MethodCall, result: MethodChannel.Result) {
        val tessdataDir = call.argument<String>("tessdataDir")
        val languages = mutableListOf<Map<String, Any>>()
        if (isBundledMlKitPresent()) {
            languages.add(
                mapOf(
                    "code" to "eng",
                    "displayName" to "English (Latin script)",
                    "isInstalled" to true,
                    "source" to "Android On-Device ML Kit"
                )
            )
        }
        for (pack in scanManagedTessdataLanguages(tessdataDir)) {
            val code = pack["code"] as? String ?: continue
            if (languages.none { it["code"] == code }) {
                languages.add(pack)
            }
        }
        result.success(languages)
    }

    private fun recognizeWithTesseract(
        bitmap: Bitmap,
        tessdataDir: String,
        languages: List<String>,
        width: Int,
        height: Int
    ): Map<String, Any>? {
        val dir = File(tessdataDir)
        val parentDir = dir.parentFile ?: return null
        val available = languages.filter { File(dir, "$it.traineddata").exists() }
        if (available.isEmpty()) return null

        val langExpr = available.joinToString("+")
        val tessClass = Class.forName("com.googlecode.tesseract.android.TessBaseAPI")
        val api = tessClass.getDeclaredConstructor().newInstance()
        try {
            val initMethod = tessClass.getMethod("init", String::class.java, String::class.java)
            val ok = initMethod.invoke(api, parentDir.absolutePath, langExpr) as? Boolean ?: false
            if (!ok) return null

            val tessBitmap = if (bitmap.config == Bitmap.Config.ARGB_8888) {
                bitmap
            } else {
                bitmap.copy(Bitmap.Config.ARGB_8888, false)
            }
            try {
                tessClass.getMethod("setImage", Bitmap::class.java).invoke(api, tessBitmap)
            } finally {
                if (tessBitmap !== bitmap) {
                    tessBitmap.recycle()
                }
            }
            val text = (tessClass.getMethod("getUTF8Text").invoke(api) as? String)?.trim() ?: ""
            val blocks = if (text.isNotEmpty()) {
                listOf(
                    mapOf(
                        "text" to text,
                        "bbox" to mapOf("x" to 0.0, "y" to 0.0, "w" to 1.0, "h" to 1.0),
                        "words" to emptyList<Map<String, Any>>()
                    )
                )
            } else {
                emptyList()
            }
            return mapOf(
                "fullText" to text,
                "imageWidth" to width,
                "imageHeight" to height,
                "languageCode" to langExpr,
                "engineName" to "Android On-Device Tesseract",
                "blocks" to blocks
            )
        } finally {
            try {
                tessClass.getMethod("recycle").invoke(api)
            } catch (_: Throwable) {
                try {
                    tessClass.getMethod("end").invoke(api)
                } catch (_: Throwable) {}
            }
        }
    }

    private fun handleRecognize(call: MethodCall, result: MethodChannel.Result) {
        val imageBytes = call.argument<ByteArray>("imageBytes")
        val tessdataDir = call.argument<String>("tessdataDir")
        val requestedLanguages = (call.argument<List<*>>("languages") ?: listOf("eng"))
            .mapNotNull { it?.toString()?.trim()?.lowercase() }
            .filter { it.isNotEmpty() }
            .ifEmpty { listOf("eng") }

        if (imageBytes == null || imageBytes.isEmpty()) {
            result.error("INVALID_INPUT", "Image bytes are empty.", null)
            return
        }

        executor.execute {
            val bitmap = BitmapFactory.decodeByteArray(imageBytes, 0, imageBytes.size)
            if (bitmap == null) {
                mainHandler.post {
                    result.error("DECODE_ERROR", "Unable to decode image bytes for offline OCR.", null)
                }
                return@execute
            }

            val width = bitmap.width.coerceAtLeast(1)
            val height = bitmap.height.coerceAtLeast(1)

            // Prefer on-device Tesseract when bundled and a matching in-app.traineddata (e.g. `fas`) is installed.
            if (!tessdataDir.isNullOrBlank() && isBundledTesseractPresent()) {
                try {
                    val tessPayload = recognizeWithTesseract(bitmap, tessdataDir, requestedLanguages, width, height)
                    if (tessPayload != null) {
                        bitmap.recycle()
                        mainHandler.post { result.success(tessPayload) }
                        return@execute
                    }
                } catch (_: Throwable) {
                    // Fall through to ML Kit when available.
                }
            }

            if (!isBundledMlKitPresent()) {
                bitmap.recycle()
                mainHandler.post {
                    result.error(
                        "OCR_UNAVAILABLE",
                        "No offline Android OCR engine is bundled in this build.",
                        null
                    )
                }
                return@execute
            }

            try {
                val inputImageClass = Class.forName("com.google.mlkit.vision.common.InputImage")
                val fromBitmap = inputImageClass.getMethod(
                    "fromBitmap",
                    android.graphics.Bitmap::class.java,
                    Int::class.javaPrimitiveType
                )
                val inputImage = fromBitmap.invoke(null, bitmap, 0)

                val optionsClass = Class.forName("com.google.mlkit.vision.text.latin.TextRecognizerOptions")
                val defaultOptions = optionsClass.getField("DEFAULT_OPTIONS").get(null)
                val recognizerInterface = Class.forName("com.google.mlkit.vision.text.TextRecognizerOptionsInterface")
                val textRecognitionClass = Class.forName("com.google.mlkit.vision.text.TextRecognition")
                val getClient = textRecognitionClass.getMethod("getClient", recognizerInterface)
                val recognizer = getClient.invoke(null, defaultOptions)

                val processMethod = recognizer.javaClass.getMethod("process", inputImageClass)
                val task = processMethod.invoke(recognizer, inputImage)

                val tasksClass = Class.forName("com.google.android.gms.tasks.Tasks")
                val awaitMethod = tasksClass.getMethod("await", Class.forName("com.google.android.gms.tasks.Task"))
                val visionText = awaitMethod.invoke(null, task)

                val payload = extractVisionTextPayload(visionText, width, height)
                bitmap.recycle()
                try {
                    recognizer.javaClass.getMethod("close").invoke(recognizer)
                } catch (_: Throwable) {
                    // Ignore close error.
                }
                mainHandler.post { result.success(payload) }
            } catch (e: Throwable) {
                bitmap.recycle()
                mainHandler.post {
                    result.error("OCR_ERROR", e.message ?: "Android on-device OCR failed.", null)
                }
            }
        }
    }

    private fun extractVisionTextPayload(visionText: Any?, width: Int, height: Int): Map<String, Any> {
        if (visionText == null) {
            return mapOf(
                "fullText" to "",
                "imageWidth" to width,
                "imageHeight" to height,
                "languageCode" to "eng",
                "engineName" to ENGINE_NAME,
                "blocks" to emptyList<Map<String, Any>>()
            )
        }
        val fullText = (visionText.javaClass.getMethod("getText").invoke(visionText) as? String) ?: ""
        val rawBlocks = (visionText.javaClass.getMethod("getTextBlocks").invoke(visionText) as? List<*>) ?: emptyList<Any>()
        val blocks = mutableListOf<Map<String, Any>>()

        for (block in rawBlocks) {
            if (block == null) continue
            val blockText = (block.javaClass.getMethod("getText").invoke(block) as? String)?.trim() ?: ""
            if (blockText.isEmpty()) continue
            val blockRect = block.javaClass.getMethod("getBoundingBox").invoke(block) as? android.graphics.Rect
            val words = mutableListOf<Map<String, Any>>()
            val lines = (block.javaClass.getMethod("getLines").invoke(block) as? List<*>) ?: emptyList<Any>()
            for (line in lines) {
                if (line == null) continue
                val elements = (line.javaClass.getMethod("getElements").invoke(line) as? List<*>) ?: emptyList<Any>()
                for (el in elements) {
                    if (el == null) continue
                    val elText = (el.javaClass.getMethod("getText").invoke(el) as? String)?.trim() ?: ""
                    val elRect = el.javaClass.getMethod("getBoundingBox").invoke(el) as? android.graphics.Rect
                    if (elText.isNotEmpty() && elRect != null) {
                        words.add(
                            mapOf(
                                "t" to elText,
                                "x" to (elRect.left.toDouble() / width).coerceIn(0.0, 1.0),
                                "y" to (elRect.top.toDouble() / height).coerceIn(0.0, 1.0),
                                "w" to (elRect.width().toDouble() / width).coerceIn(0.0, 1.0),
                                "h" to (elRect.height().toDouble() / height).coerceIn(0.0, 1.0)
                            )
                        )
                    }
                }
            }
            val bboxMap = if (blockRect != null) {
                mapOf(
                    "x" to (blockRect.left.toDouble() / width).coerceIn(0.0, 1.0),
                    "y" to (blockRect.top.toDouble() / height).coerceIn(0.0, 1.0),
                    "w" to (blockRect.width().toDouble() / width).coerceIn(0.0, 1.0),
                    "h" to (blockRect.height().toDouble() / height).coerceIn(0.0, 1.0)
                )
            } else {
                mapOf("x" to 0.0, "y" to 0.0, "w" to 1.0, "h" to 1.0)
            }
            blocks.add(
                mapOf(
                    "text" to blockText,
                    "bbox" to bboxMap,
                    "words" to words
                )
            )
        }

        return mapOf(
            "fullText" to fullText,
            "imageWidth" to width,
            "imageHeight" to height,
            "languageCode" to "eng",
            "engineName" to ENGINE_NAME,
            "blocks" to blocks
        )
    }
}

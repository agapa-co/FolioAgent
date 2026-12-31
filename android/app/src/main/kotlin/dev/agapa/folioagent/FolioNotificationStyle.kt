package dev.agapa.folioagent

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import androidx.annotation.ColorInt
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.ConcurrentHashMap

/**
 * Shared visual styling and brand emblem rendering for FolioAgent Android notifications.
 *
 * Provides channel-appropriate vibrant accent colors for Android's notification badge &
 * progress bar, a cached full-color rounded-squircle Folio Monogram large icon, floored
 * progress percentages, and launch intents.
 */
object FolioNotificationStyle {
    data class Palette(
        @ColorInt val accent: Int,
        @ColorInt val gradientStart: Int,
        @ColorInt val gradientEnd: Int,
    )

    private val largeIconCache = ConcurrentHashMap<Long, Bitmap>()

    fun paletteForChannel(context: Context, channelId: String): Palette {
        return when (channelId) {
            "folio_embedding" -> Palette(
                accent = ContextCompat.getColor(context, R.color.notification_accent_embedding),
                gradientStart = Color.parseColor("#0D9488"),
                gradientEnd = Color.parseColor("#0284C7"),
            )
            "folio_ai_assistant" -> Palette(
                accent = ContextCompat.getColor(context, R.color.notification_accent_ai),
                gradientStart = Color.parseColor("#6D28D9"),
                gradientEnd = Color.parseColor("#9333EA"),
            )
            "folio_downloads" -> Palette(
                accent = ContextCompat.getColor(context, R.color.notification_accent_download),
                gradientStart = Color.parseColor("#2563EB"),
                gradientEnd = Color.parseColor("#4F46E5"),
            )
            "folio_watcher" -> Palette(
                accent = ContextCompat.getColor(context, R.color.notification_accent_warning),
                gradientStart = Color.parseColor("#D97706"),
                gradientEnd = Color.parseColor("#EA580C"),
            )
            else -> Palette(
                accent = ContextCompat.getColor(context, R.color.notification_accent_indexing),
                gradientStart = Color.parseColor("#4F46E5"),
                gradientEnd = Color.parseColor("#7C3AED"),
            )
        }
    }

    fun paletteForTaskKind(context: Context, kind: String): Palette {
        return when (kind) {
            "embedding" -> paletteForChannel(context, "folio_embedding")
            "aiGeneration" -> paletteForChannel(context, "folio_ai_assistant")
            "modelDownload" -> paletteForChannel(context, "folio_downloads")
            else -> paletteForChannel(context, "folio_indexing")
        }
    }

    fun subTextForChannel(channelId: String): String {
        return when (channelId) {
            "folio_indexing" -> "Library"
            "folio_embedding" -> "Embeddings"
            "folio_ai_assistant" -> "AI Assistant"
            "folio_downloads" -> "Models"
            "folio_watcher" -> "Folder Monitor"
            else -> "FolioAgent"
        }
    }

    fun subTextForTaskKind(kind: String): String {
        return when (kind) {
            "embedding" -> "Embeddings"
            "aiGeneration" -> "AI Assistant"
            "modelDownload" -> "Download"
            else -> "Indexing"
        }
    }

    fun categoryForChannel(channelId: String, ongoing: Boolean): String {
        if (ongoing) return NotificationCompat.CATEGORY_PROGRESS
        return when (channelId) {
            "folio_ai_assistant" -> NotificationCompat.CATEGORY_MESSAGE
            "folio_watcher" -> NotificationCompat.CATEGORY_RECOMMENDATION
            else -> NotificationCompat.CATEGORY_STATUS
        }
    }

    /**
     * Computes a floored integer percentage in `0..100` so an incomplete task
     * (`progress < maxProgress`) never displays `100%`.
     */
    fun flooredPercent(progress: Int, maxProgress: Int): Int {
        if (maxProgress <= 0 || progress <= 0) return 0
        if (progress >= maxProgress) return 100
        return ((progress.toLong() * 100L) / maxProgress.toLong()).toInt().coerceIn(0, 99)
    }

    fun createLaunchPendingIntent(context: Context, requestCode: Int): PendingIntent {
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    /**
     * Renders (and caches) a crisp, full-color rounded-squircle Folio Monogram bitmap
     * suitable for [NotificationCompat.Builder.setLargeIcon].
     */
    fun getLargeIcon(context: Context, palette: Palette): Bitmap {
        val density = context.resources.displayMetrics.density.coerceAtLeast(1f)
        val sizePx = (48f * density).toInt().coerceIn(96, 192)
        val cacheKey = (palette.gradientStart.toLong() shl 32) xor
            (palette.gradientEnd.toLong() and 0xFFFFFFFFL) xor
            (sizePx.toLong() shl 16)
        largeIconCache[cacheKey]?.let { cached ->
            if (!cached.isRecycled) return cached
        }

        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val scale = sizePx / 512f
        canvas.scale(scale, scale)

        // Vibrant squircle background tile.
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            shader = LinearGradient(
                48f,
                32f,
                464f,
                480f,
                palette.gradientStart,
                palette.gradientEnd,
                Shader.TileMode.CLAMP,
            )
        }
        val radius = 148f
        canvas.drawRoundRect(RectF(0f, 0f, 512f, 512f), radius, radius, bgPaint)

        // Folio Monogram spine & bars.
        val solidWhite = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            style = Paint.Style.FILL
        }
        val softWhite = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(190, 255, 255, 255)
            style = Paint.Style.FILL
        }
        val sparkPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            shader = LinearGradient(
                210f,
                296f,
                302f,
                388f,
                Color.parseColor("#FEF08A"),
                Color.parseColor("#F59E0B"),
                Shader.TileMode.CLAMP,
            )
        }

        // 1. Vertical book spine: x=132..190, y=124..388, r=26
        canvas.drawRoundRect(RectF(132f, 124f, 190f, 388f), 26f, 26f, solidWhite)
        // 2. Top folio bar: x=214..380, y=124..182, r=24
        canvas.drawRoundRect(RectF(214f, 124f, 380f, 182f), 24f, 24f, solidWhite)
        // 3. Middle folio bar: x=214..326, y=214..272, r=24
        canvas.drawRoundRect(RectF(214f, 214f, 326f, 272f), 24f, 24f, softWhite)
        // 4. Warm golden 4-point citation spark centered at (256, 342), r=46
        val sparkPath = Path().apply {
            moveTo(256f, 296f)
            cubicTo(256f, 328.2f, 269.8f, 342f, 302f, 342f)
            cubicTo(269.8f, 342f, 256f, 355.8f, 256f, 388f)
            cubicTo(256f, 355.8f, 242.2f, 342f, 210f, 342f)
            cubicTo(242.2f, 342f, 256f, 328.2f, 256f, 296f)
            close()
        }
        canvas.drawPath(sparkPath, sparkPaint)

        largeIconCache[cacheKey] = bitmap
        return bitmap
    }
}

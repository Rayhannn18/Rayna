package com.rayhan.rayna

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.view.View
import android.widget.RemoteViews
import java.io.File

/**
 * Frosted dark-glass Rayna Photo Widget modeled after the lock-screen card
 * reference: rounded left photo thumbnail, "Name · Time" header, bold white
 * caption, and bottom row of quick reaction & camera buttons.
 */
class RaynaMomentWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    companion object {
        const val PREFS_NAME = "rayna_home_widgets"
        const val KEY_MOMENT_SENDER = "moment_sender"
        const val KEY_MOMENT_CAPTION = "moment_caption"
        const val KEY_MOMENT_TIME = "moment_time"
        const val MOMENT_IMAGE_FILE = "rayna_latest_moment.jpg"

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, RaynaMomentWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun updateWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val sender = prefs.getString(KEY_MOMENT_SENDER, "") ?: ""
            val caption = prefs.getString(KEY_MOMENT_CAPTION, "") ?: ""
            val time = prefs.getString(KEY_MOMENT_TIME, "") ?: ""

            val views = RemoteViews(context.packageName, R.layout.widget_rayna_moment)

            val openMomentsIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("widget_route", "/moments")
            }
            val openMomentsPending = PendingIntent.getActivity(
                context,
                1001,
                openMomentsIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val openCameraIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("widget_route", "/send")
            }
            val openCameraPending = PendingIntent.getActivity(
                context,
                1003,
                openCameraIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            views.setOnClickPendingIntent(R.id.moment_widget_root, openMomentsPending)
            views.setOnClickPendingIntent(R.id.moment_react_love, openMomentsPending)
            views.setOnClickPendingIntent(R.id.moment_react_haha, openMomentsPending)
            views.setOnClickPendingIntent(R.id.moment_react_fire, openMomentsPending)
            views.setOnClickPendingIntent(R.id.moment_react_aww, openMomentsPending)
            views.setOnClickPendingIntent(R.id.moment_action_camera, openCameraPending)

            val imageFile = File(context.filesDir, MOMENT_IMAGE_FILE)
            val bitmap = decodeSafeBitmap(imageFile, maxDim = 640)

            val displaySender = if (sender.isNotBlank()) sender else "Rayna"
            val headerText = if (time.isNotBlank()) "$displaySender · $time" else displaySender
            views.setTextViewText(R.id.moment_widget_header, headerText)

            if (bitmap != null) {
                views.setImageViewBitmap(R.id.moment_widget_image, bitmap)
                views.setViewVisibility(R.id.moment_widget_image, View.VISIBLE)
                views.setViewVisibility(R.id.moment_widget_empty, View.GONE)
                views.setTextViewText(
                    R.id.moment_widget_caption,
                    if (caption.isNotBlank()) caption else "Sent you a moment ❤️"
                )
            } else {
                views.setViewVisibility(R.id.moment_widget_image, View.GONE)
                views.setViewVisibility(R.id.moment_widget_empty, View.VISIBLE)
                views.setTextViewText(
                    R.id.moment_widget_caption,
                    "Tap to share a moment ❤️"
                )
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }

        private fun decodeSafeBitmap(file: File, maxDim: Int): Bitmap? {
            if (!file.exists() || file.length() <= 0) return null
            return try {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(file.absolutePath, bounds)
                var sampleSize = 1
                while (bounds.outWidth / sampleSize > maxDim || bounds.outHeight / sampleSize > maxDim) {
                    sampleSize *= 2
                }
                val opts = BitmapFactory.Options().apply {
                    inSampleSize = sampleSize
                    inPreferredConfig = Bitmap.Config.RGB_565
                }
                val rawBitmap = BitmapFactory.decodeFile(file.absolutePath, opts) ?: return null
                applyExifOrientation(rawBitmap, file.absolutePath)
            } catch (_: Exception) {
                null
            }
        }

        private fun applyExifOrientation(bitmap: Bitmap, filePath: String): Bitmap {
            return try {
                val exif = ExifInterface(filePath)
                val orientation = exif.getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL
                )
                val degrees = when (orientation) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
                if (degrees == 0f) return bitmap
                val matrix = Matrix().apply { postRotate(degrees) }
                val rotated = Bitmap.createBitmap(
                    bitmap,
                    0,
                    0,
                    bitmap.width,
                    bitmap.height,
                    matrix,
                    true
                )
                if (rotated != bitmap) bitmap.recycle()
                rotated
            } catch (_: Exception) {
                bitmap
            }
        }
    }
}

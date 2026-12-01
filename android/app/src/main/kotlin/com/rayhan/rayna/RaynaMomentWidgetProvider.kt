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
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.RemoteViews
import android.widget.Toast
import org.json.JSONObject
import java.io.File
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.concurrent.thread

/**
 * Frosted dark-glass Rayna Photo Widget modeled after the lock-screen card
 * reference: rounded left photo thumbnail, "Name · Time" header, bold white
 * caption, and bottom row of background quick reaction & camera buttons.
 */
class RaynaMomentWidgetProvider : AppWidgetProvider() {

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_WIDGET_REACT) {
            val emoji = intent.getStringExtra(EXTRA_EMOJI) ?: return
            val label = intent.getStringExtra(EXTRA_LABEL) ?: "Love"
            val actionId = intent.getStringExtra(EXTRA_ACTION_ID) ?: "react_love"
            handleQuickReaction(context, emoji, label, actionId)
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }

    private fun handleQuickReaction(
        context: Context,
        emoji: String,
        label: String,
        actionId: String
    ) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val pairId = prefs.getString(KEY_MOMENT_PAIR_ID, "") ?: ""
        val momentId = prefs.getString(KEY_MOMENT_ID, "") ?: ""
        val uid = prefs.getString(KEY_MOMENT_UID, "") ?: ""
        val displayName = prefs.getString(KEY_MOMENT_USER_NAME, "Partner") ?: "Partner"
        val idToken = prefs.getString(KEY_AUTH_ID_TOKEN, "") ?: ""

        if (pairId.isBlank() || momentId.isBlank() || uid.isBlank()) {
            Handler(Looper.getMainLooper()).post {
                Toast.makeText(
                    context,
                    "Buka Rayna sekali dulu untuk menyambungkan reaksi",
                    Toast.LENGTH_SHORT
                ).show()
            }
            return
        }

        // Immediate tactile feedback without opening the app
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(context, "Reaksi $emoji terkirim!", Toast.LENGTH_SHORT).show()
        }

        val pendingResult = goAsync()
        thread {
            var synced = false
            try {
                if (idToken.isNotBlank()) {
                    synced = patchReactionToFirestore(
                        pairId = pairId,
                        momentId = momentId,
                        uid = uid,
                        displayName = displayName,
                        emoji = emoji,
                        label = label,
                        actionId = actionId,
                        idToken = idToken
                    )
                }
            } catch (_: Exception) {
                synced = false
            }

            if (!synced) {
                // Queue for automatic flush next time Rayna opens (zero-loss fallback)
                val queued = JSONObject().apply {
                    put("pairId", pairId)
                    put("momentId", momentId)
                    put("emoji", emoji)
                    put("label", label)
                    put("actionId", actionId)
                }
                prefs.edit().putString(KEY_PENDING_REACTION, queued.toString()).apply()
            }

            pendingResult.finish()
        }
    }

    private fun patchReactionToFirestore(
        pairId: String,
        momentId: String,
        uid: String,
        displayName: String,
        emoji: String,
        label: String,
        actionId: String,
        idToken: String
    ): Boolean {
        val endpoint =
            "https://firestore.googleapis.com/v1/projects/closer-3e8d7/databases/(default)/documents/" +
                "pairs/$pairId/moments/$momentId/reactions/$uid"

        val isoFormat = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        val nowIso = isoFormat.format(Date())

        val fields = JSONObject().apply {
            put("uid", JSONObject().put("stringValue", uid))
            put("displayName", JSONObject().put("stringValue", displayName))
            put("emoji", JSONObject().put("stringValue", emoji))
            put("label", JSONObject().put("stringValue", label))
            put("actionId", JSONObject().put("stringValue", actionId))
            put("momentId", JSONObject().put("stringValue", momentId))
            put("pairId", JSONObject().put("stringValue", pairId))
            put("createdAt", JSONObject().put("timestampValue", nowIso))
        }
        val payload = JSONObject().put("fields", fields).toString()

        val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
            requestMethod = "PATCH"
            connectTimeout = 7000
            readTimeout = 7000
            doOutput = true
            setRequestProperty("Authorization", "Bearer $idToken")
            setRequestProperty("Content-Type", "application/json; charset=UTF-8")
        }
        return try {
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(payload)
            }
            conn.responseCode in 200..299
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        const val PREFS_NAME = "rayna_home_widgets"
        const val KEY_MOMENT_SENDER = "moment_sender"
        const val KEY_MOMENT_CAPTION = "moment_caption"
        const val KEY_MOMENT_TIME = "moment_time"
        const val KEY_MOMENT_PAIR_ID = "moment_pair_id"
        const val KEY_MOMENT_ID = "moment_id"
        const val KEY_MOMENT_UID = "moment_uid"
        const val KEY_MOMENT_USER_NAME = "moment_user_name"
        const val KEY_AUTH_ID_TOKEN = "auth_id_token"
        const val KEY_PENDING_REACTION = "pending_widget_reaction"
        const val MOMENT_IMAGE_FILE = "rayna_latest_moment.jpg"

        const val ACTION_WIDGET_REACT = "com.rayhan.rayna.ACTION_WIDGET_REACT"
        private const val EXTRA_EMOJI = "extra_emoji"
        private const val EXTRA_LABEL = "extra_label"
        private const val EXTRA_ACTION_ID = "extra_action_id"

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, RaynaMomentWidgetProvider::class.java)
            val ids = manager.getAppWidgetIds(component)
            for (id in ids) {
                updateWidget(context, manager, id)
            }
        }

        private fun buildReactionBroadcast(
            context: Context,
            requestCode: Int,
            emoji: String,
            label: String,
            actionId: String
        ): PendingIntent {
            val intent = Intent(context, RaynaMomentWidgetProvider::class.java).apply {
                action = ACTION_WIDGET_REACT
                putExtra(EXTRA_EMOJI, emoji)
                putExtra(EXTRA_LABEL, label)
                putExtra(EXTRA_ACTION_ID, actionId)
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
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
                action = "com.rayhan.rayna.WIDGET_MOMENTS"
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("widget_route", "/moments")
            }
            val openMomentsPending = PendingIntent.getActivity(
                context,
                1001,
                openMomentsIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            val openCameraIntent = Intent(context, MainActivity::class.java).apply {
                action = "com.rayhan.rayna.WIDGET_SEND"
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("widget_route", "/send")
            }
            val openCameraPending = PendingIntent.getActivity(
                context,
                1003,
                openCameraIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )

            views.setOnClickPendingIntent(R.id.moment_widget_root, openMomentsPending)
            views.setOnClickPendingIntent(R.id.moment_action_camera, openCameraPending)

            // Quick reaction buttons send directly in background WITHOUT opening the app!
            views.setOnClickPendingIntent(
                R.id.moment_react_love,
                buildReactionBroadcast(context, 2001, "❤️", "Love", "react_love")
            )
            views.setOnClickPendingIntent(
                R.id.moment_react_haha,
                buildReactionBroadcast(context, 2002, "😂", "Haha", "react_haha")
            )
            views.setOnClickPendingIntent(
                R.id.moment_react_fire,
                buildReactionBroadcast(context, 2003, "🔥", "Fire", "react_fire")
            )
            views.setOnClickPendingIntent(
                R.id.moment_react_aww,
                buildReactionBroadcast(context, 2004, "🥺", "Aww", "react_aww")
            )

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

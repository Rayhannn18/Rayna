package com.rayhan.rayna

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val WIDGET_CHANNEL = "com.rayhan.rayna/home_widgets"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIDGET_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "updateMomentWidget" -> {
                        try {
                            val sender = call.argument<String>("senderName") ?: "Partner"
                            val caption = call.argument<String>("caption") ?: ""
                            val timeLabel = call.argument<String>("timeLabel") ?: ""
                            val imageBytes = call.argument<ByteArray>("imageBytes")

                            val prefs = getSharedPreferences(
                                RaynaMomentWidgetProvider.PREFS_NAME,
                                Context.MODE_PRIVATE
                            )
                            prefs.edit()
                                .putString(RaynaMomentWidgetProvider.KEY_MOMENT_SENDER, sender)
                                .putString(RaynaMomentWidgetProvider.KEY_MOMENT_CAPTION, caption)
                                .putString(RaynaMomentWidgetProvider.KEY_MOMENT_TIME, timeLabel)
                                .apply()

                            if (imageBytes != null && imageBytes.isNotEmpty()) {
                                val file = File(filesDir, RaynaMomentWidgetProvider.MOMENT_IMAGE_FILE)
                                file.writeBytes(imageBytes)
                            }

                            RaynaMomentWidgetProvider.updateAll(applicationContext)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("WIDGET_ERROR", e.message, null)
                        }
                    }

                    "updateMoodWidget" -> {
                        try {
                            val emoji = call.argument<String>("emoji") ?: "😊"
                            val category = call.argument<String>("category") ?: "Good"
                            val subtitle = call.argument<String>("subtitle") ?: "Happy, Partner"
                            val note = call.argument<String>("note") ?: ""
                            val timeLabel = call.argument<String>("timeLabel") ?: ""

                            val prefs = getSharedPreferences(
                                RaynaMoodWidgetProvider.PREFS_NAME,
                                Context.MODE_PRIVATE
                            )
                            prefs.edit()
                                .putString(RaynaMoodWidgetProvider.KEY_MOOD_EMOJI, emoji)
                                .putString(RaynaMoodWidgetProvider.KEY_MOOD_CATEGORY, category)
                                .putString(RaynaMoodWidgetProvider.KEY_MOOD_SUBTITLE, subtitle)
                                .putString(RaynaMoodWidgetProvider.KEY_MOOD_NOTE, note)
                                .putString(RaynaMoodWidgetProvider.KEY_MOOD_TIME, timeLabel)
                                .apply()

                            RaynaMoodWidgetProvider.updateAll(applicationContext)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("WIDGET_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }
}

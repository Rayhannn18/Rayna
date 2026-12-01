package com.rayhan.rayna

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews

/**
 * Rayna Mood Check-In Android Home Screen / Lock Screen Widget displaying the
 * latest mood emoji, category, "Mood, User", optional note, and check-in time.
 */
class RaynaMoodWidgetProvider : AppWidgetProvider() {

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
        const val KEY_MOOD_EMOJI = "mood_emoji"
        const val KEY_MOOD_CATEGORY = "mood_category"
        const val KEY_MOOD_SUBTITLE = "mood_subtitle"
        const val KEY_MOOD_NOTE = "mood_note"
        const val KEY_MOOD_TIME = "mood_time"

        fun updateAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val component = ComponentName(context, RaynaMoodWidgetProvider::class.java)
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
            val emoji = prefs.getString(KEY_MOOD_EMOJI, "😊") ?: "😊"
            val category = prefs.getString(KEY_MOOD_CATEGORY, "Mood Check-In") ?: "Mood Check-In"
            val subtitle = prefs.getString(KEY_MOOD_SUBTITLE, "Tap to check in your mood")
                ?: "Tap to check in your mood"
            val note = prefs.getString(KEY_MOOD_NOTE, "") ?: ""
            val time = prefs.getString(KEY_MOOD_TIME, "") ?: ""

            val views = RemoteViews(context.packageName, R.layout.widget_rayna_mood)

            val launchIntent = Intent(context, MainActivity::class.java).apply {
                action = "com.rayhan.rayna.WIDGET_MOOD"
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra("widget_route", "/mood")
            }
            val pendingIntent = PendingIntent.getActivity(
                context,
                1002,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.mood_widget_root, pendingIntent)

            views.setTextViewText(R.id.mood_widget_emoji, emoji)
            views.setTextViewText(R.id.mood_widget_category, category)
            views.setTextViewText(R.id.mood_widget_subtitle, subtitle)
            views.setTextViewText(R.id.mood_widget_time, time)

            if (note.isNotBlank()) {
                views.setTextViewText(R.id.mood_widget_note, note)
                views.setViewVisibility(R.id.mood_widget_note, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.mood_widget_note, View.GONE)
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}

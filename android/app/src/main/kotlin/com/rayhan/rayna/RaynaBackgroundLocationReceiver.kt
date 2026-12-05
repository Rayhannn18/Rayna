package com.rayhan.rayna

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

/**
 * Native Android BroadcastReceiver that receives background location updates
 * directly from Android's LocationManager PendingIntent — works even when the
 * Flutter UI is closed, minimized, or screen is locked, with ZERO persistent
 * notification banner.
 */
class RaynaBackgroundLocationReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                // Re-register passive/background updates after reboot or app update
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                if (prefs.getBoolean(KEY_ENABLED, false)) {
                    start(context)
                }
                return
            }

            ACTION_BG_LOCATION -> {
                val location: Location? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(LocationManager.KEY_LOCATION_CHANGED, Location::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(LocationManager.KEY_LOCATION_CHANGED)
                }
                if (location != null) {
                    handleBackgroundLocation(context, location)
                }
            }
        }
    }

    private fun handleBackgroundLocation(context: Context, location: Location) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return

        val syncToken = prefs.getString(KEY_SYNC_TOKEN, "") ?: ""
        val endpoint = prefs.getString(KEY_ENDPOINT, DEFAULT_ENDPOINT) ?: DEFAULT_ENDPOINT
        if (syncToken.isBlank() || endpoint.isBlank()) return

        // Throttle network writes to at most once every 20 seconds
        val now = System.currentTimeMillis()
        val lastSent = prefs.getLong(KEY_LAST_SENT_MS, 0L)
        if (now - lastSent < 20_000L) return

        // Reject extremely noisy fixes (> 150m)
        if (location.hasAccuracy() && location.accuracy > 150f) return

        prefs.edit().putLong(KEY_LAST_SENT_MS, now).apply()

        val pendingResult = goAsync()
        thread {
            try {
                val payload = JSONObject().apply {
                    put("action", "update")
                    put("latitude", location.latitude)
                    put("longitude", location.longitude)
                    put("accuracy", if (location.hasAccuracy()) location.accuracy.toDouble() else 25.0)
                    put("speed", if (location.hasSpeed() && location.speed >= 0f) location.speed.toDouble() else 0.0)
                    put("heading", if (location.hasBearing()) location.bearing.toDouble() else 0.0)
                }.toString()

                val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 8000
                    readTimeout = 8000
                    doOutput = true
                    setRequestProperty("Authorization", "Bearer $syncToken")
                    setRequestProperty("Content-Type", "application/json; charset=UTF-8")
                }
                try {
                    OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                        writer.write(payload)
                    }
                    conn.responseCode
                } finally {
                    conn.disconnect()
                }
            } catch (_: Exception) {
                // Silent retry on next OS location wake
            } finally {
                pendingResult.finish()
            }
        }
    }

    companion object {
        const val PREFS_NAME = "rayna_bg_location"
        const val KEY_ENABLED = "enabled"
        const val KEY_SYNC_TOKEN = "sync_token"
        const val KEY_ENDPOINT = "endpoint"
        const val KEY_LAST_SENT_MS = "last_sent_ms"
        const val DEFAULT_ENDPOINT = "https://rayna-push-server.vercel.app/api/location"
        const val ACTION_BG_LOCATION = "com.rayhan.rayna.ACTION_BG_LOCATION"

        private fun buildPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, RaynaBackgroundLocationReceiver::class.java).apply {
                action = ACTION_BG_LOCATION
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            return PendingIntent.getBroadcast(context, 4001, intent, flags)
        }

        private fun hasLocationPermission(context: Context): Boolean {
            val fine = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED
            val coarse = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_COARSE_LOCATION
            ) == PackageManager.PERMISSION_GRANTED
            return fine || coarse
        }

        fun saveConfigAndStart(context: Context, syncToken: String, endpoint: String) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ENABLED, true)
                .putString(KEY_SYNC_TOKEN, syncToken)
                .putString(KEY_ENDPOINT, endpoint.ifBlank { DEFAULT_ENDPOINT })
                .apply()
            start(context)
        }

        @SuppressLint("MissingPermission")
        fun start(context: Context) {
            if (!hasLocationPermission(context)) return
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
            val pi = buildPendingIntent(context)

            // Cancel previous registration before re-registering cleanly
            try {
                lm.removeUpdates(pi)
            } catch (_: Exception) {}

            // Register on FUSED_PROVIDER (Android 12+) or GPS + NETWORK + PASSIVE
            val registeredFused = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                try {
                    if (lm.allProviders.contains(LocationManager.FUSED_PROVIDER)) {
                        lm.requestLocationUpdates(
                            LocationManager.FUSED_PROVIDER,
                            45_000L,
                            10f,
                            pi
                        )
                        true
                    } else {
                        false
                    }
                } catch (_: Exception) {
                    false
                }
            } else {
                false
            }

            if (!registeredFused) {
                try {
                    if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                        lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 45_000L, 10f, pi)
                    }
                } catch (_: Exception) {}
                try {
                    if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                        lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 45_000L, 15f, pi)
                    }
                } catch (_: Exception) {}
            }

            // Also attach passive listener (zero extra battery; piggybacks on other apps' GPS fixes)
            try {
                lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 30_000L, 10f, pi)
            } catch (_: Exception) {}
        }

        fun stop(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ENABLED, false)
                .remove(KEY_SYNC_TOKEN)
                .apply()
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
            try {
                lm.removeUpdates(buildPendingIntent(context))
            } catch (_: Exception) {}
        }
    }
}

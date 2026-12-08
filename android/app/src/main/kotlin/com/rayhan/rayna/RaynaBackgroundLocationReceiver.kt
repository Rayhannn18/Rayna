package com.rayhan.rayna

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.os.Build
import android.os.SystemClock
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/**
 * Native Android BroadcastReceiver for Rayna background location:
 * - When "Allow all the time" (ACCESS_BACKGROUND_LOCATION) is granted:
 *   runs 100% SILENTLY with ZERO persistent notification using
 *   LocationManager PendingIntent + a 3-minute AlarmManager heartbeat so
 *   partner never sees a false "Offline" even when the app is closed.
 * - When only "While using the app" is granted:
 *   falls back to [RaynaBackgroundLocationService] so tracking survives minimize.
 */
class RaynaBackgroundLocationReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            ACTION_RESTART_SERVICE -> {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                if (prefs.getBoolean(KEY_ENABLED, false)) {
                    start(context)
                }
                return
            }

            ACTION_BG_HEARTBEAT -> {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                if (!prefs.getBoolean(KEY_ENABLED, false)) return
                if (!hasBackgroundLocationPermission(context)) return

                // Keep the 3-minute silent heartbeat chain alive
                scheduleHeartbeat(context)
                handleSilentHeartbeat(context)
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
                    handleBackgroundLocation(context, location, force = false)
                }
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun handleSilentHeartbeat(context: Context) {
        if (!hasLocationPermission(context)) return
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return

        val pendingResult = goAsync()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val provider = when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    lm.allProviders.contains(LocationManager.FUSED_PROVIDER) -> LocationManager.FUSED_PROVIDER
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
                else -> null
            }

            if (provider != null) {
                try {
                    val executor = Executors.newSingleThreadExecutor()
                    lm.getCurrentLocation(provider, null, executor) { freshLocation ->
                        try {
                            val loc = freshLocation ?: getBestLastKnownLocation(context, lm)
                            if (loc != null) {
                                sendLocationBlocking(context, loc, force = true)
                            }
                        } finally {
                            executor.shutdown()
                            pendingResult.finish()
                        }
                    }
                    return
                } catch (_: Exception) {
                    // Fall through to lastKnownLocation below
                }
            }
        }

        thread {
            try {
                val loc = getBestLastKnownLocation(context, lm)
                if (loc != null) {
                    sendLocationBlocking(context, loc, force = true)
                }
            } finally {
                pendingResult.finish()
            }
        }
    }

    private fun handleBackgroundLocation(context: Context, location: Location, force: Boolean) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return

        // Reject extremely noisy fixes (> 150m)
        if (location.hasAccuracy() && location.accuracy > 150f) return

        val now = System.currentTimeMillis()
        val lastSent = prefs.getLong(KEY_LAST_SENT_MS, 0L)
        val speedKmh = if (location.hasSpeed() && location.speed >= 0f) location.speed * 3.6f else 0f
        val minIntervalMs = if (speedKmh >= 10f) 5_000L else 18_000L
        if (!force && now - lastSent < minIntervalMs) return

        val pendingResult = goAsync()
        thread {
            try {
                sendLocationBlocking(context, location, force = force)
            } finally {
                pendingResult.finish()
            }
        }
    }

    private fun sendLocationBlocking(context: Context, location: Location, force: Boolean) {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return

        val syncToken = prefs.getString(KEY_SYNC_TOKEN, "") ?: ""
        val endpoint = prefs.getString(KEY_ENDPOINT, DEFAULT_ENDPOINT) ?: DEFAULT_ENDPOINT
        if (syncToken.isBlank() || endpoint.isBlank()) return

        val now = System.currentTimeMillis()
        if (!force) {
            val lastSent = prefs.getLong(KEY_LAST_SENT_MS, 0L)
            if (now - lastSent < 4_500L) return
        }
        prefs.edit().putLong(KEY_LAST_SENT_MS, now).apply()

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
                connectTimeout = 8_000
                readTimeout = 8_000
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
            // Silent retry on next location wake or heartbeat
        }
    }

    @SuppressLint("MissingPermission")
    private fun getBestLastKnownLocation(context: Context, lm: LocationManager): Location? {
        if (!hasLocationPermission(context)) return null
        val providers = buildList {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                lm.allProviders.contains(LocationManager.FUSED_PROVIDER)
            ) {
                add(LocationManager.FUSED_PROVIDER)
            }
            add(LocationManager.GPS_PROVIDER)
            add(LocationManager.NETWORK_PROVIDER)
            add(LocationManager.PASSIVE_PROVIDER)
        }
        var best: Location? = null
        for (provider in providers) {
            try {
                val loc = lm.getLastKnownLocation(provider) ?: continue
                if (loc.hasAccuracy() && loc.accuracy > 150f) continue
                if (best == null || loc.time > best.time) {
                    best = loc
                }
            } catch (_: Exception) {}
        }
        return best
    }

    companion object {
        const val PREFS_NAME = "rayna_bg_location"
        const val KEY_ENABLED = "enabled"
        const val KEY_SYNC_TOKEN = "sync_token"
        const val KEY_ENDPOINT = "endpoint"
        const val KEY_LAST_SENT_MS = "last_sent_ms"
        const val DEFAULT_ENDPOINT = "https://rayna-push-server.vercel.app/api/location"
        const val ACTION_BG_LOCATION = "com.rayhan.rayna.ACTION_BG_LOCATION"
        const val ACTION_BG_HEARTBEAT = "com.rayhan.rayna.ACTION_BG_HEARTBEAT"
        const val ACTION_RESTART_SERVICE = "com.rayhan.rayna.ACTION_RESTART_SERVICE"

        // 3 minutes (< 5 min Offline threshold) keeps partner status Live even while stationary
        private const val HEARTBEAT_INTERVAL_MS = 3 * 60 * 1000L

        private fun buildLocationPendingIntent(context: Context): PendingIntent {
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

        private fun buildHeartbeatPendingIntent(context: Context): PendingIntent {
            val intent = Intent(context, RaynaBackgroundLocationReceiver::class.java).apply {
                action = ACTION_BG_HEARTBEAT
            }
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            return PendingIntent.getBroadcast(context, 4004, intent, flags)
        }

        private fun scheduleHeartbeat(context: Context) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            val pi = buildHeartbeatPendingIntent(context)
            val triggerAt = SystemClock.elapsedRealtime() + HEARTBEAT_INTERVAL_MS
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.ELAPSED_REALTIME_WAKEUP,
                        triggerAt,
                        pi
                    )
                } else {
                    alarmManager.set(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
                }
            } catch (_: Exception) {}
        }

        private fun cancelHeartbeat(context: Context) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
            try {
                alarmManager.cancel(buildHeartbeatPendingIntent(context))
            } catch (_: Exception) {}
        }

        fun hasLocationPermission(context: Context): Boolean {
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

        fun hasBackgroundLocationPermission(context: Context): Boolean {
            if (!hasLocationPermission(context)) return false
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.ACCESS_BACKGROUND_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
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
            val pi = buildLocationPendingIntent(context)

            try {
                lm.removeUpdates(pi)
            } catch (_: Exception) {}

            if (hasBackgroundLocationPermission(context)) {
                // "Allow all the time" granted -> ZERO persistent notification!
                // Stop any running foreground service immediately, and run silently via
                // LocationManager PendingIntent + 3-minute AlarmManager heartbeat.
                RaynaBackgroundLocationService.stop(context)

                val registeredFused = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    try {
                        if (lm.allProviders.contains(LocationManager.FUSED_PROVIDER)) {
                            lm.requestLocationUpdates(
                                LocationManager.FUSED_PROVIDER,
                                15_000L,
                                8f,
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
                            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 15_000L, 8f, pi)
                        }
                    } catch (_: Exception) {}
                    try {
                        if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                            lm.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 25_000L, 12f, pi)
                        }
                    } catch (_: Exception) {}
                }

                try {
                    lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 10_000L, 5f, pi)
                } catch (_: Exception) {}

                scheduleHeartbeat(context)
            } else {
                // Only "While using the app" granted -> use Foreground Location Service
                cancelHeartbeat(context)
                RaynaBackgroundLocationService.start(context)
                try {
                    lm.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, 30_000L, 10f, pi)
                } catch (_: Exception) {}
            }
        }

        fun stop(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ENABLED, false)
                .remove(KEY_SYNC_TOKEN)
                .apply()
            cancelHeartbeat(context)
            RaynaBackgroundLocationService.stop(context)
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
            try {
                lm.removeUpdates(buildLocationPendingIntent(context))
            } catch (_: Exception) {}
        }
    }
}

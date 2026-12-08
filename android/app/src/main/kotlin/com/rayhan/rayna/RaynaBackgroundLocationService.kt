package com.rayhan.rayna

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Native Android Foreground Location Service (`foregroundServiceType="location"`)
 * that keeps Rayna's live location truly real-time even when the user closes
 * or swipes the app away from Recent Apps or locks the screen.
 *
 * - Exempt from Android's 15-minute Background Location Limit.
 * - Sends live GPS updates every ~4s while driving (>= 10 km/h).
 * - Sends a 60s stationary heartbeat so partner never sees a false "Offline".
 * - Uses a quiet, minimized notification channel (IMPORTANCE_MIN, no sound/vibration).
 * - Survives swipe-away via START_STICKY + onTaskRemoved self-restart.
 */
class RaynaBackgroundLocationService : Service() {

    private var locationManager: LocationManager? = null
    private var locationListener: LocationListener? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val networkExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    @Volatile
    private var lastKnownLocation: Location? = null

    @Volatile
    private var lastSentLocation: Location? = null

    @Volatile
    private var lastSentMs: Long = 0L

    private val heartbeatRunnable = object : Runnable {
        override fun run() {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_ENABLED, false)) {
                stopSelf()
                return
            }
            val now = System.currentTimeMillis()
            if (now - lastSentMs >= HEARTBEAT_INTERVAL_MS - 5_000L) {
                val loc = lastKnownLocation ?: getBestLastKnownLocation()
                if (loc != null) {
                    sendLocationAsync(loc, force = true)
                }
            }
            mainHandler.postDelayed(this, HEARTBEAT_INTERVAL_MS)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        locationManager = getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        createSilentNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopTrackingAndSelf()
            return START_NOT_STICKY
        }

        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val enabled = prefs.getBoolean(KEY_ENABLED, false)
        val syncToken = prefs.getString(KEY_SYNC_TOKEN, "") ?: ""

        if (!enabled || syncToken.isBlank() || !hasLocationPermission(this)) {
            stopTrackingAndSelf()
            return START_NOT_STICKY
        }

        // If "Allow all the time" is granted, switch to silent receiver mode with zero notification
        if (RaynaBackgroundLocationReceiver.hasBackgroundLocationPermission(this)) {
            RaynaBackgroundLocationReceiver.start(applicationContext)
            stopTrackingAndSelf()
            return START_NOT_STICKY
        }

        try {
            val notification = buildSilentNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Exception) {
            // Android 14+ may reject FGS if permission was revoked in background
            stopSelf()
            return START_NOT_STICKY
        }

        startLocationListening()
        mainHandler.removeCallbacks(heartbeatRunnable)
        mainHandler.postDelayed(heartbeatRunnable, HEARTBEAT_INTERVAL_MS)

        // Immediately push best known location once on start so status is Live right away
        val initialLoc = getBestLastKnownLocation()
        if (initialLoc != null) {
            lastKnownLocation = initialLoc
            sendLocationAsync(initialLoc, force = false)
        }

        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return

        // Schedule a quick self-restart in case OEM kills the service on swipe-away
        try {
            val restartIntent = Intent(applicationContext, RaynaBackgroundLocationReceiver::class.java).apply {
                action = RaynaBackgroundLocationReceiver.ACTION_RESTART_SERVICE
            }
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_ONE_SHOT
            }
            val pi = PendingIntent.getBroadcast(applicationContext, 4002, restartIntent, pendingFlags)
            val alarmManager = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            alarmManager?.set(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + 2_000L,
                pi
            )
        } catch (_: Exception) {}
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(heartbeatRunnable)
        stopLocationListening()
        networkExecutor.shutdownNow()
        super.onDestroy()
    }

    private fun stopTrackingAndSelf() {
        mainHandler.removeCallbacks(heartbeatRunnable)
        stopLocationListening()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {}
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(NOTIFICATION_ID)
        } catch (_: Exception) {}
        stopSelf()
    }

    @SuppressLint("MissingPermission")
    private fun startLocationListening() {
        if (!hasLocationPermission(this)) return
        val lm = locationManager ?: return

        stopLocationListening()

        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                // Reject extremely noisy fixes (> 150m)
                if (location.hasAccuracy() && location.accuracy > 150f) return
                lastKnownLocation = location
                sendLocationAsync(location, force = false)
            }

            @Deprecated("Deprecated in Android API 29")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }
        locationListener = listener

        val registeredFused = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                if (lm.allProviders.contains(LocationManager.FUSED_PROVIDER)) {
                    lm.requestLocationUpdates(
                        LocationManager.FUSED_PROVIDER,
                        3_000L,
                        3f,
                        listener,
                        Looper.getMainLooper()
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
                    lm.requestLocationUpdates(
                        LocationManager.GPS_PROVIDER,
                        3_000L,
                        3f,
                        listener,
                        Looper.getMainLooper()
                    )
                }
            } catch (_: Exception) {}
            try {
                if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                    lm.requestLocationUpdates(
                        LocationManager.NETWORK_PROVIDER,
                        10_000L,
                        10f,
                        listener,
                        Looper.getMainLooper()
                    )
                }
            } catch (_: Exception) {}
        }
    }

    private fun stopLocationListening() {
        val listener = locationListener ?: return
        try {
            locationManager?.removeUpdates(listener)
        } catch (_: Exception) {}
        locationListener = null
    }

    @SuppressLint("MissingPermission")
    private fun getBestLastKnownLocation(): Location? {
        if (!hasLocationPermission(this)) return null
        val lm = locationManager ?: return null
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

    private fun sendLocationAsync(location: Location, force: Boolean) {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ENABLED, false)) return

        val syncToken = prefs.getString(KEY_SYNC_TOKEN, "") ?: ""
        val endpoint = prefs.getString(KEY_ENDPOINT, DEFAULT_ENDPOINT) ?: DEFAULT_ENDPOINT
        if (syncToken.isBlank() || endpoint.isBlank()) return

        val now = System.currentTimeMillis()
        val speedMs = if (location.hasSpeed() && location.speed >= 0f) location.speed else 0f
        val speedKmh = speedMs * 3.6f
        val isDriving = speedKmh >= 10f

        if (!force) {
            val elapsed = now - lastSentMs
            val minIntervalMs = if (isDriving) 4_000L else 15_000L
            if (elapsed < minIntervalMs) return

            val prev = lastSentLocation
            if (!isDriving && prev != null && elapsed < 45_000L) {
                val movedMeters = prev.distanceTo(location)
                if (movedMeters < 8f) return
            }
        }

        lastSentMs = now
        lastSentLocation = location

        networkExecutor.execute {
            try {
                val payload = JSONObject().apply {
                    put("action", "update")
                    put("latitude", location.latitude)
                    put("longitude", location.longitude)
                    put("accuracy", if (location.hasAccuracy()) location.accuracy.toDouble() else 25.0)
                    put("speed", speedMs.toDouble())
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
                // Silent retry on next GPS fix or heartbeat
            }
        }
    }

    private fun createSilentNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Live Location",
                NotificationManager.IMPORTANCE_MIN
            ).apply {
                description = "Menjaga berbagi lokasi Rayna tetap real-time di background"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                enableLights(false)
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.createNotificationChannel(channel)
        }
    }

    private fun buildSilentNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java)
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(this, 4003, launchIntent, pendingFlags)

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Rayna Live Location aktif")
            .setContentText("Lokasi tetap real-time meski aplikasi ditutup")
            .setSmallIcon(R.drawable.ic_launcher_heart)
            .setOngoing(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .setContentIntent(contentIntent)
            .build()
    }

    companion object {
        const val PREFS_NAME = RaynaBackgroundLocationReceiver.PREFS_NAME
        const val KEY_ENABLED = RaynaBackgroundLocationReceiver.KEY_ENABLED
        const val KEY_SYNC_TOKEN = RaynaBackgroundLocationReceiver.KEY_SYNC_TOKEN
        const val KEY_ENDPOINT = RaynaBackgroundLocationReceiver.KEY_ENDPOINT
        const val DEFAULT_ENDPOINT = RaynaBackgroundLocationReceiver.DEFAULT_ENDPOINT

        private const val CHANNEL_ID = "rayna_live_location_service"
        private const val NOTIFICATION_ID = 4010
        private const val HEARTBEAT_INTERVAL_MS = 60_000L
        private const val ACTION_STOP = "com.rayhan.rayna.ACTION_STOP_BG_LOCATION"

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

        fun start(context: Context) {
            if (!hasLocationPermission(context)) return
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_ENABLED, false)) return
            val token = prefs.getString(KEY_SYNC_TOKEN, "") ?: ""
            if (token.isBlank()) return

            val intent = Intent(context, RaynaBackgroundLocationService::class.java)
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (_: Exception) {
                // On Android 12+/15 background FGS restrictions may reject start from boot
            }
        }

        fun stop(context: Context) {
            try {
                val intent = Intent(context, RaynaBackgroundLocationService::class.java).apply {
                    action = ACTION_STOP
                }
                context.stopService(intent)
            } catch (_: Exception) {}
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.cancel(NOTIFICATION_ID)
            } catch (_: Exception) {}
        }
    }
}

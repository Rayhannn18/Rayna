package com.rayhan.rayna

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val WIDGET_CHANNEL = "com.rayhan.rayna/home_widgets"
        private const val UPDATER_CHANNEL = "com.rayhan.rayna/app_updater"
        private const val BG_LOCATION_CHANNEL = "com.rayhan.rayna/bg_location"
        private const val EXTRA_WIDGET_ROUTE = "widget_route"
    }

    private var widgetChannel: MethodChannel? = null
    private var pendingWidgetRoute: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        captureWidgetRoute(intent)
        cleanupOldUpdateApks()
        syncSilentBackgroundLocationIfAlwaysAllowed()
    }

    override fun onResume() {
        super.onResume()
        syncSilentBackgroundLocationIfAlwaysAllowed()
    }

    /// Immediately dismisses the foreground location notification and switches
    /// to silent background updates as soon as "Allow all the time" is granted.
    private fun syncSilentBackgroundLocationIfAlwaysAllowed() {
        try {
            if (RaynaBackgroundLocationReceiver.hasBackgroundLocationPermission(applicationContext)) {
                RaynaBackgroundLocationService.stop(applicationContext)
                val prefs = getSharedPreferences(
                    RaynaBackgroundLocationReceiver.PREFS_NAME,
                    Context.MODE_PRIVATE
                )
                if (prefs.getBoolean(RaynaBackgroundLocationReceiver.KEY_ENABLED, false)) {
                    RaynaBackgroundLocationReceiver.start(applicationContext)
                }
            }
        } catch (_: Exception) {}
    }

    /// Removes leftover downloaded update APKs (~22 MB each) from cacheDir
    /// on startup so in-app updates never accumulate on device storage.
    private fun cleanupOldUpdateApks() {
        try {
            val updatesDir = File(cacheDir, "updates")
            if (updatesDir.exists() && updatesDir.isDirectory) {
                updatesDir.listFiles()?.forEach { file ->
                    if (file.isFile && file.name.endsWith(".apk", ignoreCase = true)) {
                        file.delete()
                    }
                }
            }
        } catch (_: Exception) {}
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWidgetRoute(intent)
    }

    private fun captureWidgetRoute(intent: Intent?) {
        val route = intent?.getStringExtra(EXTRA_WIDGET_ROUTE)?.trim()
        if (!route.isNullOrEmpty()) {
            intent.removeExtra(EXTRA_WIDGET_ROUTE)
            if (widgetChannel != null) {
                widgetChannel?.invokeMethod("onWidgetRoute", route)
            } else {
                pendingWidgetRoute = route
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        widgetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIDGET_CHANNEL)
        widgetChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialWidgetRoute" -> {
                        val route = pendingWidgetRoute
                        pendingWidgetRoute = null
                        result.success(route)
                    }

                    "consumePendingWidgetReaction" -> {
                        val prefs = getSharedPreferences(
                            RaynaMomentWidgetProvider.PREFS_NAME,
                            Context.MODE_PRIVATE
                        )
                        val pending = prefs.getString(
                            RaynaMomentWidgetProvider.KEY_PENDING_REACTION,
                            null
                        )
                        if (pending != null) {
                            prefs.edit()
                                .remove(RaynaMomentWidgetProvider.KEY_PENDING_REACTION)
                                .apply()
                        }
                        result.success(pending)
                    }

                    "compressJpeg" -> {
                        try {
                            val rawBytes = call.argument<ByteArray>("bytes")
                            val maxBytes = call.argument<Int>("maxBytes") ?: (700 * 1024)
                            if (rawBytes == null || rawBytes.isEmpty()) {
                                result.success(rawBytes)
                                return@setMethodCallHandler
                            }
                            if (rawBytes.size <= maxBytes) {
                                result.success(rawBytes)
                                return@setMethodCallHandler
                            }
                            val bitmap = android.graphics.BitmapFactory.decodeByteArray(
                                rawBytes,
                                0,
                                rawBytes.size
                            )
                            if (bitmap == null) {
                                result.success(rawBytes)
                                return@setMethodCallHandler
                            }
                            var working = bitmap
                            var best = rawBytes
                            val out = java.io.ByteArrayOutputStream()
                            val qualities = intArrayOf(88, 82, 76, 70, 62)
                            for (q in qualities) {
                                out.reset()
                                working.compress(android.graphics.Bitmap.CompressFormat.JPEG, q, out)
                                val candidate = out.toByteArray()
                                best = candidate
                                if (candidate.size <= maxBytes) break
                            }
                            if (best.size > maxBytes && (working.width > 1440 || working.height > 1440)) {
                                val scale = 1440f / maxOf(working.width, working.height).toFloat()
                                val scaled = android.graphics.Bitmap.createScaledBitmap(
                                    working,
                                    (working.width * scale).toInt().coerceAtLeast(1),
                                    (working.height * scale).toInt().coerceAtLeast(1),
                                    true
                                )
                                if (scaled != working) {
                                    working.recycle()
                                    working = scaled
                                }
                                for (q in intArrayOf(84, 78, 70)) {
                                    out.reset()
                                    working.compress(android.graphics.Bitmap.CompressFormat.JPEG, q, out)
                                    val candidate = out.toByteArray()
                                    best = candidate
                                    if (candidate.size <= maxBytes) break
                                }
                            }
                            working.recycle()
                            result.success(best)
                        } catch (e: Exception) {
                            result.error("COMPRESS_ERROR", e.message, null)
                        }
                    }

                    "updateMomentWidget" -> {
                        try {
                            val sender = call.argument<String>("senderName") ?: "Partner"
                            val caption = call.argument<String>("caption") ?: ""
                            val timeLabel = call.argument<String>("timeLabel") ?: ""
                            val imageBytes = call.argument<ByteArray>("imageBytes")
                            val pairId = call.argument<String>("pairId") ?: ""
                            val momentId = call.argument<String>("momentId") ?: ""
                            val uid = call.argument<String>("uid") ?: ""
                            val userName = call.argument<String>("userName") ?: "Partner"
                            val idToken = call.argument<String>("idToken") ?: ""

                            val prefs = getSharedPreferences(
                                RaynaMomentWidgetProvider.PREFS_NAME,
                                Context.MODE_PRIVATE
                            )
                            val editor = prefs.edit()
                                .putString(RaynaMomentWidgetProvider.KEY_MOMENT_SENDER, sender)
                                .putString(RaynaMomentWidgetProvider.KEY_MOMENT_CAPTION, caption)
                                .putString(RaynaMomentWidgetProvider.KEY_MOMENT_TIME, timeLabel)
                            if (pairId.isNotBlank()) {
                                editor.putString(RaynaMomentWidgetProvider.KEY_MOMENT_PAIR_ID, pairId)
                            }
                            if (momentId.isNotBlank()) {
                                editor.putString(RaynaMomentWidgetProvider.KEY_MOMENT_ID, momentId)
                            }
                            if (uid.isNotBlank()) {
                                editor.putString(RaynaMomentWidgetProvider.KEY_MOMENT_UID, uid)
                            }
                            if (userName.isNotBlank()) {
                                editor.putString(RaynaMomentWidgetProvider.KEY_MOMENT_USER_NAME, userName)
                            }
                            if (idToken.isNotBlank()) {
                                editor.putString(RaynaMomentWidgetProvider.KEY_AUTH_ID_TOKEN, idToken)
                            }
                            editor.apply()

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

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        try {
                            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    android.content.pm.PackageManager.PackageInfoFlags.of(0)
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            result.success(pkgInfo.versionName ?: "1.0.0")
                        } catch (e: Exception) {
                            result.success("1.0.0")
                        }
                    }

                    "getUpdateCacheDir" -> {
                        try {
                            val dir = File(cacheDir, "updates")
                            if (!dir.exists()) dir.mkdirs()
                            result.success(dir.absolutePath)
                        } catch (e: Exception) {
                            result.error("CACHE_DIR_ERROR", e.message, null)
                        }
                    }

                    "installApk" -> {
                        try {
                            val filePath = call.argument<String>("filePath")
                            if (filePath.isNullOrBlank()) {
                                result.error("INVALID_PATH", "APK file path is empty", null)
                                return@setMethodCallHandler
                            }
                            val apkFile = File(filePath)
                            if (!apkFile.exists()) {
                                result.error("FILE_NOT_FOUND", "APK file not found", null)
                                return@setMethodCallHandler
                            }
                            val apkUri: Uri = FileProvider.getUriForFile(
                                applicationContext,
                                "${applicationContext.packageName}.fileprovider",
                                apkFile
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(apkUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(installIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }

                    "openUrl" -> {
                        try {
                            val url = call.argument<String>("url")
                            if (url.isNullOrBlank()) {
                                result.error("INVALID_URL", "URL is empty", null)
                                return@setMethodCallHandler
                            }
                            val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(browserIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("OPEN_URL_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BG_LOCATION_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startBackgroundLocation" -> {
                        try {
                            val syncToken = call.argument<String>("syncToken") ?: ""
                            val endpoint = call.argument<String>("endpoint")
                                ?: RaynaBackgroundLocationReceiver.DEFAULT_ENDPOINT
                            if (syncToken.isNotBlank()) {
                                RaynaBackgroundLocationReceiver.saveConfigAndStart(
                                    applicationContext,
                                    syncToken,
                                    endpoint
                                )
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("BG_LOC_ERROR", e.message, null)
                        }
                    }

                    "stopBackgroundLocation" -> {
                        try {
                            RaynaBackgroundLocationReceiver.stop(applicationContext)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("BG_LOC_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }
}

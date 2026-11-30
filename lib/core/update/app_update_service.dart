import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Metadata about an available Rayna app update from GitHub Releases.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.downloadUrl,
    required this.releaseNotes,
  });

  final String currentVersion;
  final String latestVersion;
  final String downloadUrl;
  final String releaseNotes;
}

/// Checks GitHub Releases (`Rayhannn18/Rayna`) for newer APK versions,
/// downloads the APK with live progress, and triggers the native Android
/// package installer cleanly.
class AppUpdateService {
  AppUpdateService._();

  static const MethodChannel _channel = MethodChannel(
    'com.rayhan.rayna/app_updater',
  );

  static const String _latestReleaseApi =
      'https://api.github.com/repos/Rayhannn18/Rayna/releases/latest';
  static const String _fallbackDownloadUrl =
      'https://github.com/Rayhannn18/Rayna/releases/latest/download/Rayna.apk';

  /// Compares two semantic version strings (e.g. `1.0.0` vs `v1.0.1`).
  /// Returns `true` strictly when [latest] is newer than [current].
  static bool isNewerVersion(String current, String latest) {
    final curParts = _parseVersionParts(current);
    final latParts = _parseVersionParts(latest);
    if (curParts.isEmpty || latParts.isEmpty) return false;

    final maxLen = curParts.length > latParts.length
        ? curParts.length
        : latParts.length;
    for (int i = 0; i < maxLen; i++) {
      final c = i < curParts.length ? curParts[i] : 0;
      final l = i < latParts.length ? latParts[i] : 0;
      if (l > c) return true;
      if (l < c) return false;
    }
    return false;
  }

  static List<int> _parseVersionParts(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+')[0];
    final core = cleaned.split('-')[0];
    if (core.isEmpty) return const [];
    final parts = core.split('.');
    final parsed = <int>[];
    for (final p in parts) {
      final value = int.tryParse(p.trim());
      if (value == null) return const [];
      parsed.add(value);
    }
    return parsed;
  }

  /// Parses GitHub's `/releases/latest` JSON payload into [AppUpdateInfo]
  /// if the release is newer than [currentVersion].
  static AppUpdateInfo? parseLatestRelease({
    required Map<String, dynamic> json,
    required String currentVersion,
  }) {
    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    if (tagName.isEmpty) return null;
    if (!isNewerVersion(currentVersion, tagName)) return null;

    String downloadUrl = _fallbackDownloadUrl;
    final assets = json['assets'];
    if (assets is List) {
      for (final asset in assets) {
        if (asset is Map) {
          final name = (asset['name'] as String?)?.toLowerCase() ?? '';
          final url = (asset['browser_download_url'] as String?)?.trim() ?? '';
          if (name.endsWith('.apk') && url.isNotEmpty) {
            downloadUrl = url;
            break;
          }
        }
      }
    }

    final rawNotes = (json['body'] as String?)?.trim() ?? '';
    final cleanLatest = tagName.replaceFirst(RegExp(r'^[vV]'), '');
    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: cleanLatest,
      downloadUrl: downloadUrl,
      releaseNotes: rawNotes.isNotEmpty
          ? rawNotes
          : 'Peningkatan performa, perbaikan bug, dan fitur baru untuk Rayna.',
    );
  }

  /// Returns the currently installed Android version name (e.g. `1.0.0`).
  static Future<String> getCurrentVersion() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return '1.0.0';
    }
    try {
      final ver = await _channel.invokeMethod<String>('getAppVersion');
      return (ver != null && ver.isNotEmpty) ? ver : '1.0.0';
    } catch (_) {
      return '1.0.0';
    }
  }

  /// Checks GitHub Releases for an update. Returns `null` when already up to
  /// date, offline, or non-Android.
  static Future<AppUpdateInfo?> checkForUpdate() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;

    final currentVersion = await getCurrentVersion();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client
          .getUrl(Uri.parse(_latestReleaseApi))
          .timeout(const Duration(seconds: 8));
      request.headers.set('Accept', 'application/vnd.github+json');
      request.headers.set('User-Agent', 'Rayna-Android-App');
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != HttpStatus.ok) return null;

      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;

      return parseLatestRelease(json: decoded, currentVersion: currentVersion);
    } catch (e) {
      debugPrint('AppUpdateService.checkForUpdate skipped: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads the APK directly into the app's FileProvider cache directory
  /// and launches the Android package installer. Falls back to opening the
  /// download URL in the browser if direct download/install fails.
  static Future<void> downloadAndInstall({
    required String downloadUrl,
    required void Function(double progress) onProgress,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final cacheDir = await _channel.invokeMethod<String>('getUpdateCacheDir');
      if (cacheDir == null || cacheDir.isEmpty) {
        await openInBrowser(downloadUrl);
        return;
      }

      final request = await client
          .getUrl(Uri.parse(downloadUrl))
          .timeout(const Duration(seconds: 20));
      request.headers.set('User-Agent', 'Rayna-Android-App');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );

      if (response.statusCode != HttpStatus.ok) {
        await openInBrowser(downloadUrl);
        return;
      }

      final totalBytes = response.contentLength;
      int receivedBytes = 0;

      final apkFile = File(
        '$cacheDir${Platform.pathSeparator}Rayna-update.apk',
      );
      final sink = apkFile.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes > 0) {
            onProgress((receivedBytes / totalBytes).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      onProgress(1.0);
      await _channel.invokeMethod<void>('installApk', {
        'filePath': apkFile.path,
      });
    } catch (e) {
      debugPrint('In-app APK download failed, falling back to browser: $e');
      await openInBrowser(downloadUrl);
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> openInBrowser(String url) async {
    try {
      await _channel.invokeMethod<void>('openUrl', {'url': url});
    } catch (_) {}
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Native Android Home Screen / Lock Screen Widget bridge for:
/// 1. Rayna Photo Widget (Locket-style latest shared Moment)
/// 2. Rayna Mood Check-In Widget (latest Mood emoji, category, user & note)
class HomeWidgetBridge {
  HomeWidgetBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.rayhan.rayna/home_widgets',
  );

  static bool _listenerInitialized = false;

  /// Listens for Home Screen widget deep-link taps (both cold start and warm
  /// resume via `onNewIntent`) and invokes [onRoute] with `/moments`, `/send`,
  /// or `/mood`.
  static Future<void> initializeRouteListener(
    void Function(String route) onRoute,
  ) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (!_listenerInitialized) {
      _listenerInitialized = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onWidgetRoute') {
          final route = (call.arguments as String?)?.trim() ?? '';
          if (route.isNotEmpty) {
            onRoute(route);
          }
        }
      });
    }

    try {
      final initialRoute =
          (await _channel.invokeMethod<String>(
            'getInitialWidgetRoute',
          ))?.trim() ??
          '';
      if (initialRoute.isNotEmpty) {
        onRoute(initialRoute);
      }
    } catch (e) {
      debugPrint('HomeWidgetBridge.getInitialWidgetRoute warning: $e');
    }
  }

  /// Updates the Locket-style Rayna Photo Widget with the latest Moment and
  /// reaction credentials so widget reaction taps work without opening the app.
  static Future<void> updateMomentWidget({
    required String senderName,
    required String caption,
    required String timeLabel,
    String? imageUrl,
    String? pairId,
    String? momentId,
    String? uid,
    String? userName,
    String? idToken,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      Uint8List? imageBytes;
      if (imageUrl != null && imageUrl.isNotEmpty) {
        imageBytes = await _resolveImageBytes(imageUrl);
      }
      await _channel.invokeMethod<void>('updateMomentWidget', {
        'senderName': senderName,
        'caption': caption,
        'timeLabel': timeLabel,
        'imageBytes': imageBytes,
        'pairId': pairId ?? '',
        'momentId': momentId ?? '',
        'uid': uid ?? '',
        'userName': userName ?? '',
        'idToken': idToken ?? '',
      });
    } catch (e) {
      debugPrint('HomeWidgetBridge.updateMomentWidget warning: $e');
    }
  }

  /// Returns and clears any offline widget reaction queued while the auth
  /// token was expired, so Flutter can sync it immediately on next open.
  static Future<Map<String, dynamic>?> consumePendingWidgetReaction() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final raw = await _channel.invokeMethod<String>(
        'consumePendingWidgetReaction',
      );
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Updates the Rayna Mood Check-In Widget with the latest Mood check-in.
  static Future<void> updateMoodWidget({
    required String emoji,
    required String category,
    required String subtitle,
    required String note,
    required String timeLabel,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('updateMoodWidget', {
        'emoji': emoji,
        'category': category,
        'subtitle': subtitle,
        'note': note,
        'timeLabel': timeLabel,
      });
    } catch (e) {
      debugPrint('HomeWidgetBridge.updateMoodWidget warning: $e');
    }
  }

  static Future<Uint8List?> _resolveImageBytes(String url) async {
    if (url.startsWith('data:image')) {
      try {
        final comma = url.indexOf(',');
        final raw = comma != -1 ? url.substring(comma + 1) : url;
        return base64Decode(raw);
      } catch (_) {
        return null;
      }
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return null;
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 6));
      if (res.statusCode != HttpStatus.ok) return null;
      final chunks = <int>[];
      await for (final chunk in res) {
        chunks.addAll(chunk);
        if (chunks.length > 3 * 1024 * 1024) return null;
      }
      return Uint8List.fromList(chunks);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

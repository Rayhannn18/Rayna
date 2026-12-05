import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridges Flutter with the native Android [RaynaBackgroundLocationReceiver]
/// so real-time location keeps updating in the background even when Rayna is
/// closed or the screen is locked — with zero persistent notification banner.
class BackgroundLocationBridge {
  BackgroundLocationBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.rayhan.rayna/bg_location',
  );

  static const String endpointUrl = String.fromEnvironment(
    'LOCATION_SYNC_URL',
    defaultValue: 'https://rayna-push-server.vercel.app/api/location',
  );

  /// Requests a 30-day scoped HMAC sync token from the Vercel relay and starts
  /// native Android background location updates for [pairId].
  static Future<void> startForPair(String pairId) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (pairId.trim().isEmpty) return;

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final idToken = await user.getIdToken();
      if (idToken == null || idToken.isEmpty) return;

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      String? syncToken;
      try {
        final request = await client
            .postUrl(Uri.parse(endpointUrl))
            .timeout(const Duration(seconds: 8));
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        request.write(
          jsonEncode({'action': 'issue_token', 'pairId': pairId.trim()}),
        );
        final response = await request.close().timeout(
          const Duration(seconds: 8),
        );
        if (response.statusCode == HttpStatus.ok) {
          final body = await response.transform(utf8.decoder).join();
          final decoded = jsonDecode(body);
          if (decoded is Map<String, dynamic>) {
            syncToken = decoded['syncToken'] as String?;
          }
        } else {
          await response.drain<void>();
        }
      } finally {
        client.close(force: true);
      }

      if (syncToken != null && syncToken.isNotEmpty) {
        await _channel.invokeMethod<void>('startBackgroundLocation', {
          'syncToken': syncToken,
          'endpoint': endpointUrl,
        });
      }
    } catch (e) {
      debugPrint('BackgroundLocationBridge.startForPair warning: $e');
    }
  }

  /// Stops native Android background location updates and clears the token.
  static Future<void> stop() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('stopBackgroundLocation');
    } catch (e) {
      debugPrint('BackgroundLocationBridge.stop warning: $e');
    }
  }
}

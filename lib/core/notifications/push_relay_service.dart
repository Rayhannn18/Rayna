import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Fire-and-forget client for Rayna's free Vercel FCM push relay (`push-server`).
///
/// Sends an authenticated POST request with the signed-in user's Firebase ID
/// token so the partner receives a real FCM push notification immediately even
/// when their Rayna app is completely closed or their screen is locked.
class PushRelayService {
  PushRelayService._();

  /// Deployed Vercel endpoint URL (overrideable via `--dart-define=PUSH_SERVER_URL=...`).
  static const String endpointUrl = String.fromEnvironment(
    'PUSH_SERVER_URL',
    defaultValue: 'https://rayna-push-server.vercel.app/api/notify',
  );

  static bool get isConfigured =>
      endpointUrl.isNotEmpty &&
      endpointUrl.startsWith('https://') &&
      !endpointUrl.contains('YOUR_VERCEL_DOMAIN');

  /// Dispatches a real FCM push notification via the relay without blocking UI.
  static void notify({
    required String type,
    required String title,
    required String body,
    String? pairId,
    String? targetUid,
    String? eventId,
    String? momentId,
    String? moodHistoryId,
    String? speedAlertId,
    String? imageUrl,
  }) {
    if (kIsWeb || !isConfigured) return;
    unawaited(
      _send(
        type: type,
        title: title,
        body: body,
        pairId: pairId,
        targetUid: targetUid,
        eventId: eventId,
        momentId: momentId,
        moodHistoryId: moodHistoryId,
        speedAlertId: speedAlertId,
        imageUrl: imageUrl,
      ),
    );
  }

  static Future<void> _send({
    required String type,
    required String title,
    required String body,
    String? pairId,
    String? targetUid,
    String? eventId,
    String? momentId,
    String? moodHistoryId,
    String? speedAlertId,
    String? imageUrl,
  }) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;
      final idToken = await user.getIdToken();
      if (idToken == null || idToken.isEmpty) return;

      final payload = <String, dynamic>{
        'type': type,
        'title': title,
        'body': body,
        if (pairId != null && pairId.isNotEmpty) 'pairId': pairId,
        if (targetUid != null && targetUid.isNotEmpty) 'targetUid': targetUid,
        if (eventId != null && eventId.isNotEmpty) 'eventId': eventId,
        if (momentId != null && momentId.isNotEmpty) 'momentId': momentId,
        if (moodHistoryId != null && moodHistoryId.isNotEmpty)
          'moodHistoryId': moodHistoryId,
        if (speedAlertId != null && speedAlertId.isNotEmpty)
          'speedAlertId': speedAlertId,
        if (imageUrl != null && imageUrl.startsWith('http'))
          'imageUrl': imageUrl,
      };

      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      try {
        final request = await client
            .postUrl(Uri.parse(endpointUrl))
            .timeout(const Duration(seconds: 8));
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
        request.headers.set(
          HttpHeaders.contentTypeHeader,
          'application/json; charset=utf-8',
        );
        request.write(jsonEncode(payload));
        final response = await request.close().timeout(
          const Duration(seconds: 8),
        );
        await response.drain<void>();
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      debugPrint('PushRelayService._send skipped: $e');
    }
  }
}

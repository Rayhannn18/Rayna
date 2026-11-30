import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// 12 supported real-time Map Reaction emojis (1-tap driving-safe picker).
class MapReactionEmojis {
  const MapReactionEmojis._();

  static const List<String> all = [
    '❤️',
    '😂',
    '😍',
    '😘',
    '🥺',
    '😭',
    '😡',
    '👍',
    '👋',
    '🔥',
    '🎉',
    '🥰',
  ];
}

/// Real-time reaction document stored at `pairs/{pairId}/mapReactions/{reactionId}`.
class MapReactionEvent {
  const MapReactionEvent({
    required this.id,
    required this.senderId,
    required this.receiverId,
    required this.emoji,
    required this.senderName,
    required this.createdAt,
    required this.expiresAt,
  });

  final String id;
  final String senderId;
  final String receiverId;
  final String emoji;
  final String senderName;
  final DateTime createdAt;
  final DateTime expiresAt;

  bool isExpiredAt(DateTime now) => !expiresAt.isAfter(now);

  static MapReactionEvent? fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    if (data == null) return null;

    final emoji = data['emoji'] as String?;
    final senderId = data['senderId'] as String?;
    if (emoji == null ||
        emoji.isEmpty ||
        senderId == null ||
        senderId.isEmpty) {
      return null;
    }

    final createdTs = data['createdAt'] as Timestamp?;
    final expiresTs = data['expiresAt'] as Timestamp?;
    final createdAt = createdTs?.toDate() ?? DateTime.now();
    final expiresAt =
        expiresTs?.toDate() ?? createdAt.add(const Duration(seconds: 15));

    return MapReactionEvent(
      id: doc.id,
      senderId: senderId,
      receiverId: data['receiverId'] as String? ?? '',
      emoji: emoji,
      senderName: data['senderName'] as String? ?? 'Partner',
      createdAt: createdAt,
      expiresAt: expiresAt,
    );
  }

  /// Filters out expired reactions and stale reactions that were created before
  /// the user opened the map screen (with a small 2-second clock-skew grace).
  static List<MapReactionEvent> filterFresh({
    required Iterable<MapReactionEvent> events,
    required DateTime now,
    required DateTime sessionStartedAt,
    Set<String> alreadyShownIds = const {},
  }) {
    final cutoff = sessionStartedAt.subtract(const Duration(seconds: 2));
    return events.where((e) {
      if (alreadyShownIds.contains(e.id)) return false;
      if (e.isExpiredAt(now)) return false;
      if (e.createdAt.isBefore(cutoff)) return false;
      return true;
    }).toList();
  }
}

/// Real-time Firestore service for sending and receiving live map reactions.
class MapReactionService {
  MapReactionService({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _db = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  static const Duration reactionTtl = Duration(seconds: 15);

  CollectionReference<Map<String, dynamic>> _col(String pairId) =>
      _db.collection('pairs').doc(pairId).collection('mapReactions');

  /// Sends a live emoji reaction to the partner on the map.
  Future<String?> sendReaction({
    required String pairId,
    required String receiverId,
    required String emoji,
    required String senderName,
  }) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || pairId.isEmpty || emoji.isEmpty) return null;

    try {
      final expiresAt = DateTime.now().add(reactionTtl);
      final docRef = await _col(pairId).add({
        'senderId': uid,
        'receiverId': receiverId,
        'emoji': emoji,
        'senderName': senderName.trim().isEmpty ? 'Partner' : senderName.trim(),
        'createdAt': FieldValue.serverTimestamp(),
        'expiresAt': Timestamp.fromDate(expiresAt),
      });
      return docRef.id;
    } catch (e) {
      debugPrint('MapReactionService.sendReaction error: $e');
      return null;
    }
  }

  /// Streams recent map reactions for the pair.
  Stream<List<MapReactionEvent>> reactionsStream(String pairId) {
    return _col(
      pairId,
    ).orderBy('createdAt', descending: true).limit(15).snapshots().map((snap) {
      final events = <MapReactionEvent>[];
      for (final doc in snap.docs) {
        final parsed = MapReactionEvent.fromDoc(doc);
        if (parsed != null) events.add(parsed);
      }
      return events;
    });
  }
}

import 'package:cloud_firestore/cloud_firestore.dart';

import 'mood_history_model.dart';

/// Model representing a single reply/comment stored at
/// `pairs/{pairId}/moodHistory/{historyId}/responses/{responseId}`.
class MoodResponse {
  const MoodResponse({
    required this.id,
    required this.uid,
    required this.displayName,
    required this.message,
    required this.moodHistoryId,
    required this.pairId,
    required this.createdAt,
  });

  final String id;
  final String uid;
  final String displayName;
  final String message;
  final String moodHistoryId;
  final String pairId;
  final DateTime? createdAt;

  factory MoodResponse.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return MoodResponse.fromMap(id: doc.id, data: data);
  }

  factory MoodResponse.fromMap({
    required String id,
    required Map<String, dynamic> data,
  }) {
    final rawCreatedAt = data['createdAt'];
    DateTime? parsedCreatedAt;
    if (rawCreatedAt is Timestamp) {
      parsedCreatedAt = rawCreatedAt.toDate().toLocal();
    } else if (rawCreatedAt is DateTime) {
      parsedCreatedAt = rawCreatedAt.toLocal();
    }

    return MoodResponse(
      id: id,
      uid: (data['uid'] as String?)?.trim() ?? '',
      displayName: (data['displayName'] as String?)?.trim() ?? '',
      message: (data['message'] as String?)?.trim() ?? '',
      moodHistoryId: (data['moodHistoryId'] as String?)?.trim() ?? '',
      pairId: (data['pairId'] as String?)?.trim() ?? '',
      createdAt: parsedCreatedAt,
    );
  }

  /// Returns `true` if this reply belongs to [currentUid].
  bool isOwnedBy(String? currentUid) {
    return currentUid != null && currentUid.isNotEmpty && uid == currentUid;
  }

  /// Resolves the author name for display, falling back to "You" or "Partner".
  String resolvedAuthorName({required String? currentUid}) {
    if (displayName.isNotEmpty) return displayName;
    if (currentUid != null && uid == currentUid) return 'You';
    return 'Partner';
  }

  /// Formats the local time as `h:mm AM/PM` (or `Baru saja` if pending).
  String formattedTime() {
    final dt = createdAt?.toLocal();
    if (dt == null) return 'Baru saja';
    return MoodHistoryEntry.formatLocalTime(dt);
  }
}

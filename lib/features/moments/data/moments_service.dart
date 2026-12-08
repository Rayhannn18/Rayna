import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/notifications/push_relay_service.dart';
import '../../../core/validation/validators.dart';

/// Supported Moment quick reaction options shared across cards, detail,
/// full-screen viewer, and notifications.
class MomentReactionOption {
  const MomentReactionOption({
    required this.emoji,
    required this.label,
    required this.actionId,
  });

  final String emoji;
  final String label;
  final String actionId;

  static const List<MomentReactionOption> all = [
    MomentReactionOption(emoji: '❤️', label: 'Love', actionId: 'react_love'),
    MomentReactionOption(emoji: '😂', label: 'Haha', actionId: 'react_haha'),
    MomentReactionOption(emoji: '🔥', label: 'Fire', actionId: 'react_fire'),
    MomentReactionOption(emoji: '🥺', label: 'Aww', actionId: 'react_aww'),
  ];
}

class MomentsService {
  MomentsService({
    FirebaseFirestore? firestore,
    FirebaseStorage? storage,
    FirebaseAuth? auth,
    ImagePicker? picker,
  }) : _firestore = firestore,
       _storageOverride = storage,
       _authOverride = auth,
       _pickerOverride = picker;

  final FirebaseFirestore? _firestore;
  final FirebaseStorage? _storageOverride;
  final FirebaseAuth? _authOverride;
  final ImagePicker? _pickerOverride;

  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;
  FirebaseStorage get _storage => _storageOverride ?? FirebaseStorage.instance;
  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;
  ImagePicker get _picker => _pickerOverride ?? ImagePicker();

  String get uid => _auth.currentUser!.uid;
  String? get uidOrNull => _auth.currentUser?.uid;

  CollectionReference<Map<String, dynamic>> _momentsCol(String pairId) =>
      _db.collection('pairs').doc(pairId).collection('moments');

  Stream<QuerySnapshot<Map<String, dynamic>>> stream(String pairId) =>
      _momentsCol(
        pairId,
      ).orderBy('createdAt', descending: true).limit(30).snapshots();

  Stream<DocumentSnapshot<Map<String, dynamic>>> momentStream({
    required String pairId,
    required String momentId,
  }) => _momentsCol(pairId).doc(momentId).snapshots();

  /// Resolves download URL with fallback between primary and secondary storage buckets.
  Future<String> downloadUrl(String storagePath) async {
    try {
      return await _storage.ref(storagePath).getDownloadURL();
    } catch (_) {
      try {
        final fallback = FirebaseStorage.instanceFor(
          bucket: 'gs://closer-3e8d7.appspot.com',
        );
        return await fallback.ref(storagePath).getDownloadURL();
      } catch (_) {
        final fallback2 = FirebaseStorage.instanceFor(
          bucket: 'gs://closer-3e8d7.firebasestorage.app',
        );
        return await fallback2.ref(storagePath).getDownloadURL();
      }
    }
  }

  static const MethodChannel _mediaChannel = MethodChannel(
    'com.rayhan.rayna/home_widgets',
  );

  /// Picks an HD image from camera or gallery (up to 1920px, 90% JPEG quality).
  Future<XFile?> pickImage({ImageSource source = ImageSource.gallery}) async {
    return _picker.pickImage(
      source: source,
      imageQuality: 90,
      maxWidth: 1920,
      maxHeight: 1920,
    );
  }

  /// Gently fits JPEG bytes under ~700 KB ONLY when falling back to Firestore
  /// base64 storage (1 MB document limit), preserving maximum HD sharpness.
  Future<Uint8List> _fitBytesForFirestoreFallback(Uint8List bytes) async {
    const maxRawBytes = 700 * 1024;
    if (bytes.lengthInBytes <= maxRawBytes) return bytes;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return bytes;
    try {
      final compressed = await _mediaChannel.invokeMethod<Uint8List>(
        'compressJpeg',
        {'bytes': bytes, 'maxBytes': maxRawBytes},
      );
      if (compressed != null && compressed.isNotEmpty) {
        return compressed;
      }
    } catch (_) {}
    return bytes;
  }

  /// Uploads photo bytes. Tries Firebase Storage first, and seamlessly falls back
  /// to an embedded Firestore base64 payload if Storage bucket is unprovisioned or unreachable.
  Future<String> uploadBytes({
    required String pairId,
    required Uint8List bytes,
    String caption = '',
    String? senderDisplayName,
    String? senderPhotoUrl,
  }) async {
    final captionError = Validators.caption(caption);
    if (captionError != null) throw MomentsException(captionError);

    if (bytes.lengthInBytes > 10 * 1024 * 1024) {
      throw const MomentsException('Photo must be smaller than 10 MB.');
    }

    final user = _auth.currentUser;
    final name = senderDisplayName ?? user?.displayName ?? 'Partner';

    final ref = _momentsCol(pairId).doc();
    final path = 'pairs/$pairId/moments/${ref.id}.jpg';

    String resolvedDownloadUrl;

    // 1. Attempt upload to Firebase Storage
    try {
      final uploadTask = _storage
          .ref(path)
          .putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
      final snapshot = await uploadTask;
      resolvedDownloadUrl = await snapshot.ref.getDownloadURL();
    } catch (_) {
      // 2. If Storage is unprovisioned or object-not-found, attempt legacy bucket
      try {
        final fallback = FirebaseStorage.instanceFor(
          bucket: 'gs://closer-3e8d7.appspot.com',
        );
        final snapshot2 = await fallback
            .ref(path)
            .putData(bytes, SettableMetadata(contentType: 'image/jpeg'));
        resolvedDownloadUrl = await snapshot2.ref.getDownloadURL();
      } catch (_) {
        // 3. Resilient Fallback: Fit under Firestore 1 MB limit at highest HD quality
        final fittedBytes = await _fitBytesForFirestoreFallback(bytes);
        final base64String = base64Encode(fittedBytes);
        resolvedDownloadUrl = 'data:image/jpeg;base64,$base64String';
      }
    }

    // 4. Save moment document in Firestore with resolved download URL
    final cleanCaption = caption.trim();
    await ref.set({
      'senderUid': uid,
      'senderName': name,
      if (senderPhotoUrl != null && senderPhotoUrl.isNotEmpty)
        'senderPhotoUrl': senderPhotoUrl,
      'storagePath': path,
      'downloadUrl': resolvedDownloadUrl,
      'caption': cleanCaption,
      'status': 'ready',
      'createdAt': FieldValue.serverTimestamp(),
      'uploadedAt': FieldValue.serverTimestamp(),
    });

    PushRelayService.notify(
      type: 'moment',
      pairId: pairId,
      momentId: ref.id,
      eventId: 'moment_${ref.id}',
      imageUrl: resolvedDownloadUrl,
      title: 'Rayna · New Moment',
      body: cleanCaption.isNotEmpty
          ? '$name sent you a moment ❤️ "$cleanCaption"'
          : '$name sent you a moment ❤️',
    );

    return ref.id;
  }

  /// Deletes a moment from both Firestore and Firebase Storage.
  Future<void> deleteMoment({
    required String pairId,
    required String momentId,
  }) async {
    final docRef = _momentsCol(pairId).doc(momentId);
    final doc = await docRef.get();
    if (!doc.exists) return;

    final data = doc.data();
    if (data?['senderUid'] != uid) {
      throw const MomentsException('You can only delete your own moments.');
    }

    final storagePath = data?['storagePath'] as String?;

    await docRef.delete();

    if (storagePath != null && storagePath.isNotEmpty) {
      try {
        await _storage.ref(storagePath).delete();
      } catch (_) {}
    }
  }

  // ── Functional Reactions (`pairs/{pairId}/moments/{momentId}/reactions/{uid}`) ──

  /// Real-time stream of reactions for a Moment.
  Stream<QuerySnapshot<Map<String, dynamic>>> reactionsStream({
    required String pairId,
    required String momentId,
  }) => _momentsCol(pairId).doc(momentId).collection('reactions').snapshots();

  /// Adds, switches, or toggles off the current user's reaction on a Moment.
  ///
  /// Uses `uid` as the document ID so one user never creates duplicate reactions.
  /// Pressing the same active emoji removes the reaction.
  Future<void> toggleReaction({
    required String pairId,
    required String momentId,
    required MomentReactionOption option,
    String? displayName,
  }) async {
    final currentUid = uidOrNull;
    if (currentUid == null) {
      throw const MomentsException('Please sign in first.');
    }

    final ref = _momentsCol(
      pairId,
    ).doc(momentId).collection('reactions').doc(currentUid);

    final existing = await ref.get();
    if (existing.exists && existing.data()?['emoji'] == option.emoji) {
      await ref.delete();
      return;
    }

    final name =
        (displayName ?? _auth.currentUser?.displayName ?? '').trim().isNotEmpty
        ? (displayName ?? _auth.currentUser?.displayName ?? '').trim()
        : 'Partner';

    await ref.set({
      'uid': currentUid,
      'displayName': name,
      'emoji': option.emoji,
      'label': option.label,
      'actionId': option.actionId,
      'momentId': momentId,
      'pairId': pairId,
      'createdAt': FieldValue.serverTimestamp(),
    });

    PushRelayService.notify(
      type: 'moment_reaction',
      pairId: pairId,
      momentId: momentId,
      eventId: 'react_${momentId}_${currentUid}_${option.actionId}',
      title: 'Rayna · Moment Reaction',
      body: '$name reacted ${option.emoji} to your moment',
    );
  }

  // ── Comments & Threaded Replies (`pairs/{pairId}/moments/{momentId}/comments`) ──

  /// Real-time stream of comments (oldest first for natural reading order).
  Stream<QuerySnapshot<Map<String, dynamic>>> commentsStream({
    required String pairId,
    required String momentId,
    int limit = 60,
  }) => _momentsCol(pairId)
      .doc(momentId)
      .collection('comments')
      .orderBy('createdAt', descending: false)
      .limit(limit)
      .snapshots();

  /// Adds a root comment or a reply (when [parentCommentId] is non-null).
  Future<String> addComment({
    required String pairId,
    required String momentId,
    required String text,
    required String username,
    required String displayName,
    String? userPhotoUrl,
    String? parentCommentId,
    String? parentCommentOwnerUid,
    String? replyToName,
  }) async {
    final currentUid = uidOrNull;
    if (currentUid == null) {
      throw const MomentsException('Please sign in first.');
    }

    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      throw const MomentsException('Comment cannot be empty.');
    }
    if (trimmed.length > 500) {
      throw const MomentsException('Comment must be 500 characters or less.');
    }

    final resolvedAuthorName = displayName.trim().isNotEmpty
        ? displayName.trim()
        : (username.trim().isNotEmpty ? username.trim() : 'Partner');

    final docRef = await _momentsCol(pairId)
        .doc(momentId)
        .collection('comments')
        .add({
          'userId': currentUid,
          'username': username.trim(),
          'displayName': resolvedAuthorName,
          if (userPhotoUrl != null && userPhotoUrl.isNotEmpty)
            'userPhotoUrl': userPhotoUrl,
          'text': trimmed,
          'parentCommentId': parentCommentId,
          if (parentCommentOwnerUid != null && parentCommentOwnerUid.isNotEmpty)
            'parentCommentOwnerUid': parentCommentOwnerUid,
          if (replyToName != null && replyToName.isNotEmpty)
            'replyToName': replyToName,
          'isDeleted': false,
          'createdAt': FieldValue.serverTimestamp(),
        });

    final isReply =
        parentCommentId != null && parentCommentId.trim().isNotEmpty;
    PushRelayService.notify(
      type: isReply ? 'comment_reply' : 'moment_comment',
      pairId: pairId,
      momentId: momentId,
      eventId: 'cmt_${docRef.id}',
      title: isReply
          ? 'Rayna · $resolvedAuthorName membalas komentarmu'
          : 'Rayna · $resolvedAuthorName mengomentari momenmu',
      body: trimmed,
    );

    return docRef.id;
  }

  /// Deletes the current user's own comment or reply.
  ///
  /// If a root comment still has replies ([hasReplies] == true), marks it as
  /// soft-deleted (`isDeleted: true`) so child replies never lose their context.
  Future<void> deleteComment({
    required String pairId,
    required String momentId,
    required String commentId,
    required bool hasReplies,
  }) async {
    final currentUid = uidOrNull;
    if (currentUid == null) {
      throw const MomentsException('Please sign in first.');
    }

    final ref = _momentsCol(
      pairId,
    ).doc(momentId).collection('comments').doc(commentId);
    final snap = await ref.get();
    if (!snap.exists) return;
    if (snap.data()?['userId'] != currentUid) {
      throw const MomentsException('You can only delete your own comments.');
    }

    if (hasReplies) {
      await ref.update({
        'isDeleted': true,
        'text': '',
        'deletedAt': FieldValue.serverTimestamp(),
      });
    } else {
      await ref.delete();
    }
  }

  // ── Comment Likes (`.../comments/{commentId}/likes/{userId}`) ──

  /// Real-time stream of likes for a specific comment.
  Stream<QuerySnapshot<Map<String, dynamic>>> commentLikesStream({
    required String pairId,
    required String momentId,
    required String commentId,
  }) => _momentsCol(pairId)
      .doc(momentId)
      .collection('comments')
      .doc(commentId)
      .collection('likes')
      .snapshots();

  /// Toggles like on a comment using `uid` as doc ID (prevents double-likes).
  Future<void> toggleCommentLike({
    required String pairId,
    required String momentId,
    required String commentId,
  }) async {
    final currentUid = uidOrNull;
    if (currentUid == null) {
      throw const MomentsException('Please sign in first.');
    }

    final likeRef = _momentsCol(pairId)
        .doc(momentId)
        .collection('comments')
        .doc(commentId)
        .collection('likes')
        .doc(currentUid);

    final snap = await likeRef.get();
    if (snap.exists) {
      await likeRef.delete();
    } else {
      await likeRef.set({
        'userId': currentUid,
        'createdAt': FieldValue.serverTimestamp(),
      });
    }
  }
}

class MomentsException implements Exception {
  const MomentsException(this.message);
  final String message;

  @override
  String toString() => message;
}

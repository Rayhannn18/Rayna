import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../../../shared/widgets/user_avatar.dart';
import '../../../auth/providers/auth_providers.dart';
import '../../../map/providers/map_providers.dart';
import '../../../pairing/providers/pairing_providers.dart';
import '../../providers/moments_providers.dart';
import '../widgets/moment_reaction_bar.dart';
import 'full_screen_image_page.dart';

class MomentDetailPage extends ConsumerStatefulWidget {
  const MomentDetailPage({super.key, required this.momentId});

  final String momentId;

  @override
  ConsumerState<MomentDetailPage> createState() => _MomentDetailPageState();
}

class _MomentDetailPageState extends ConsumerState<MomentDetailPage> {
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocus = FocusNode();

  bool _sendingComment = false;
  String? _replyingToCommentId;
  String? _replyingToName;
  String? _replyingToOwnerUid;

  @override
  void dispose() {
    _commentController.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  String _formatTimestamp(Timestamp? timestamp) {
    if (timestamp == null) return 'Baru saja';
    final dt = timestamp.toDate().toLocal();
    final diff = DateTime.now().difference(dt);

    if (diff.inMinutes < 1) return 'Baru saja';
    if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
    if (diff.inHours < 24) return '${diff.inHours} jam lalu';
    if (diff.inDays < 7) return '${diff.inDays} hari lalu';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  void _startReply({
    required String parentId,
    required String targetName,
    required String targetOwnerUid,
  }) {
    setState(() {
      _replyingToCommentId = parentId;
      _replyingToName = targetName;
      _replyingToOwnerUid = targetOwnerUid;
    });
    _commentFocus.requestFocus();
  }

  void _cancelReply() {
    setState(() {
      _replyingToCommentId = null;
      _replyingToName = null;
      _replyingToOwnerUid = null;
    });
  }

  Future<void> _submitComment(String pairId) async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _sendingComment) return;

    setState(() => _sendingComment = true);
    try {
      final userData =
          ref.read(currentUserDocumentProvider).valueOrNull?.data() ??
          const <String, dynamic>{};
      final authUser = FirebaseAuth.instance.currentUser;
      final username = (userData['username'] as String?) ?? '';
      final displayName =
          (userData['displayName'] as String?) ??
          authUser?.displayName ??
          (username.isNotEmpty ? username : 'You');
      final photoUrl = (userData['photoURL'] as String?) ?? authUser?.photoURL;

      await ref
          .read(momentsServiceProvider)
          .addComment(
            pairId: pairId,
            momentId: widget.momentId,
            text: text,
            username: username,
            displayName: displayName,
            userPhotoUrl: photoUrl,
            parentCommentId: _replyingToCommentId,
            parentCommentOwnerUid: _replyingToOwnerUid,
            replyToName: _replyingToName,
          );

      if (mounted) {
        _commentController.clear();
        _cancelReply();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal mengirim komentar: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingComment = false);
    }
  }

  Future<void> _confirmDeleteComment({
    required String pairId,
    required String commentId,
    required bool hasReplies,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(ctx),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Hapus Komentar?', style: AppTextStyles.h3),
        content: Text(
          hasReplies
              ? 'Komentar ini memiliki balasan. Teks komentar akan dihapus sementara balasan tetap terjaga.'
              : 'Komentar ini akan dihapus secara permanen.',
          style: AppTextStyles.bodyMedium.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(momentsServiceProvider)
          .deleteComment(
            pairId: pairId,
            momentId: widget.momentId,
            commentId: commentId,
            hasReplies: hasReplies,
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal menghapus komentar: $e'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _handleDeleteMoment(String pairId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Delete Moment?'),
        content: const Text(
          'This will permanently delete this photo and caption from your shared space.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(c, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await ref
            .read(momentsServiceProvider)
            .deleteMoment(pairId: pairId, momentId: widget.momentId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Moment deleted.'),
              backgroundColor: AppColors.info,
            ),
          );
          if (context.canPop()) {
            context.pop();
          } else {
            context.go(AppRoutes.moments);
          }
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Delete failed: $e'),
              backgroundColor: AppColors.error,
            ),
          );
        }
      }
    }
  }

  Widget _buildMomentImage(String url) {
    if (url.startsWith('data:image')) {
      try {
        final raw = url.contains(',') ? url.split(',').last : url;
        return Image.memory(
          base64Decode(raw),
          width: double.infinity,
          fit: BoxFit.cover,
        );
      } catch (_) {
        return const SizedBox(
          height: 240,
          child: Center(child: Icon(Icons.broken_image_rounded)),
        );
      }
    }
    return Image.network(
      url,
      width: double.infinity,
      fit: BoxFit.cover,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const SizedBox(
          height: 260,
          child: Center(
            child: CircularProgressIndicator(color: AppColors.dustyRose),
          ),
        );
      },
      errorBuilder: (_, _, _) => const SizedBox(
        height: 240,
        child: Center(child: Icon(Icons.broken_image_rounded)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pairId =
        ref
                .watch(currentUserDocumentProvider)
                .valueOrNull
                ?.data()?['activePairId']
            as String?;
    final currentUid = FirebaseAuth.instance.currentUser?.uid;

    if (pairId == null || pairId.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Moment')),
        body: const Center(child: Text('No active pair found.')),
      );
    }

    final service = ref.read(momentsServiceProvider);

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: service.momentStream(pairId: pairId, momentId: widget.momentId),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            body: const Center(
              child: CircularProgressIndicator(color: AppColors.dustyRose),
            ),
          );
        }

        if (snapshot.hasError || !snapshot.hasData || !snapshot.data!.exists) {
          return Scaffold(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            appBar: AppBar(title: const Text('Moment')),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.broken_image_outlined,
                      size: 56,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(height: 16),
                    Text('Moment unavailable', style: AppTextStyles.h3),
                    const SizedBox(height: 8),
                    const Text('This photo may have been removed.'),
                  ],
                ),
              ),
            ),
          );
        }

        final data = snapshot.data!.data()!;
        final caption = data['caption'] as String? ?? '';
        final senderName = data['senderName'] as String? ?? 'Partner';
        final senderUid = data['senderUid'] as String?;
        final isOwner = senderUid == currentUid;
        final liveMyPhoto =
            ref
                    .watch(currentUserDocumentProvider)
                    .valueOrNull
                    ?.data()?['photoURL']
                as String? ??
            ref.read(authServiceProvider).currentUser?.photoURL;
        final livePartnerPhoto =
            ref.watch(partnerProfileProvider).valueOrNull?.data()?['photoURL']
                as String?;
        final senderPhoto = isOwner
            ? (liveMyPhoto ?? data['senderPhotoUrl'] as String?)
            : (livePartnerPhoto ?? data['senderPhotoUrl'] as String?);
        final downloadUrl = data['downloadUrl'] as String? ?? '';
        final timeString = _formatTimestamp(data['createdAt'] as Timestamp?);

        return Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          resizeToAvoidBottomInset: true,
          appBar: AppBar(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: () {
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go(AppRoutes.moments);
                }
              },
            ),
            title: Text(
              isOwner ? 'Your Moment' : "$senderName's Moment",
              style: AppTextStyles.h3,
            ),
            centerTitle: true,
            actions: [
              if (isOwner)
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.error,
                  ),
                  tooltip: 'Delete moment',
                  onPressed: () => _handleDeleteMoment(pairId),
                ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: service.commentsStream(
                    pairId: pairId,
                    momentId: widget.momentId,
                  ),
                  builder: (context, commentsSnap) {
                    final allComments = commentsSnap.data?.docs ?? const [];
                    final rootComments = allComments
                        .where(
                          (d) =>
                              (d.data()['parentCommentId'] as String?) == null,
                        )
                        .toList();
                    final repliesByParent =
                        <
                          String,
                          List<QueryDocumentSnapshot<Map<String, dynamic>>>
                        >{};
                    for (final doc in allComments) {
                      final parentId = doc.data()['parentCommentId'] as String?;
                      if (parentId != null && parentId.isNotEmpty) {
                        repliesByParent
                            .putIfAbsent(parentId, () => [])
                            .add(doc);
                      }
                    }

                    return ListView(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                      children: [
                        // ── Moment Card ──────────────────────────────────
                        Card(
                          elevation: 0,
                          color: AppColors.cardOf(context),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                            side: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    UserAvatar(
                                      photoUrl: senderPhoto,
                                      name: senderName,
                                      radius: 18,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            isOwner ? 'You' : senderName,
                                            style: AppTextStyles.labelLarge
                                                .copyWith(fontSize: 14),
                                          ),
                                          Text(
                                            timeString,
                                            style: AppTextStyles.bodySmall
                                                .copyWith(
                                                  fontSize: 11.5,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (downloadUrl.isNotEmpty)
                                      IconButton(
                                        icon: const Icon(
                                          Icons.fullscreen_rounded,
                                          color: AppColors.textSecondary,
                                        ),
                                        tooltip: 'View full screen',
                                        onPressed: () =>
                                            FullScreenImagePage.open(
                                              context,
                                              imageUrl: downloadUrl,
                                              pairId: pairId,
                                              momentId: widget.momentId,
                                              senderName: isOwner
                                                  ? 'You'
                                                  : senderName,
                                              caption: caption,
                                              timeLabel: timeString,
                                            ),
                                      ),
                                  ],
                                ),
                              ),

                              // Tapping the photo opens FullScreenImagePage on top of Detail
                              if (downloadUrl.isNotEmpty)
                                GestureDetector(
                                  onTap: () => FullScreenImagePage.open(
                                    context,
                                    imageUrl: downloadUrl,
                                    pairId: pairId,
                                    momentId: widget.momentId,
                                    senderName: isOwner ? 'You' : senderName,
                                    caption: caption,
                                    timeLabel: timeString,
                                  ),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxHeight: 380,
                                    ),
                                    child: _buildMomentImage(downloadUrl),
                                  ),
                                ),

                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  14,
                                  16,
                                  14,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (caption.isNotEmpty) ...[
                                      Text(
                                        caption,
                                        style: AppTextStyles.bodyLarge.copyWith(
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    MomentReactionBar(
                                      pairId: pairId,
                                      momentId: widget.momentId,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 20),

                        // ── Comments Header ──────────────────────────────
                        Row(
                          children: [
                            Text(
                              'Komentar',
                              style: AppTextStyles.h3.copyWith(fontSize: 17),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.dustyRose.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${allComments.length}',
                                style: AppTextStyles.labelSmall.copyWith(
                                  color: AppColors.dustyRose,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        if (commentsSnap.connectionState ==
                            ConnectionState.waiting)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 24),
                            child: Center(
                              child: CircularProgressIndicator(
                                color: AppColors.dustyRose,
                              ),
                            ),
                          )
                        else if (rootComments.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: AppColors.cardOf(context),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: AppColors.dividerOf(context),
                              ),
                            ),
                            child: Text(
                              'Belum ada komentar. Jadilah yang pertama menulis pesan manis di sini ❤️',
                              style: AppTextStyles.bodySmall.copyWith(
                                color: AppColors.textSecondary,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          )
                        else
                          ...rootComments.map((rootDoc) {
                            final replies =
                                repliesByParent[rootDoc.id] ?? const [];
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _CommentTile(
                                  pairId: pairId,
                                  momentId: widget.momentId,
                                  doc: rootDoc,
                                  currentUid: currentUid,
                                  isReply: false,
                                  hasReplies: replies.isNotEmpty,
                                  timeLabel: _formatTimestamp(
                                    rootDoc.data()['createdAt'] as Timestamp?,
                                  ),
                                  onReply: () => _startReply(
                                    parentId: rootDoc.id,
                                    targetName:
                                        (rootDoc.data()['displayName']
                                            as String?) ??
                                        'Partner',
                                    targetOwnerUid:
                                        (rootDoc.data()['userId'] as String?) ??
                                        '',
                                  ),
                                  onDelete: () => _confirmDeleteComment(
                                    pairId: pairId,
                                    commentId: rootDoc.id,
                                    hasReplies: replies.isNotEmpty,
                                  ),
                                ),
                                ...replies.map(
                                  (replyDoc) => Padding(
                                    padding: const EdgeInsets.only(left: 34),
                                    child: _CommentTile(
                                      pairId: pairId,
                                      momentId: widget.momentId,
                                      doc: replyDoc,
                                      currentUid: currentUid,
                                      isReply: true,
                                      hasReplies: false,
                                      timeLabel: _formatTimestamp(
                                        replyDoc.data()['createdAt']
                                            as Timestamp?,
                                      ),
                                      onReply: () => _startReply(
                                        // Cap thread depth cleanly under root parent
                                        parentId: rootDoc.id,
                                        targetName:
                                            (replyDoc.data()['displayName']
                                                as String?) ??
                                            'Partner',
                                        targetOwnerUid:
                                            (replyDoc.data()['userId']
                                                as String?) ??
                                            '',
                                      ),
                                      onDelete: () => _confirmDeleteComment(
                                        pairId: pairId,
                                        commentId: replyDoc.id,
                                        hasReplies: false,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }),
                      ],
                    );
                  },
                ),
              ),

              // ── Keyboard-Safe Comment & Reply Input Bar ──────────────────
              Container(
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context),
                  border: Border(
                    top: BorderSide(color: AppColors.dividerOf(context)),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_replyingToCommentId != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          color: AppColors.dustyRose.withValues(alpha: 0.10),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.reply_rounded,
                                size: 16,
                                color: AppColors.dustyRose,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Membalas ${_replyingToName ?? 'Partner'}',
                                  style: AppTextStyles.bodySmall.copyWith(
                                    color: AppColors.dustyRose,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              GestureDetector(
                                onTap: _cancelReply,
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _commentController,
                                focusNode: _commentFocus,
                                textInputAction: TextInputAction.send,
                                maxLines: 3,
                                minLines: 1,
                                maxLength: 500,
                                onSubmitted: (_) => _submitComment(pairId),
                                decoration: InputDecoration(
                                  counterText: '',
                                  hintText: _replyingToCommentId != null
                                      ? 'Tulis balasan...'
                                      : 'Tambahkan komentar...',
                                  filled: true,
                                  fillColor: AppColors.inputFillOf(context),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(20),
                                    borderSide: BorderSide.none,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              onPressed: _sendingComment
                                  ? null
                                  : () => _submitComment(pairId),
                              icon: _sendingComment
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.dustyRose,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.send_rounded,
                                      color: AppColors.dustyRose,
                                    ),
                              tooltip: 'Kirim komentar',
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CommentTile extends ConsumerWidget {
  const _CommentTile({
    required this.pairId,
    required this.momentId,
    required this.doc,
    required this.currentUid,
    required this.isReply,
    required this.hasReplies,
    required this.timeLabel,
    required this.onReply,
    required this.onDelete,
  });

  final String pairId;
  final String momentId;
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final String? currentUid;
  final bool isReply;
  final bool hasReplies;
  final String timeLabel;
  final VoidCallback onReply;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = doc.data();
    final isDeleted = data['isDeleted'] == true;
    final authorUid = data['userId'] as String?;
    final isMine = authorUid != null && authorUid == currentUid;
    final authorName =
        (data['displayName'] as String?)?.trim().isNotEmpty == true
        ? (data['displayName'] as String).trim()
        : 'Partner';
    final photoUrl = data['userPhotoUrl'] as String?;
    final text = data['text'] as String? ?? '';
    final replyToName = data['replyToName'] as String?;
    final service = ref.read(momentsServiceProvider);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isReply
            ? AppColors.cardOf(context).withValues(alpha: 0.88)
            : AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isReply
              ? AppColors.accentOf(context).withValues(alpha: 0.25)
              : AppColors.dividerOf(context),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UserAvatar(
            photoUrl: isDeleted ? null : photoUrl,
            name: isDeleted ? '?' : authorName,
            radius: isReply ? 14 : 17,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        isDeleted ? 'Komentar dihapus' : authorName,
                        style: AppTextStyles.labelMedium.copyWith(
                          fontSize: 13,
                          color: isDeleted
                              ? AppColors.textSecondaryOf(context)
                              : AppColors.textPrimaryOf(context),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      timeLabel,
                      style: AppTextStyles.caption.copyWith(
                        color: AppColors.textHint,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (isDeleted)
                  Text(
                    'Komentar ini telah dihapus oleh pengirim.',
                    style: AppTextStyles.bodySmall.copyWith(
                      fontStyle: FontStyle.italic,
                      color: AppColors.textHint,
                    ),
                  )
                else
                  RichText(
                    text: TextSpan(
                      style: AppTextStyles.bodyMedium.copyWith(
                        fontSize: 13.5,
                        color: AppColors.textPrimaryOf(context),
                      ),
                      children: [
                        if (isReply &&
                            replyToName != null &&
                            replyToName.isNotEmpty)
                          TextSpan(
                            text: '@$replyToName ',
                            style: const TextStyle(
                              color: AppColors.dustyRose,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        TextSpan(text: text),
                      ],
                    ),
                  ),
                if (!isDeleted) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      // Real-time Comment Like
                      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                        stream: service.commentLikesStream(
                          pairId: pairId,
                          momentId: momentId,
                          commentId: doc.id,
                        ),
                        builder: (context, likeSnap) {
                          final likes = likeSnap.data?.docs ?? const [];
                          final likedByMe = likes.any(
                            (l) => l.id == currentUid,
                          );
                          return GestureDetector(
                            onTap: () => service.toggleCommentLike(
                              pairId: pairId,
                              momentId: momentId,
                              commentId: doc.id,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 14),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    likedByMe
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    size: 15,
                                    color: likedByMe
                                        ? AppColors.dustyRose
                                        : AppColors.textSecondary,
                                  ),
                                  if (likes.isNotEmpty) ...[
                                    const SizedBox(width: 4),
                                    Text(
                                      '${likes.length}',
                                      style: AppTextStyles.caption.copyWith(
                                        color: likedByMe
                                            ? AppColors.dustyRose
                                            : AppColors.textSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                      GestureDetector(
                        onTap: onReply,
                        child: Text(
                          'Reply',
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.textSecondary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isMine) ...[
                        const SizedBox(width: 14),
                        GestureDetector(
                          onTap: onDelete,
                          child: Text(
                            'Hapus',
                            style: AppTextStyles.caption.copyWith(
                              color: AppColors.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../../../core/validation/validators.dart';
import '../../../pairing/providers/pairing_providers.dart';
import '../../data/mood_config.dart';
import '../../data/mood_history_model.dart';
import '../../data/mood_response_model.dart';
import '../../data/mood_service.dart';
import '../../providers/mood_providers.dart';

/// Shows a clean bottom sheet containing full details of a Mood History entry
/// along with a real-time reply/comment thread and inline reply input.
Future<void> showMoodHistoryDetailSheet({
  required BuildContext context,
  required String pairId,
  required MoodHistoryEntry entry,
  required String? currentUid,
  required VoidCallback onRequestDelete,
  bool autoFocusReply = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.cardOf(context),
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => MoodHistoryDetailSheet(
      pairId: pairId,
      entry: entry,
      currentUid: currentUid,
      autoFocusReply: autoFocusReply,
      onDelete: () {
        Navigator.of(ctx).pop();
        onRequestDelete();
      },
    ),
  );
}

class MoodHistoryDetailSheet extends ConsumerStatefulWidget {
  const MoodHistoryDetailSheet({
    super.key,
    required this.pairId,
    required this.entry,
    required this.currentUid,
    required this.onDelete,
    this.autoFocusReply = false,
  });

  final String pairId;
  final MoodHistoryEntry entry;
  final String? currentUid;
  final VoidCallback onDelete;
  final bool autoFocusReply;

  @override
  ConsumerState<MoodHistoryDetailSheet> createState() =>
      _MoodHistoryDetailSheetState();
}

class _MoodHistoryDetailSheetState
    extends ConsumerState<MoodHistoryDetailSheet> {
  final TextEditingController _replyController = TextEditingController();
  final FocusNode _replyFocusNode = FocusNode();
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    if (widget.autoFocusReply) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _replyFocusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _replyController.dispose();
    _replyFocusNode.dispose();
    super.dispose();
  }

  Future<void> _submitReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      final userData = ref
          .read(currentUserDocumentProvider)
          .valueOrNull
          ?.data();
      final displayName = userData?['displayName'] as String?;

      await ref
          .read(moodServiceProvider)
          .addMoodResponse(
            pairId: widget.pairId,
            historyId: widget.entry.id,
            message: text,
            targetUid: widget.entry.uid,
            displayName: displayName,
          );

      if (mounted) {
        _replyController.clear();
      }
    } on MoodException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: AppColors.error),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal mengirim balasan. Coba lagi ya.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _deleteReply(MoodResponse response) async {
    try {
      await ref
          .read(moodServiceProvider)
          .deleteMoodResponse(
            pairId: widget.pairId,
            historyId: widget.entry.id,
            responseId: response.id,
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal menghapus balasan.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final currentUid = widget.currentUid;
    final isOwn = entry.isOwnedBy(currentUid);
    final author = entry.resolvedAuthorName(currentUid: currentUid);
    final circleColor = MoodConfig.circleColorFor(entry.mood);
    final badgeBg = MoodConfig.categoryBadgeColor(entry.category);
    final badgeText = MoodConfig.categoryTextColor(entry.category);
    final responsesAsync = ref.watch(
      moodResponsesProvider((pairId: widget.pairId, historyId: entry.id)),
    );
    final viewInsets = MediaQuery.of(context).viewInsets;
    final maxHeight = MediaQuery.of(context).size.height * 0.85;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Drag handle ──────────────────────────────────────────────
              const SizedBox(height: 12),
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.dividerOf(context),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // ── Scrollable Detail & Replies ──────────────────────────────
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header with emoji, mood, category badge, and optional delete
                      Row(
                        children: [
                          Container(
                            width: 56,
                            height: 56,
                            decoration: BoxDecoration(
                              color: circleColor,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              entry.emoji,
                              style: const TextStyle(fontSize: 28, height: 1.1),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Flexible(
                                      child: Text(
                                        entry.mood.isNotEmpty
                                            ? entry.mood
                                            : 'Mood',
                                        style: AppTextStyles.h3.copyWith(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w700,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: badgeBg,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        entry.category,
                                        style: AppTextStyles.labelSmall
                                            .copyWith(
                                              fontSize: 11.5,
                                              color: badgeText,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Text(
                                      author,
                                      style: AppTextStyles.bodyMedium.copyWith(
                                        color: AppColors.textSecondary,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    if (isOwn) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.dustyRose.withValues(
                                            alpha: 0.14,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Text(
                                          'You',
                                          style: AppTextStyles.caption.copyWith(
                                            color: AppColors.dustyRose,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (isOwn)
                            IconButton(
                              tooltip: 'Delete mood entry',
                              onPressed: widget.onDelete,
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                color: AppColors.error,
                                size: 21,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Full local date and time
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.inputFillOf(context),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppColors.dividerOf(context),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.schedule_rounded,
                              size: 17,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                entry.formattedFullDateTime(),
                                style: AppTextStyles.bodyMedium.copyWith(
                                  fontSize: 13,
                                  color: AppColors.textPrimaryOf(context),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Optional note
                      if (entry.note.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.inputFillOf(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          child: Text(
                            entry.note,
                            style: AppTextStyles.bodyMedium.copyWith(
                              color: AppColors.textPrimaryOf(context),
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: 18),
                      Divider(height: 1, color: AppColors.dividerOf(context)),
                      const SizedBox(height: 14),

                      // ── Balasan / Komentar Header ────────────────────────
                      Row(
                        children: [
                          Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 16,
                            color: AppColors.accentOf(context),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Balasan & Komentar',
                            style: AppTextStyles.labelLarge.copyWith(
                              fontSize: 14,
                              color: AppColors.textPrimaryOf(context),
                            ),
                          ),
                          const SizedBox(width: 8),
                          responsesAsync.maybeWhen(
                            data: (items) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.accentOf(
                                  context,
                                ).withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${items.length}',
                                style: AppTextStyles.caption.copyWith(
                                  color: AppColors.accentOf(context),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            orElse: () => const SizedBox.shrink(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // ── Replies List ─────────────────────────────────────
                      responsesAsync.when(
                        loading: () => const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.dustyRose,
                              ),
                            ),
                          ),
                        ),
                        error: (_, _) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Gagal memuat balasan.',
                            style: AppTextStyles.bodySmall.copyWith(
                              color: AppColors.error,
                            ),
                          ),
                        ),
                        data: (responses) {
                          if (responses.isEmpty) {
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 16,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.inputFillOf(context),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                'Belum ada balasan. Tulis komentar di bawah biar bisa ngobrol langsung di mood ini.',
                                style: AppTextStyles.bodySmall.copyWith(
                                  color: AppColors.textSecondary,
                                  height: 1.4,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            );
                          }

                          return Column(
                            children: responses.map((resp) {
                              final ownReply = resp.isOwnedBy(currentUid);
                              final replyAuthor = resp.resolvedAuthorName(
                                currentUid: currentUid,
                              );
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    10,
                                    10,
                                    10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: ownReply
                                        ? AppColors.accentOf(
                                            context,
                                          ).withValues(alpha: 0.1)
                                        : AppColors.inputFillOf(context),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: ownReply
                                          ? AppColors.accentOf(
                                              context,
                                            ).withValues(alpha: 0.25)
                                          : AppColors.dividerOf(context),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    replyAuthor,
                                                    style: AppTextStyles
                                                        .labelSmall
                                                        .copyWith(
                                                          fontSize: 12.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color:
                                                              AppColors.textPrimaryOf(
                                                                context,
                                                              ),
                                                        ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  resp.formattedTime(),
                                                  style: AppTextStyles.caption
                                                      .copyWith(
                                                        fontSize: 11,
                                                        color: AppColors
                                                            .textSecondary,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (ownReply)
                                            InkWell(
                                              onTap: () => _deleteReply(resp),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              child: const Padding(
                                                padding: EdgeInsets.all(4),
                                                child: Icon(
                                                  Icons.close_rounded,
                                                  size: 16,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        resp.message,
                                        style: AppTextStyles.bodyMedium
                                            .copyWith(
                                              fontSize: 13.5,
                                              color: AppColors.textPrimaryOf(
                                                context,
                                              ),
                                              height: 1.4,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // ── Sticky Reply / Comment Input Bar ─────────────────────────
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context),
                  border: Border(
                    top: BorderSide(color: AppColors.dividerOf(context)),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _replyController,
                        focusNode: _replyFocusNode,
                        maxLength: Validators.moodReplyMaxLength,
                        minLines: 1,
                        maxLines: 3,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _submitReply(),
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: 'Tulis balasan / komentar...',
                          hintStyle: AppTextStyles.bodyMedium.copyWith(
                            color: AppColors.textHint,
                            fontSize: 14,
                          ),
                          filled: true,
                          fillColor: AppColors.inputFillOf(context),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(
                              color: AppColors.accentOf(context),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: ElevatedButton(
                        onPressed: _sending ? null : _submitReply,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.dustyRose,
                          foregroundColor: AppColors.white,
                          padding: EdgeInsets.zero,
                          shape: const CircleBorder(),
                          elevation: 0,
                        ),
                        child: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppColors.white,
                                ),
                              )
                            : const Icon(Icons.send_rounded, size: 19),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

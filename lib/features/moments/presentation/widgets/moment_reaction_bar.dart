import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../../pairing/providers/pairing_providers.dart';
import '../../data/moments_service.dart';
import '../../providers/moments_providers.dart';

/// Reusable, real-time functional reaction bar for Moment cards, Moment Detail,
/// and Full Screen Moment viewer.
///
/// Backed by a single Firestore subcollection:
/// `pairs/{pairId}/moments/{momentId}/reactions/{uid}`
class MomentReactionBar extends ConsumerStatefulWidget {
  const MomentReactionBar({
    super.key,
    required this.pairId,
    required this.momentId,
    this.darkSurface = false,
    this.trailing,
  });

  final String pairId;
  final String momentId;
  final bool darkSurface;
  final Widget? trailing;

  @override
  ConsumerState<MomentReactionBar> createState() => _MomentReactionBarState();
}

class _MomentReactionBarState extends ConsumerState<MomentReactionBar> {
  String? _optimisticEmoji;
  bool _pending = false;

  Future<void> _onTapOption(
    MomentReactionOption option,
    String? serverMyEmoji,
  ) async {
    if (_pending) return;
    HapticFeedback.selectionClick();

    final isRemoving = serverMyEmoji == option.emoji;
    setState(() {
      _pending = true;
      _optimisticEmoji = isRemoving ? '' : option.emoji;
    });

    try {
      final userData = ref
          .read(currentUserDocumentProvider)
          .valueOrNull
          ?.data();
      final displayName = userData?['displayName'] as String?;
      await ref
          .read(momentsServiceProvider)
          .toggleReaction(
            pairId: widget.pairId,
            momentId: widget.momentId,
            option: option,
            displayName: displayName,
          );
    } catch (_) {
      // Rollback optimistic UI on backend failure
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not update reaction. Please try again.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _pending = false;
          _optimisticEmoji = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.read(momentsServiceProvider);
    final currentUid = service.uidOrNull;

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: service.reactionsStream(
        pairId: widget.pairId,
        momentId: widget.momentId,
      ),
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        String? serverMyEmoji;
        final counts = <String, int>{};

        for (final doc in docs) {
          final data = doc.data();
          final emoji = data['emoji'] as String?;
          if (emoji == null || emoji.isEmpty) continue;
          counts[emoji] = (counts[emoji] ?? 0) + 1;
          if (doc.id == currentUid || data['uid'] == currentUid) {
            serverMyEmoji = emoji;
          }
        }

        final activeEmoji = _optimisticEmoji != null
            ? (_optimisticEmoji!.isEmpty ? null : _optimisticEmoji)
            : serverMyEmoji;

        return Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: MomentReactionOption.all.map((opt) {
                  final isSelected = activeEmoji == opt.emoji;
                  int count = counts[opt.emoji] ?? 0;
                  if (_optimisticEmoji != null) {
                    if (serverMyEmoji == opt.emoji &&
                        activeEmoji != opt.emoji) {
                      count = (count - 1).clamp(0, 99);
                    } else if (serverMyEmoji != opt.emoji &&
                        activeEmoji == opt.emoji) {
                      count += 1;
                    }
                  }

                  final bgColor = isSelected
                      ? AppColors.dustyRose.withValues(
                          alpha: widget.darkSurface ? 0.32 : 0.18,
                        )
                      : (widget.darkSurface
                            ? Colors.white.withValues(alpha: 0.10)
                            : AppColors.softIvory);
                  final borderColor = isSelected
                      ? AppColors.dustyRose
                      : (widget.darkSurface
                            ? Colors.white.withValues(alpha: 0.18)
                            : AppColors.divider);
                  final countColor = isSelected
                      ? (widget.darkSurface
                            ? Colors.white
                            : AppColors.dustyRose)
                      : (widget.darkSurface
                            ? Colors.white70
                            : AppColors.textSecondary);

                  return Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () => _onTapOption(opt, serverMyEmoji),
                      borderRadius: BorderRadius.circular(20),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: bgColor,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: borderColor,
                            width: isSelected ? 1.3 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              opt.emoji,
                              style: const TextStyle(fontSize: 15, height: 1.1),
                            ),
                            if (count > 0) ...[
                              const SizedBox(width: 4),
                              Text(
                                '$count',
                                style: AppTextStyles.labelSmall.copyWith(
                                  fontSize: 12,
                                  color: countColor,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: 8),
              widget.trailing!,
            ],
          ],
        );
      },
    );
  }
}

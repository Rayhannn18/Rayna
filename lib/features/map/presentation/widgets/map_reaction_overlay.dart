import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../services/map_reaction_service.dart';

/// A single active floating reaction being animated across the map overlay.
class FloatingMapReaction {
  const FloatingMapReaction({
    required this.keyId,
    required this.emoji,
    required this.senderLabel,
    required this.isFromMe,
    required this.horizontalOffset,
  });

  final String keyId;
  final String emoji;
  final String senderLabel;
  final bool isFromMe;
  final double horizontalOffset;
}

/// Non-intrusive floating animation overlay for real-time Map Reactions.
/// Wrapped in [IgnorePointer] so it never blocks map panning or speed badges.
class MapReactionOverlay extends StatelessWidget {
  const MapReactionOverlay({
    super.key,
    required this.reactions,
    required this.onReactionCompleted,
  });

  final List<FloatingMapReaction> reactions;
  final ValueChanged<String> onReactionCompleted;

  @override
  Widget build(BuildContext context) {
    if (reactions.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: reactions.map((reaction) {
          return _FloatingReactionBubble(
            key: ValueKey(reaction.keyId),
            reaction: reaction,
            onCompleted: () => onReactionCompleted(reaction.keyId),
          );
        }).toList(),
      ),
    );
  }
}

class _FloatingReactionBubble extends StatefulWidget {
  const _FloatingReactionBubble({
    super.key,
    required this.reaction,
    required this.onCompleted,
  });

  final FloatingMapReaction reaction;
  final VoidCallback onCompleted;

  @override
  State<_FloatingReactionBubble> createState() =>
      _FloatingReactionBubbleState();
}

class _FloatingReactionBubbleState extends State<_FloatingReactionBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 2400),
        )..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            widget.onCompleted();
          }
        });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        // Rise smoothly ~210px upward
        final dy = -210.0 * Curves.easeOutCubic.transform(t);
        // Gentle sine sway
        final sway = math.sin(t * math.pi * 2.5) * 14.0;
        // Pop in quickly, fade out smoothly near the end
        final opacity = t < 0.14
            ? (t / 0.14)
            : (t > 0.72 ? (1.0 - (t - 0.72) / 0.28) : 1.0);
        final scale = t < 0.18
            ? (0.65 + 0.45 * Curves.easeOutBack.transform(t / 0.18))
            : (1.1 - 0.1 * ((t - 0.18) / 0.82));

        return Positioned(
          left: 0,
          right: 0,
          bottom: 240,
          child: Transform.translate(
            offset: Offset(widget.reaction.horizontalOffset + sway, dy),
            child: Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: scale.clamp(0.5, 1.25),
                child: child,
              ),
            ),
          ),
        );
      },
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.94),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.dustyRose.withValues(alpha: 0.25),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
                border: Border.all(
                  color: widget.reaction.isFromMe
                      ? AppColors.charcoal.withValues(alpha: 0.18)
                      : AppColors.dustyRose.withValues(alpha: 0.45),
                  width: 1.5,
                ),
              ),
              child: Text(
                widget.reaction.emoji,
                style: const TextStyle(fontSize: 30, height: 1.05),
              ),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.charcoal.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                widget.reaction.senderLabel,
                style: AppTextStyles.labelSmall.copyWith(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Driving-safe 1-tap emoji tray with all 12 Rayna map reactions.
class MapReactionPickerBar extends StatelessWidget {
  const MapReactionPickerBar({
    super.key,
    required this.onSelectEmoji,
    required this.onClose,
  });

  final ValueChanged<String> onSelectEmoji;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context).withValues(alpha: 0.96),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppColors.accentOf(context).withValues(alpha: 0.25),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 4),
              Text(
                'Kirim Reaksi Cepat',
                style: AppTextStyles.labelSmall.copyWith(
                  color: AppColors.textPrimaryOf(context),
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: onClose,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: AppColors.textSecondaryOf(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: MapReactionEmojis.all.map((emoji) {
              return Material(
                color: AppColors.inputFillOf(context),
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    HapticFeedback.lightImpact();
                    onSelectEmoji(emoji);
                  },
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: Center(
                      child: Text(emoji, style: const TextStyle(fontSize: 24)),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

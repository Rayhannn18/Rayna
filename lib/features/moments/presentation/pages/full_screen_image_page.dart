import 'dart:convert';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../widgets/moment_reaction_bar.dart';

/// Dedicated full-screen Moment photo viewer with pinch-to-zoom and consistent
/// live reactions.
///
/// Always pushed on top of the caller (`MomentsPage` or `MomentDetailPage`)
/// via `Navigator.push`, so Android hardware Back, swipe gesture Back, and the
/// AppBar Back button ALWAYS return directly to the exact origin screen with
/// scroll position and state preserved.
class FullScreenImagePage extends StatelessWidget {
  const FullScreenImagePage({
    super.key,
    required this.imageUrl,
    required this.pairId,
    required this.momentId,
    required this.senderName,
    this.caption = '',
    this.timeLabel = '',
  });

  final String imageUrl;
  final String pairId;
  final String momentId;
  final String senderName;
  final String caption;
  final String timeLabel;

  static Future<void> open(
    BuildContext context, {
    required String imageUrl,
    required String pairId,
    required String momentId,
    required String senderName,
    String caption = '',
    String timeLabel = '',
  }) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => FullScreenImagePage(
          imageUrl: imageUrl,
          pairId: pairId,
          momentId: momentId,
          senderName: senderName,
          caption: caption,
          timeLabel: timeLabel,
        ),
      ),
    );
  }

  Widget _buildImage() {
    if (imageUrl.startsWith('data:image')) {
      try {
        final raw = imageUrl.contains(',')
            ? imageUrl.split(',').last
            : imageUrl;
        return Image.memory(
          base64Decode(raw),
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => const Icon(
            Icons.broken_image_rounded,
            color: Colors.white54,
            size: 56,
          ),
        );
      } catch (_) {
        return const Icon(
          Icons.broken_image_rounded,
          color: Colors.white54,
          size: 56,
        );
      }
    }

    return Image.network(
      imageUrl,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      loadingBuilder: (context, child, progress) {
        if (progress == null) return child;
        return const Center(
          child: CircularProgressIndicator(color: AppColors.dustyRose),
        );
      },
      errorBuilder: (_, _, _) => const Icon(
        Icons.broken_image_rounded,
        color: Colors.white54,
        size: 56,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: 'Back',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              senderName,
              style: AppTextStyles.labelLarge.copyWith(
                color: Colors.white,
                fontSize: 15,
              ),
            ),
            if (timeLabel.isNotEmpty)
              Text(
                timeLabel,
                style: AppTextStyles.caption.copyWith(color: Colors.white60),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 4.0,
              child: Center(child: _buildImage()),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
            color: Colors.black87,
            child: SafeArea(
              top: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (caption.isNotEmpty) ...[
                    Text(
                      caption,
                      style: AppTextStyles.bodyMedium.copyWith(
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  MomentReactionBar(
                    pairId: pairId,
                    momentId: momentId,
                    darkSurface: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

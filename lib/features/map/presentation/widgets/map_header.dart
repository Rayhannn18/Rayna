import 'dart:ui';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../services/location_service.dart';

/// Floating top bar on the map showing partner connectivity, real-time location
/// status (`Live`, `Updating Location`, `Location Paused`, `Offline`), and an
/// interactive Start/Stop Sharing toggle.
class MapHeaderBar extends StatelessWidget {
  const MapHeaderBar({
    super.key,
    required this.paired,
    this.partnerName,
    this.isSharingLocation = false,
    this.isPartnerSharing = false,
    this.myStatus = LiveLocationStatus.updating,
    this.partnerStatus = LiveLocationStatus.offline,
    this.onToggleSharing,
  });

  final bool paired;
  final String? partnerName;
  final bool isSharingLocation;
  final bool isPartnerSharing;
  final LiveLocationStatus myStatus;
  final LiveLocationStatus partnerStatus;
  final VoidCallback? onToggleSharing;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final textPrimary = AppColors.textPrimaryOf(context);
    final textSecondary = AppColors.textSecondaryOf(context);
    final subtitle = paired
        ? (partnerStatus == LiveLocationStatus.live
              ? '${partnerName ?? 'Partner'} • Live'
              : (partnerStatus == LiveLocationStatus.paused
                    ? '${partnerName ?? 'Partner'} • Location Paused'
                    : '${partnerName ?? 'Partner'} • Offline'))
        : 'Connect with your partner to share';

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.charcoal.withValues(alpha: 0.12),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.darkCard.withValues(alpha: 0.90)
                  : AppColors.white.withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: isDark
                    ? AppColors.white.withValues(alpha: 0.12)
                    : AppColors.white.withValues(alpha: 0.95),
              ),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: AppColors.dustyRose.withValues(alpha: 0.16),
                  child: Icon(
                    paired
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: AppColors.dustyRose,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 11),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              paired
                                  ? (partnerName != null
                                        ? 'With $partnerName'
                                        : 'Couple Space')
                                  : 'Rayna Live Location',
                              style: AppTextStyles.labelLarge.copyWith(
                                fontWeight: FontWeight.w700,
                                color: textPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          _buildLiveIndicator(),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: AppTextStyles.bodySmall.copyWith(
                          fontSize: 11,
                          color: textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),

                // Interactive Sharing / Paused Status Pill
                InkWell(
                  onTap: onToggleSharing,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _statusBackgroundColor(myStatus),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _statusColor(myStatus).withValues(alpha: 0.25),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _statusIcon(myStatus),
                          size: 13,
                          color: _statusColor(myStatus),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          myStatus.label,
                          style: AppTextStyles.bodySmall.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _statusColor(myStatus),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _statusColor(LiveLocationStatus status) {
    switch (status) {
      case LiveLocationStatus.live:
        return AppColors.success;
      case LiveLocationStatus.updating:
        return AppColors.dustyRose;
      case LiveLocationStatus.paused:
      case LiveLocationStatus.offline:
        return AppColors.textSecondary;
    }
  }

  Color _statusBackgroundColor(LiveLocationStatus status) {
    switch (status) {
      case LiveLocationStatus.live:
        return AppColors.success.withValues(alpha: 0.14);
      case LiveLocationStatus.updating:
        return AppColors.dustyRose.withValues(alpha: 0.14);
      case LiveLocationStatus.paused:
      case LiveLocationStatus.offline:
        return AppColors.warmGray.withValues(alpha: 0.45);
    }
  }

  IconData _statusIcon(LiveLocationStatus status) {
    switch (status) {
      case LiveLocationStatus.live:
        return Icons.my_location_rounded;
      case LiveLocationStatus.updating:
        return Icons.gps_fixed_rounded;
      case LiveLocationStatus.paused:
        return Icons.pause_circle_outline_rounded;
      case LiveLocationStatus.offline:
        return Icons.location_off_rounded;
    }
  }

  Widget _buildLiveIndicator() {
    final color = paired && partnerStatus == LiveLocationStatus.live
        ? AppColors.success
        : (isSharingLocation ? AppColors.dustyRose : AppColors.textSecondary);
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

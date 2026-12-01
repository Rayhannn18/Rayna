import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_styles.dart';
import 'app_update_service.dart';

/// Displays a Rayna-styled in-app update popup with live download progress and
/// automatic Android installer launch.
Future<void> showAppUpdateDialog({
  required BuildContext context,
  required AppUpdateInfo info,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _AppUpdateDialog(info: info),
  );
}

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({required this.info});

  final AppUpdateInfo info;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _downloading = false;
  double _progress = 0.0;

  Future<void> _startUpdate() async {
    if (_downloading) return;
    setState(() {
      _downloading = true;
      _progress = 0.0;
    });

    await AppUpdateService.downloadAndInstall(
      downloadUrl: widget.info.downloadUrl,
      onProgress: (value) {
        if (mounted) {
          setState(() => _progress = value);
        }
      },
    );

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final percent = (_progress * 100).round();

    return PopScope(
      canPop: !_downloading,
      child: Dialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppColors.dustyRose.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.system_update_rounded,
                  color: AppColors.dustyRose,
                  size: 28,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Update Rayna Tersedia ✨',
                style: AppTextStyles.h3.copyWith(fontSize: 19),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.softSage,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'v${widget.info.currentVersion}  →  v${widget.info.latestVersion}',
                  style: AppTextStyles.labelSmall.copyWith(
                    color: const Color(0xFF3E7B57),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 140),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.softIvory,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.divider),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    widget.info.releaseNotes,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.charcoal,
                      height: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              if (_downloading) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: _progress > 0 ? _progress : null,
                    minHeight: 8,
                    backgroundColor: AppColors.warmGray,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      AppColors.dustyRose,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _progress > 0
                      ? 'Mengunduh Rayna v${widget.info.latestVersion}... $percent%'
                      : 'Menyiapkan unduhan...',
                  style: AppTextStyles.bodySmall.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
              ] else ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _startUpdate,
                    icon: const Icon(Icons.download_rounded, size: 19),
                    label: const Text('Update Sekarang'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.dustyRose,
                      foregroundColor: AppColors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                  ),
                  child: const Text('Nanti Saja'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

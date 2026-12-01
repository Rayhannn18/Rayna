import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';

/// User choice returned by [LocationPermissionSheet].
enum LocationPermissionSheetAction { requestPermission, openSettings, dismiss }

/// Rayna-styled modal sheet explaining why "Allow all the time" location access
/// is needed for background real-time sharing with your partner.
class LocationPermissionSheet extends StatelessWidget {
  const LocationPermissionSheet({
    super.key,
    required this.requiresSettings,
    this.isLocationServiceDisabled = false,
  });

  /// True when Android requires the user to choose "Allow all the time"
  /// directly in App Settings (Android 11+ or permanently denied).
  final bool requiresSettings;

  /// True when device GPS / Location Services are turned off globally.
  final bool isLocationServiceDisabled;

  static Future<LocationPermissionSheetAction> show(
    BuildContext context, {
    required bool requiresSettings,
    bool isLocationServiceDisabled = false,
  }) async {
    final result = await showModalBottomSheet<LocationPermissionSheetAction>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LocationPermissionSheet(
        requiresSettings: requiresSettings,
        isLocationServiceDisabled: isLocationServiceDisabled,
      ),
    );
    return result ?? LocationPermissionSheetAction.dismiss;
  }

  @override
  Widget build(BuildContext context) {
    final title = isLocationServiceDisabled
        ? 'Aktifkan GPS perangkatmu'
        : 'Aktifkan akses lokasi sepanjang waktu';

    final description = isLocationServiceDisabled
        ? 'Layanan lokasi (GPS) di perangkatmu sedang mati. Nyalakan GPS agar Rayna bisa menampilkan dan membagikan lokasimu secara real-time.'
        : 'Agar pasanganmu tetap bisa melihat pergerakan lokasimu ketika layar HP terkunci atau Rayna berjalan di background, aktifkan izin Allow all the time pada pengaturan lokasi aplikasi.';

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Center(
              child: Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: AppColors.dustyRose.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isLocationServiceDisabled
                      ? Icons.location_off_rounded
                      : Icons.share_location_rounded,
                  color: AppColors.dustyRose,
                  size: 30,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(title, style: AppTextStyles.h3, textAlign: TextAlign.center),
            const SizedBox(height: 10),
            Text(
              description,
              style: AppTextStyles.bodyMedium.copyWith(
                color: AppColors.textSecondary,
                height: 1.45,
              ),
              textAlign: TextAlign.center,
            ),
            if (!isLocationServiceDisabled && requiresSettings) ...[
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.inputFillOf(context),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.dividerOf(context)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StepRow(
                      step: '1',
                      text: 'Ketuk tombol "Buka Pengaturan" di bawah.',
                    ),
                    const SizedBox(height: 8),
                    _StepRow(
                      step: '2',
                      text:
                          'Pilih menu Izin (Permissions) → Lokasi (Location).',
                    ),
                    const SizedBox(height: 8),
                    _StepRow(
                      step: '3',
                      text:
                          'Pilih "Izinkan sepanjang waktu" (Allow all the time).',
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 22),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.of(context).pop(
                  requiresSettings || isLocationServiceDisabled
                      ? LocationPermissionSheetAction.openSettings
                      : LocationPermissionSheetAction.requestPermission,
                );
              },
              icon: Icon(
                requiresSettings || isLocationServiceDisabled
                    ? Icons.settings_rounded
                    : Icons.my_location_rounded,
                size: 18,
              ),
              label: Text(
                requiresSettings || isLocationServiceDisabled
                    ? 'Buka Pengaturan'
                    : 'Aktifkan Izin Lokasi',
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.dustyRose,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(
                context,
              ).pop(LocationPermissionSheetAction.dismiss),
              child: Text(
                'Nanti Saja',
                style: AppTextStyles.labelLarge.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step, required this.text});

  final String step;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.dustyRose.withValues(alpha: 0.16),
            shape: BoxShape.circle,
          ),
          child: Text(
            step,
            style: AppTextStyles.labelSmall.copyWith(
              color: AppColors.dustyRose,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: AppTextStyles.bodySmall.copyWith(
              color: AppColors.textPrimaryOf(context),
              height: 1.35,
            ),
          ),
        ),
      ],
    );
  }
}

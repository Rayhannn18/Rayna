import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../../../core/theme/theme_provider.dart';
import '../../../../core/update/app_update_dialog.dart';
import '../../../../core/update/app_update_service.dart';
import '../../../../features/auth/providers/auth_providers.dart';
import '../../../../core/notifications/notification_providers.dart';
import '../../../map/services/background_location_bridge.dart';
import '../../../pairing/data/pairing_service.dart';
import '../../../pairing/providers/pairing_providers.dart';
import '../../../../shared/widgets/user_avatar.dart';

class ProfilePage extends ConsumerWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = FirebaseAuth.instance.currentUser;
    final data =
        ref.watch(currentUserDocumentProvider).valueOrNull?.data() ??
        <String, dynamic>{};
    final paired = (data['activePairId'] as String?)?.isNotEmpty == true;
    final displayName =
        data['displayName'] as String? ?? user?.displayName ?? 'Rayna user';
    final username = data['username'] as String? ?? '';
    final bio = data['bio'] as String? ?? '';

    return PopScope(
      canPop: context.canPop(),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          context.go(AppRoutes.home);
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          leading: IconButton(
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go(AppRoutes.home);
              }
            },
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Back',
          ),
          title: Text('My Profile', style: AppTextStyles.h3),
          centerTitle: true,
          actions: [
            IconButton(
              onPressed: () => context.push(AppRoutes.editProfile),
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit Profile',
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          children: [
            // ── User Header ─────────────────────────────────────────────────
            Center(
              child: GestureDetector(
                onTap: () => context.push(AppRoutes.editProfile),
                child: UserAvatar(
                  photoUrl: data['photoURL'] as String? ?? user?.photoURL,
                  name: displayName,
                  radius: 46,
                  borderWidth: 2.5,
                  borderColor: AppColors.dustyRose.withValues(alpha: 0.35),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Center(
              child: Text(
                displayName,
                style: AppTextStyles.h2.copyWith(fontSize: 22),
              ),
            ),
            if (username.isNotEmpty) ...[
              const SizedBox(height: 2),
              Center(
                child: Text(
                  '@$username',
                  style: AppTextStyles.bodyMedium.copyWith(
                    color: AppColors.dustyRose,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (bio.isNotEmpty) ...[
              const SizedBox(height: 10),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    bio,
                    style: AppTextStyles.bodySmall.copyWith(
                      color: AppColors.textSecondary,
                      fontStyle: FontStyle.italic,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),

            // ── Quick Edit Action Button ────────────────────────────────────
            OutlinedButton.icon(
              onPressed: () => context.push(AppRoutes.editProfile),
              icon: const Icon(Icons.edit_note_rounded, size: 20),
              label: const Text('Edit Profile & Bio'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                side: BorderSide(color: AppColors.dividerOf(context)),
              ),
            ),
            const SizedBox(height: 24),

            // ── Information & Settings Card ─────────────────────────────────
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: AppColors.dividerOf(context)),
              ),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(
                      Icons.email_outlined,
                      color: AppColors.dustyRose,
                    ),
                    title: const Text('Email Address'),
                    subtitle: Text(user?.email ?? 'Unavailable'),
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: Icon(
                      paired
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: paired
                          ? AppColors.dustyRose
                          : AppColors.textSecondary,
                    ),
                    title: const Text('Couple Space Status'),
                    subtitle: Text(
                      paired ? 'Connected with partner' : 'Not yet connected',
                    ),
                    trailing: !paired
                        ? TextButton(
                            onPressed: () => context.push(AppRoutes.pairing),
                            child: const Text('Find Partner'),
                          )
                        : null,
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: Icon(
                      ref.watch(themeModeProvider) == ThemeMode.dark
                          ? Icons.dark_mode_rounded
                          : (ref.watch(themeModeProvider) == ThemeMode.system
                                ? Icons.brightness_auto_rounded
                                : Icons.light_mode_rounded),
                      color: AppColors.accentOf(context),
                    ),
                    title: const Text('Tema Aplikasi'),
                    subtitle: Text(
                      ThemeModeNotifier.labelFor(ref.watch(themeModeProvider)),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textSecondary,
                    ),
                    onTap: () => _showThemePicker(context, ref),
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: const Icon(
                      Icons.notifications_outlined,
                      color: AppColors.dustyRose,
                    ),
                    title: const Text('Notification Settings'),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textSecondary,
                    ),
                    onTap: () => context.push(AppRoutes.notificationSettings),
                  ),
                  const Divider(height: 1, indent: 56),
                  ListTile(
                    leading: const Icon(
                      Icons.system_update_rounded,
                      color: AppColors.dustyRose,
                    ),
                    title: const Text('Check for Updates'),
                    subtitle: const Text('Cek versi terbaru Rayna'),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textSecondary,
                    ),
                    onTap: () => _checkForUpdates(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Danger / Disconnect Zone ────────────────────────────────────
            if (paired) ...[
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                  side: BorderSide(
                    color: AppColors.error.withValues(alpha: 0.3),
                  ),
                ),
                child: ListTile(
                  leading: const Icon(
                    Icons.link_off_rounded,
                    color: AppColors.error,
                  ),
                  title: const Text(
                    'Disconnect from Partner',
                    style: TextStyle(color: AppColors.error),
                  ),
                  subtitle: const Text('Leave current couple space'),
                  onTap: () => _leave(context, ref),
                ),
              ),
              const SizedBox(height: 16),
            ],

            // ── Sign Out Button ─────────────────────────────────────────────
            ElevatedButton.icon(
              onPressed: () async {
                final shouldLogout = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    title: const Text('Sign Out'),
                    content: const Text(
                      'Are you sure you want to sign out from Rayna?',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('Cancel'),
                      ),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(c, true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.dustyRose,
                        ),
                        child: const Text('Sign Out'),
                      ),
                    ],
                  ),
                );

                if (shouldLogout == true && context.mounted) {
                  await BackgroundLocationBridge.stop();
                  await ref
                      .read(notificationServiceProvider)
                      .unregisterDevice();
                  await ref.read(authServiceProvider).signOut();
                  if (context.mounted) context.go(AppRoutes.onboarding);
                }
              },
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Sign Out'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.warmGray.withValues(alpha: 0.4),
                foregroundColor: AppColors.textPrimaryOf(context),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Future<void> _checkForUpdates(BuildContext context) async {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Mengecek pembaruan Rayna...'),
          duration: Duration(seconds: 2),
        ),
      );

    final info = await AppUpdateService.checkForUpdate();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();

    if (info != null) {
      await showAppUpdateDialog(context: context, info: info);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Rayna sudah menggunakan versi terbaru ✨'),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  Future<void> _leave(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Leave Partner?'),
        content: const Text(
          'This disconnects your shared private space. Shared moments and history will no longer be accessible together.',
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
              foregroundColor: AppColors.white,
            ),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;
    try {
      await ref
          .read(pairingServiceProvider)
          .leavePair()
          .timeout(const Duration(seconds: 12));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Disconnected from partner space.'),
            backgroundColor: AppColors.info,
          ),
        );
      }
    } on PairingException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: AppColors.error),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not disconnect right now. Please try again.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  Future<void> _showThemePicker(BuildContext context, WidgetRef ref) async {
    final current = ref.read(themeModeProvider);
    final accent = AppColors.accentOf(context);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.cardOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.dividerOf(ctx),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Pilih Tema Aplikasi',
                  style: AppTextStyles.h3.copyWith(
                    color: AppColors.textPrimaryOf(ctx),
                  ),
                ),
                const SizedBox(height: 10),
                for (final option in const [
                  (ThemeMode.light, Icons.light_mode_rounded, 'Mode Terang'),
                  (ThemeMode.dark, Icons.dark_mode_rounded, 'Mode Gelap'),
                  (
                    ThemeMode.system,
                    Icons.brightness_auto_rounded,
                    'Ikuti Sistem HP',
                  ),
                ])
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                    leading: Icon(
                      option.$2,
                      color: current == option.$1
                          ? accent
                          : AppColors.textSecondaryOf(ctx),
                    ),
                    title: Text(
                      option.$3,
                      style: AppTextStyles.labelLarge.copyWith(
                        color: AppColors.textPrimaryOf(ctx),
                        fontWeight: current == option.$1
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                    trailing: current == option.$1
                        ? Icon(Icons.check_circle_rounded, color: accent)
                        : null,
                    onTap: () {
                      ref
                          .read(themeModeProvider.notifier)
                          .setThemeMode(option.$1);
                      Navigator.of(ctx).pop();
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

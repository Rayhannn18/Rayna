import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/notifications/notification_providers.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/theme_provider.dart';
import '../../../../core/update/app_update_dialog.dart';
import '../../../../core/update/app_update_service.dart';
import '../../../../core/widgets/home_widget_bridge.dart';
import '../../../../shared/widgets/glass_bottom_nav_bar.dart';
import '../../../auth/providers/auth_providers.dart';
import '../../../map/providers/map_providers.dart';
import '../../../map/services/background_location_bridge.dart';
import '../../../map/services/location_service.dart';
import '../../../moments/data/moments_service.dart';
import '../../../moments/providers/moments_providers.dart';
import '../../../pairing/providers/pairing_providers.dart';

/// Main application shell that hosts the 4 primary tabs with a shared
/// floating [GlassBottomNavBar].
///
/// Also performs a lightweight initial battery sync whenever the user has an
/// active pair so the partner sees live battery percentage even before opening
/// the Map tab.
class MainShellScaffold extends ConsumerStatefulWidget {
  const MainShellScaffold({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<MainShellScaffold> createState() => _MainShellScaffoldState();
}

class _MainShellScaffoldState extends ConsumerState<MainShellScaffold> {
  static bool _hasCheckedUpdateThisSession = false;
  String? _lastSyncedPairId;
  Timer? _locationHeartbeatTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      HomeWidgetBridge.initializeRouteListener(_handleWidgetRoute);
      _flushPendingWidgetReaction();
      if (!_hasCheckedUpdateThisSession) {
        _hasCheckedUpdateThisSession = true;
        _checkAppUpdate();
      }
    });
  }

  Future<void> _flushPendingWidgetReaction() async {
    final pending = await HomeWidgetBridge.consumePendingWidgetReaction();
    if (pending == null || !mounted) return;
    final pairId = (pending['pairId'] as String?)?.trim() ?? '';
    final momentId = (pending['momentId'] as String?)?.trim() ?? '';
    final emoji = (pending['emoji'] as String?)?.trim() ?? '';
    final label = (pending['label'] as String?)?.trim() ?? 'Love';
    final actionId = (pending['actionId'] as String?)?.trim() ?? 'react_love';
    if (pairId.isEmpty || momentId.isEmpty || emoji.isEmpty) return;

    try {
      final userData = ref
          .read(currentUserDocumentProvider)
          .valueOrNull
          ?.data();
      final displayName =
          (userData?['displayName'] as String?) ??
          ref.read(authServiceProvider).currentUser?.displayName ??
          'Partner';
      await ref
          .read(momentsServiceProvider)
          .toggleReaction(
            pairId: pairId,
            momentId: momentId,
            option: MomentReactionOption(
              emoji: emoji,
              label: label,
              actionId: actionId,
            ),
            displayName: displayName,
          );
    } catch (_) {}
  }

  void _handleWidgetRoute(String route) {
    if (!mounted) return;
    switch (route) {
      case AppRoutes.sendPhoto:
        context.go(AppRoutes.moments);
        Future.microtask(() {
          if (mounted) context.push(AppRoutes.sendPhoto);
        });
        break;
      case AppRoutes.moments:
        context.go(AppRoutes.moments);
        break;
      case AppRoutes.mood:
        context.go(AppRoutes.mood);
        break;
      default:
        break;
    }
  }

  @override
  void dispose() {
    _locationHeartbeatTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkAppUpdate() async {
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    final updateInfo = await AppUpdateService.checkForUpdate();
    if (updateInfo != null && mounted) {
      await showAppUpdateDialog(context: context, info: updateInfo);
    }
  }

  Future<void> _syncInitialBattery(String pairId) async {
    final uid = ref.read(authServiceProvider).currentUser?.uid;
    if (uid == null || uid.isEmpty || pairId.isEmpty) return;

    final batteryService = ref.read(batteryServiceProvider);
    final level = await batteryService.getBatteryLevel();
    final charging = await batteryService.isCharging();
    await batteryService.syncBatteryToFirestore(
      pairId: pairId,
      uid: uid,
      batteryLevel: level,
      isCharging: charging,
      isSharing: true,
      force: true,
    );
  }

  /// Syncs a silent location fix + periodic 60s heartbeat at the app shell
  /// level whenever location permission is already granted and sharing is on.
  /// Keeps the user's status Live even when stationary or before opening Maps.
  void _startGlobalLocationHeartbeat(String pairId) {
    _locationHeartbeatTimer?.cancel();
    _syncSilentLocationHeartbeat(pairId);
    _locationHeartbeatTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _syncSilentLocationHeartbeat(pairId),
    );
  }

  Future<void> _syncSilentLocationHeartbeat(String pairId) async {
    if (!mounted) return;
    if (!ref.read(isLocationSharingEnabledProvider)) return;
    final uid = ref.read(authServiceProvider).currentUser?.uid;
    if (uid == null || uid.isEmpty || pairId.isEmpty) return;

    final locationService = ref.read(locationServiceProvider);
    final permState = await locationService.checkDetailedPermission();
    if (permState != LocationPermissionState.grantedAlways &&
        permState != LocationPermissionState.grantedWhileInUse) {
      return;
    }

    // Ensure native Android background location receiver is registered
    BackgroundLocationBridge.startForPair(pairId);

    final position = await locationService.getCurrentPosition();
    if (position == null) return;

    await locationService.syncLocationToFirestore(
      pairId: pairId,
      uid: uid,
      position: position,
      isSharing: true,
      force: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(authStateProvider).valueOrNull?.uid;
    final userDoc = ref.watch(currentUserDocumentProvider);
    final userData = userDoc.valueOrNull?.data();
    final activePairId = userData?['activePairId'] as String?;
    final savedThemeMode = userData?['themeMode'] as String?;

    if (savedThemeMode != null && savedThemeMode.isNotEmpty) {
      Future.microtask(
        () => ref
            .read(themeModeProvider.notifier)
            .hydrateFromFirestore(savedThemeMode),
      );
    }

    if (uid != null && uid.isNotEmpty) {
      Future.microtask(
        () => ref
            .read(notificationServiceProvider)
            .syncRealtimeListeners(uid: uid, pairId: activePairId),
      );
    }

    if (activePairId != null &&
        activePairId.isNotEmpty &&
        activePairId != _lastSyncedPairId) {
      _lastSyncedPairId = activePairId;
      Future.microtask(() {
        _syncInitialBattery(activePairId);
        _startGlobalLocationHeartbeat(activePairId);
      });
    } else if (activePairId == null || activePairId.isEmpty) {
      _lastSyncedPairId = null;
      _locationHeartbeatTimer?.cancel();
      _locationHeartbeatTimer = null;
      BackgroundLocationBridge.stop();
    }

    final isOnHomeTab = widget.navigationShell.currentIndex == 0;

    return PopScope(
      canPop: isOnHomeTab,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !isOnHomeTab) {
          widget.navigationShell.goBranch(0);
        }
      },
      child: Scaffold(
        extendBody: true,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: widget.navigationShell,
        bottomNavigationBar: GlassBottomNavBar(
          currentIndex: widget.navigationShell.currentIndex,
          onTap: (index) {
            widget.navigationShell.goBranch(
              index,
              initialLocation: index == widget.navigationShell.currentIndex,
            );
          },
        ),
      ),
    );
  }
}

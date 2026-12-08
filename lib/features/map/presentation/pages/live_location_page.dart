import 'dart:async';
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../core/notifications/notification_preferences.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../../auth/providers/auth_providers.dart';
import '../../../pairing/providers/pairing_providers.dart';
import '../../providers/map_providers.dart';
import '../../services/background_location_bridge.dart';
import '../../services/location_service.dart';
import '../../services/speed_monitor_service.dart';
import '../../utils/marker_generator.dart';
import '../widgets/location_permission_sheet.dart';
import '../widgets/map_bottom_panel.dart';
import '../widgets/map_controls.dart';
import '../widgets/map_header.dart';

/// Full-screen interactive map page for Rayna Live Location.
class LiveLocationPage extends ConsumerStatefulWidget {
  const LiveLocationPage({super.key});

  @override
  ConsumerState<LiveLocationPage> createState() => _LiveLocationPageState();
}

class _LiveLocationPageState extends ConsumerState<LiveLocationPage>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  GoogleMapController? _mapController;
  StreamSubscription<Position>? _positionSubscription;
  StreamSubscription<BatteryState>? _batterySubscription;
  Timer? _batteryPeriodicTimer;

  // Initial fallback target (Indonesia)
  static const LatLng _initialPosition = LatLng(-6.2088, 106.8456);
  static const double _defaultZoom = 15.0;

  // Smooth 60 FPS avatar marker & driving halo animations
  late final AnimationController _userAnimController;
  late final AnimationController _partnerAnimController;
  late final AnimationController _pulseController;
  LatLng? _userAnimFrom;
  LatLng? _userAnimTo;
  LatLng? _currentLatLng;
  DateTime? _lastAcceptedFixTime;
  DateTime? _lastUserAnimTriggerTime;
  DateTime? _lastAutoFollowCameraTime;
  bool _isUserDriving = false;
  bool _isCameraAutoFollow = true;

  LatLng? _partnerAnimFrom;
  LatLng? _partnerAnimTo;
  LatLng? _animatedPartnerLatLng;
  LatLng? _lastSyncedPartnerTarget;
  DateTime? _lastPartnerAnimTriggerTime;
  bool _isPartnerDriving = false;

  // Marker icon caches (including speed badge label)
  BitmapDescriptor? _userMarkerIcon;
  BitmapDescriptor? _partnerMarkerIcon;
  String? _cachedUserKey;
  String? _cachedPartnerKey;

  bool _hasCenteredOnUser = false;
  LocationPermissionState _permissionState = LocationPermissionState.denied;
  bool _hasPromptedAlwaysThisSession = false;
  bool _awaitingSettingsReturn = false;

  // Device Battery Status
  int _myBatteryLevel = 100;
  bool _isMyCharging = false;

  // Movement Trails
  final List<LatLng> _myTrail = [];
  final List<LatLng> _partnerTrail = [];
  bool _isTrailVisible = true;

  // Speed Smoother & 80 km/h Speed Alert Monitor
  final SpeedSmoother _speedSmoother = SpeedSmoother();
  final SpeedMonitorService _speedMonitor = SpeedMonitorService();
  double? _mySmoothedSpeedKmh;

  // Sharing controls
  bool _isSharingLocation = true;
  final bool _isSharingBattery = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _userAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..addListener(_onUserAnimTick);

    _partnerAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..addListener(_onPartnerAnimTick);

    _pulseController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1800),
        )..addListener(() {
          if (mounted && (_isUserDriving || _isPartnerDriving)) {
            setState(() {});
          }
        });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initLocationTracking(promptAlwaysIfNeeded: true);
      _initBatteryTracking();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _userAnimController.dispose();
    _partnerAnimController.dispose();
    _pulseController.dispose();
    _positionSubscription?.cancel();
    _batterySubscription?.cancel();
    _batteryPeriodicTimer?.cancel();
    _mapController?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingSettingsReturn) {
      _awaitingSettingsReturn = false;
      _recheckPermissionAfterResume();
    }
  }

  void _syncPulseAnimation() {
    final shouldPulse = _isUserDriving || _isPartnerDriving;
    if (shouldPulse && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!shouldPulse && _pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  void _onUserAnimTick() {
    if (_userAnimFrom == null || _userAnimTo == null) return;
    // Continuous linear glide while driving prevents stop-start jerkiness
    final t = _isUserDriving
        ? _userAnimController.value
        : Curves.easeOutCubic.transform(_userAnimController.value);
    final lat =
        _userAnimFrom!.latitude +
        (_userAnimTo!.latitude - _userAnimFrom!.latitude) * t;
    final lng =
        _userAnimFrom!.longitude +
        (_userAnimTo!.longitude - _userAnimFrom!.longitude) * t;
    final nextPos = LatLng(lat, lng);
    if (mounted) {
      setState(() {
        _currentLatLng = nextPos;
      });
    }

    // Smoothly track user with camera while driving (unless user manually panned)
    if (_isCameraAutoFollow && _isUserDriving && _mapController != null) {
      final now = DateTime.now();
      if (_lastAutoFollowCameraTime == null ||
          now.difference(_lastAutoFollowCameraTime!).inMilliseconds >= 32) {
        _lastAutoFollowCameraTime = now;
        _mapController!.moveCamera(CameraUpdate.newLatLng(nextPos));
      }
    }
  }

  void _onPartnerAnimTick() {
    if (_partnerAnimFrom == null || _partnerAnimTo == null) return;
    final t = _isPartnerDriving
        ? _partnerAnimController.value
        : Curves.easeOutCubic.transform(_partnerAnimController.value);
    final lat =
        _partnerAnimFrom!.latitude +
        (_partnerAnimTo!.latitude - _partnerAnimFrom!.latitude) * t;
    final lng =
        _partnerAnimFrom!.longitude +
        (_partnerAnimTo!.longitude - _partnerAnimFrom!.longitude) * t;
    if (mounted) {
      setState(() {
        _animatedPartnerLatLng = LatLng(lat, lng);
      });
    }
  }

  void _animateUserMarkerTo(LatLng target, {required bool isDriving}) {
    final now = DateTime.now();
    _isUserDriving = isDriving;
    _syncPulseAnimation();

    if (_currentLatLng == null) {
      _lastUserAnimTriggerTime = now;
      setState(() => _currentLatLng = target);
      return;
    }

    // Adapt glide duration to actual GPS fix interval so movement stays continuous
    final elapsedMs = _lastUserAnimTriggerTime == null
        ? 1100
        : now.difference(_lastUserAnimTriggerTime!).inMilliseconds;
    _lastUserAnimTriggerTime = now;

    final durationMs = isDriving ? (elapsedMs + 120).clamp(950, 2200) : 700;
    _userAnimController.duration = Duration(milliseconds: durationMs);
    _userAnimFrom = _currentLatLng;
    _userAnimTo = target;
    _userAnimController.forward(from: 0.0);
  }

  void _animatePartnerMarkerTo(LatLng target, {required bool isDriving}) {
    _isPartnerDriving = isDriving;
    _syncPulseAnimation();

    if (_lastSyncedPartnerTarget != null &&
        (_lastSyncedPartnerTarget!.latitude - target.latitude).abs() < 1e-6 &&
        (_lastSyncedPartnerTarget!.longitude - target.longitude).abs() < 1e-6) {
      return;
    }
    final now = DateTime.now();
    _lastSyncedPartnerTarget = target;

    if (_animatedPartnerLatLng == null) {
      _lastPartnerAnimTriggerTime = now;
      _animatedPartnerLatLng = target;
      return;
    }

    final elapsedMs = _lastPartnerAnimTriggerTime == null
        ? 1900
        : now.difference(_lastPartnerAnimTriggerTime!).inMilliseconds;
    _lastPartnerAnimTriggerTime = now;

    final durationMs = isDriving ? (elapsedMs + 180).clamp(1100, 2600) : 800;
    _partnerAnimController.duration = Duration(milliseconds: durationMs);
    _partnerAnimFrom = _animatedPartnerLatLng;
    _partnerAnimTo = target;
    _partnerAnimController.forward(from: 0.0);
  }

  /// Re-verifies permission status automatically when returning from Android Settings.
  Future<void> _recheckPermissionAfterResume() async {
    final locationService = ref.read(locationServiceProvider);
    final state = await locationService.checkDetailedPermission();
    if (!mounted) return;
    setState(() => _permissionState = state);

    if (state == LocationPermissionState.grantedAlways ||
        state == LocationPermissionState.grantedWhileInUse) {
      if (_isSharingLocation) {
        await _startLocationStream();
      }
      if (state == LocationPermissionState.grantedAlways && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Izin lokasi sepanjang waktu aktif!'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    }
  }

  /// Initialize GPS location tracking with Allow-All-The-Time priority.
  Future<void> _initLocationTracking({
    bool promptAlwaysIfNeeded = false,
  }) async {
    final locationService = ref.read(locationServiceProvider);
    var state = await locationService.checkDetailedPermission();
    if (!mounted) return;
    setState(() => _permissionState = state);

    if (promptAlwaysIfNeeded &&
        state != LocationPermissionState.grantedAlways &&
        !_hasPromptedAlwaysThisSession) {
      _hasPromptedAlwaysThisSession = true;
      await _runAllowAlwaysPermissionFlow(currentState: state);
      state = await locationService.checkDetailedPermission();
      if (!mounted) return;
      setState(() => _permissionState = state);
    }

    if (state == LocationPermissionState.grantedAlways ||
        state == LocationPermissionState.grantedWhileInUse) {
      if (_isSharingLocation) {
        await _startLocationStream();
      }
    }
  }

  /// Runs the Rayna Indonesian Allow-All-The-Time guidance & Settings flow.
  Future<void> _runAllowAlwaysPermissionFlow({
    required LocationPermissionState currentState,
  }) async {
    final locationService = ref.read(locationServiceProvider);

    if (currentState == LocationPermissionState.serviceDisabled) {
      final action = await LocationPermissionSheet.show(
        context,
        requiresSettings: true,
        isLocationServiceDisabled: true,
      );
      if (action == LocationPermissionSheetAction.openSettings) {
        _awaitingSettingsReturn = true;
        await locationService.openLocationSettings();
      }
      return;
    }

    if (currentState == LocationPermissionState.denied) {
      final action = await LocationPermissionSheet.show(
        context,
        requiresSettings: false,
      );
      if (action != LocationPermissionSheetAction.requestPermission) return;

      final afterReq = await locationService.requestAlwaysPermission();
      if (!mounted) return;
      setState(() => _permissionState = afterReq);

      if (afterReq == LocationPermissionState.grantedAlways) return;

      // On Android 11+, guide user to Settings to upgrade While-In-Use -> Always
      if (afterReq == LocationPermissionState.grantedWhileInUse ||
          afterReq == LocationPermissionState.deniedForever) {
        final settingsAction = await LocationPermissionSheet.show(
          context,
          requiresSettings: true,
        );
        if (settingsAction == LocationPermissionSheetAction.openSettings) {
          _awaitingSettingsReturn = true;
          await locationService.openAppSettings();
        }
      }
      return;
    }

    // Already whileInUse or deniedForever -> guide directly to App Settings
    if (currentState == LocationPermissionState.grantedWhileInUse ||
        currentState == LocationPermissionState.deniedForever) {
      final action = await LocationPermissionSheet.show(
        context,
        requiresSettings: true,
      );
      if (action == LocationPermissionSheetAction.openSettings) {
        _awaitingSettingsReturn = true;
        await locationService.openAppSettings();
      }
    }
  }

  Future<void> _startLocationStream() async {
    final locationService = ref.read(locationServiceProvider);

    final initialFix = await locationService.getCurrentPosition();
    if (initialFix != null && mounted) {
      _handleNewPosition(initialFix, animateCamera: !_hasCenteredOnUser);
    }

    await _positionSubscription?.cancel();
    final activePairId =
        ref
                .read(currentUserDocumentProvider)
                .valueOrNull
                ?.data()?['activePairId']
            as String?;
    if (_isSharingLocation && activePairId != null && activePairId.isNotEmpty) {
      BackgroundLocationBridge.startForPair(activePairId);
    }
    // Native RaynaBackgroundLocationService owns the single quiet foreground
    // notification, so keep Geolocator's extra foreground notification disabled.
    _positionSubscription = locationService
        .getPositionStream(enableForegroundService: false)
        .listen((position) {
          if (mounted && _isSharingLocation) {
            _handleNewPosition(position, animateCamera: !_hasCenteredOnUser);
          }
        }, onError: (_) {});
  }

  /// Toggles live location sharing ON/OFF with explicit user control.
  Future<void> _toggleLocationSharing() async {
    final locationService = ref.read(locationServiceProvider);
    final userDoc = ref.read(currentUserDocumentProvider);
    final activePairId =
        userDoc.valueOrNull?.data()?['activePairId'] as String?;
    final uid = ref.read(authServiceProvider).currentUser?.uid;

    if (_isSharingLocation) {
      // Stop sharing completely + stop foreground service & native background receiver
      await _positionSubscription?.cancel();
      _positionSubscription = null;
      _speedSmoother.reset();
      await BackgroundLocationBridge.stop();
      ref.read(isLocationSharingEnabledProvider.notifier).state = false;
      if (mounted) {
        setState(() {
          _isSharingLocation = false;
          _mySmoothedSpeedKmh = null;
          _isUserDriving = false;
        });
        _syncPulseAnimation();
      }
      if (activePairId != null && activePairId.isNotEmpty && uid != null) {
        await locationService.setSharingStatus(
          pairId: activePairId,
          uid: uid,
          isSharing: false,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Berbagi lokasi dijeda (Location Paused).'),
          ),
        );
      }
      return;
    }

    // Turning sharing back ON -> verify permission first
    final state = await locationService.checkDetailedPermission();
    if (!mounted) return;
    setState(() => _permissionState = state);

    if (state != LocationPermissionState.grantedAlways &&
        state != LocationPermissionState.grantedWhileInUse) {
      await _runAllowAlwaysPermissionFlow(currentState: state);
      final rechecked = await locationService.checkDetailedPermission();
      if (!mounted) return;
      setState(() => _permissionState = rechecked);
      if (rechecked != LocationPermissionState.grantedAlways &&
          rechecked != LocationPermissionState.grantedWhileInUse) {
        return;
      }
    }

    ref.read(isLocationSharingEnabledProvider.notifier).state = true;
    setState(() => _isSharingLocation = true);
    if (activePairId != null && activePairId.isNotEmpty && uid != null) {
      await locationService.setSharingStatus(
        pairId: activePairId,
        uid: uid,
        isSharing: true,
      );
    }
    await _startLocationStream();
  }

  /// Initialize device battery monitoring & listeners
  Future<void> _initBatteryTracking() async {
    final batteryService = ref.read(batteryServiceProvider);

    final initialLevel = await batteryService.getBatteryLevel();
    final initialCharging = await batteryService.isCharging();
    if (mounted) {
      setState(() {
        _myBatteryLevel = initialLevel;
        _isMyCharging = initialCharging;
      });
    }
    _syncBatteryToFirestore();

    _batterySubscription?.cancel();
    _batterySubscription = batteryService.onBatteryStateChanged.listen((
      state,
    ) async {
      final newLevel = await batteryService.getBatteryLevel();
      final charging =
          state == BatteryState.charging || state == BatteryState.full;
      if (mounted) {
        setState(() {
          _myBatteryLevel = newLevel;
          _isMyCharging = charging;
        });
      }
      _syncBatteryToFirestore();
    }, onError: (_) {});

    _batteryPeriodicTimer?.cancel();
    _batteryPeriodicTimer = Timer.periodic(const Duration(seconds: 45), (
      _,
    ) async {
      final newLevel = await batteryService.getBatteryLevel();
      final charging = await batteryService.isCharging();
      if (mounted) {
        setState(() {
          _myBatteryLevel = newLevel;
          _isMyCharging = charging;
        });
      }
      _syncBatteryToFirestore();
    });
  }

  void _syncBatteryToFirestore() {
    final userDoc = ref.read(currentUserDocumentProvider);
    final activePairId =
        userDoc.valueOrNull?.data()?['activePairId'] as String?;
    final uid = ref.read(authServiceProvider).currentUser?.uid;

    if (activePairId != null && activePairId.isNotEmpty && uid != null) {
      ref
          .read(batteryServiceProvider)
          .syncBatteryToFirestore(
            pairId: activePairId,
            uid: uid,
            batteryLevel: _myBatteryLevel,
            isCharging: _isMyCharging,
            isSharing: _isSharingBattery,
          );
    }
  }

  void _handleNewPosition(Position position, {bool animateCamera = false}) {
    final now = DateTime.now();
    final accepted = GpsNoiseFilter.shouldAccept(
      previousLat: _currentLatLng?.latitude,
      previousLng: _currentLatLng?.longitude,
      previousTime: _lastAcceptedFixTime,
      newLat: position.latitude,
      newLng: position.longitude,
      newTime: now,
      accuracyMeters: position.accuracy,
    );
    if (!accepted) return;

    final latLng = LatLng(position.latitude, position.longitude);
    final smoothedSpeed = _speedSmoother.addSampleMetersPerSecond(
      position.speed,
    );

    _lastAcceptedFixTime = now;
    _mySmoothedSpeedKmh = smoothedSpeed;

    // Update movement trail (keep last 35 points; denser while driving for smooth road curves)
    final isDrivingNow = (smoothedSpeed ?? 0.0) >= 10.0;
    final minTrailStepMeters = isDrivingNow ? 6.0 : 10.0;
    if (_myTrail.isEmpty) {
      _myTrail.add(latLng);
    } else {
      final dist = Geolocator.distanceBetween(
        _myTrail.last.latitude,
        _myTrail.last.longitude,
        latLng.latitude,
        latLng.longitude,
      );
      if (dist >= minTrailStepMeters) {
        _myTrail.add(latLng);
        if (_myTrail.length > 35) {
          _myTrail.removeAt(0);
        }
      }
    }

    _animateUserMarkerTo(latLng, isDriving: isDrivingNow);
    ref.read(currentUserPositionProvider.notifier).state = position;

    // Sync to Firestore if sharing is enabled
    final userDoc = ref.read(currentUserDocumentProvider);
    final activePairId =
        userDoc.valueOrNull?.data()?['activePairId'] as String?;
    final uid = ref.read(authServiceProvider).currentUser?.uid;

    if (activePairId != null && activePairId.isNotEmpty && uid != null) {
      final trailData = _myTrail
          .map((pt) => {'lat': pt.latitude, 'lng': pt.longitude})
          .toList();

      ref
          .read(locationServiceProvider)
          .syncLocationToFirestore(
            pairId: activePairId,
            uid: uid,
            position: position,
            isSharing: _isSharingLocation,
            smoothedSpeedKmh: smoothedSpeed,
            trail: trailData,
          );

      // Evaluate 80 km/h Speed Alert (sustained >=10s, accuracy <=25m, 70 km/h hysteresis)
      final userData = userDoc.valueOrNull?.data();
      final prefs = NotificationPreferences.fromMap(
        userData?['notificationSettings'] as Map<String, dynamic>?,
      );
      final sample = SpeedSample(
        speedMetersPerSecond: position.speed,
        accuracyMeters: position.accuracy,
        timestamp: position.timestamp,
        latitude: position.latitude,
        longitude: position.longitude,
      );
      final eval = _speedMonitor.evaluate(
        sample,
        isSharingLocation: _isSharingLocation,
        isSpeedAlertEnabled: prefs.speedAlerts,
      );
      if (eval.shouldTriggerAlert) {
        final displayName =
            (userData?['displayName'] as String?)?.trim() ??
            ref.read(authServiceProvider).currentUser?.displayName ??
            'Your partner';
        _speedMonitor.recordSpeedAlertEvent(
          pairId: activePairId,
          uid: uid,
          displayName: displayName,
          sample: sample,
        );
      }
    }

    if (animateCamera && _mapController != null) {
      _centerOnLocation(latLng);
      _hasCenteredOnUser = true;
    }
  }

  Future<void> _updateUserMarker(
    String name,
    String? photoUrl,
    String? speedLabel,
  ) async {
    final key = '$name|$photoUrl|$speedLabel';
    if (_userMarkerIcon != null && _cachedUserKey == key) {
      return;
    }
    _cachedUserKey = key;

    try {
      final icon = await MarkerGenerator.createCustomAvatarMarker(
        imageUrl: photoUrl,
        label: name,
        borderColor: AppColors.dustyRose,
        backgroundColor: AppColors.softIvory,
        textColor: AppColors.charcoal,
        size: 64.0,
        speedLabel: speedLabel,
      );
      if (mounted) {
        setState(() => _userMarkerIcon = icon);
      }
    } catch (_) {}
  }

  Future<void> _updatePartnerMarker(
    String name,
    String? photoUrl,
    String? speedLabel,
  ) async {
    final key = '$name|$photoUrl|$speedLabel';
    if (_partnerMarkerIcon != null && _cachedPartnerKey == key) {
      return;
    }
    _cachedPartnerKey = key;

    try {
      final icon = await MarkerGenerator.createCustomAvatarMarker(
        imageUrl: photoUrl,
        label: name,
        borderColor: AppColors.success,
        backgroundColor: AppColors.softSage,
        textColor: AppColors.charcoal,
        size: 64.0,
        speedLabel: speedLabel,
      );
      if (mounted) {
        setState(() => _partnerMarkerIcon = icon);
      }
    } catch (_) {}
  }

  void _onMapCreated(GoogleMapController controller) {
    _mapController = controller;
    if (_currentLatLng != null && !_hasCenteredOnUser) {
      _centerOnLocation(_currentLatLng!);
      _hasCenteredOnUser = true;
    }
  }

  void _zoomIn() => _mapController?.animateCamera(CameraUpdate.zoomIn());
  void _zoomOut() => _mapController?.animateCamera(CameraUpdate.zoomOut());

  void _centerOnLocation(LatLng position) {
    _mapController?.animateCamera(
      CameraUpdate.newCameraPosition(
        CameraPosition(target: position, zoom: 16.5),
      ),
    );
  }

  void _fitBothPartners(LatLng userLoc, LatLng partnerLoc) {
    final southwest = LatLng(
      math.min(userLoc.latitude, partnerLoc.latitude),
      math.min(userLoc.longitude, partnerLoc.longitude),
    );
    final northeast = LatLng(
      math.max(userLoc.latitude, partnerLoc.latitude),
      math.max(userLoc.longitude, partnerLoc.longitude),
    );

    if ((southwest.latitude - northeast.latitude).abs() < 0.0001 &&
        (southwest.longitude - northeast.longitude).abs() < 0.0001) {
      _centerOnLocation(userLoc);
      return;
    }

    final bounds = LatLngBounds(southwest: southwest, northeast: northeast);
    _mapController?.animateCamera(CameraUpdate.newLatLngBounds(bounds, 90.0));
  }

  String _formatRelativeTime(Timestamp? timestamp) {
    if (timestamp == null) return 'Awaiting live signal';
    final date = timestamp.toDate();
    final now = DateTime.now();
    final diff = now.difference(date);

    if (diff.inSeconds < 45) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Set<Marker> _buildMarkers({
    required LatLng? partnerLatLng,
    required bool showPartnerMarker,
    required bool isPartnerLive,
    required String partnerName,
    required String partnerLastSeenLabel,
    required double? distanceKm,
    required String? mySpeedBadge,
    required String? partnerSpeedBadge,
  }) {
    final markers = <Marker>{};

    // 1. Current user marker (always upright + vehicle-only speed badge)
    if (_currentLatLng != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('current_user_marker'),
          position: _currentLatLng!,
          icon: _userMarkerIcon ?? BitmapDescriptor.defaultMarker,
          anchor: mySpeedBadge != null
              ? const Offset(0.5, 0.78)
              : const Offset(0.5, 1.0),
          infoWindow: InfoWindow(
            title: 'You',
            snippet: _isSharingLocation
                ? (mySpeedBadge != null ? 'Live • $mySpeedBadge' : 'Live')
                : 'Location Paused',
          ),
        ),
      );
    }

    // 2. Partner marker (visible whenever partner has sharing enabled;
    // shows "Last seen ..." when delayed instead of vanishing completely)
    if (partnerLatLng != null && showPartnerMarker) {
      final partnerSnippetParts = <String>[
        if (distanceKm != null) '${distanceKm.toStringAsFixed(1)} km away',
        if (isPartnerLive) ...[
          ?partnerSpeedBadge,
        ] else
          'Last seen $partnerLastSeenLabel',
      ];
      markers.add(
        Marker(
          markerId: const MarkerId('partner_marker'),
          position: partnerLatLng,
          icon: _partnerMarkerIcon ?? BitmapDescriptor.defaultMarker,
          anchor: partnerSpeedBadge != null
              ? const Offset(0.5, 0.78)
              : const Offset(0.5, 1.0),
          infoWindow: InfoWindow(
            title: partnerName,
            snippet: partnerSnippetParts.isNotEmpty
                ? partnerSnippetParts.join(' • ')
                : (isPartnerLive ? 'Live' : 'Last seen $partnerLastSeenLabel'),
          ),
        ),
      );
    }

    return markers;
  }

  Set<Polyline> _buildPolylines({
    required bool isPartnerLive,
    LatLng? animatedPartnerLatLng,
  }) {
    if (!_isTrailVisible) return {};

    final polylines = <Polyline>{};

    // Dual-layer glowing trail for user (outer soft glow + bright inner core)
    if (_myTrail.isNotEmpty) {
      final myPoints = List<LatLng>.from(_myTrail);
      if (_currentLatLng != null &&
          (myPoints.last.latitude != _currentLatLng!.latitude ||
              myPoints.last.longitude != _currentLatLng!.longitude)) {
        myPoints.add(_currentLatLng!);
      }
      if (myPoints.length >= 2) {
        polylines.add(
          Polyline(
            polylineId: const PolylineId('my_movement_trail_glow'),
            points: myPoints,
            color: AppColors.dustyRose.withValues(alpha: 0.28),
            width: 12,
            zIndex: 1,
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            geodesic: true,
          ),
        );
        polylines.add(
          Polyline(
            polylineId: const PolylineId('my_movement_trail'),
            points: myPoints,
            color: AppColors.dustyRose.withValues(alpha: 0.92),
            width: 5,
            zIndex: 2,
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            geodesic: true,
          ),
        );
      }
    }

    // Dual-layer glowing trail for partner
    if (_partnerTrail.isNotEmpty && isPartnerLive) {
      final partnerPoints = List<LatLng>.from(_partnerTrail);
      if (animatedPartnerLatLng != null &&
          (partnerPoints.last.latitude != animatedPartnerLatLng.latitude ||
              partnerPoints.last.longitude !=
                  animatedPartnerLatLng.longitude)) {
        partnerPoints.add(animatedPartnerLatLng);
      }
      if (partnerPoints.length >= 2) {
        polylines.add(
          Polyline(
            polylineId: const PolylineId('partner_movement_trail_glow'),
            points: partnerPoints,
            color: AppColors.success.withValues(alpha: 0.26),
            width: 12,
            zIndex: 1,
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            geodesic: true,
          ),
        );
        polylines.add(
          Polyline(
            polylineId: const PolylineId('partner_movement_trail'),
            points: partnerPoints,
            color: AppColors.success.withValues(alpha: 0.90),
            width: 5,
            zIndex: 2,
            jointType: JointType.round,
            startCap: Cap.roundCap,
            endCap: Cap.roundCap,
            geodesic: true,
          ),
        );
      }
    }

    return polylines;
  }

  /// Soft Jagat-style pulsing radar halos around moving vehicle avatars.
  Set<Circle> _buildDrivingHalos({
    required LatLng? partnerLatLng,
    required bool showPartnerMarker,
  }) {
    final circles = <Circle>{};
    final pulse = Curves.easeInOut.transform(_pulseController.value);
    final haloRadius = 38.0 + (pulse * 26.0);
    final fillAlpha = 0.16 - (pulse * 0.08);
    final strokeAlpha = 0.40 - (pulse * 0.18);

    if (_isUserDriving && _isSharingLocation && _currentLatLng != null) {
      circles.add(
        Circle(
          circleId: const CircleId('my_driving_halo'),
          center: _currentLatLng!,
          radius: haloRadius,
          fillColor: AppColors.dustyRose.withValues(alpha: fillAlpha),
          strokeColor: AppColors.dustyRose.withValues(alpha: strokeAlpha),
          strokeWidth: 2,
          zIndex: 1,
        ),
      );
    }

    if (_isPartnerDriving && showPartnerMarker && partnerLatLng != null) {
      circles.add(
        Circle(
          circleId: const CircleId('partner_driving_halo'),
          center: partnerLatLng,
          radius: haloRadius,
          fillColor: AppColors.success.withValues(alpha: fillAlpha),
          strokeColor: AppColors.success.withValues(alpha: strokeAlpha),
          strokeWidth: 2,
          zIndex: 1,
        ),
      );
    }

    return circles;
  }

  @override
  Widget build(BuildContext context) {
    final mapType = ref.watch(mapTypeProvider);
    final now = DateTime.now();

    // ── 1. Pairing & Partner Identity ───────────────────────────────────────
    final userDoc = ref.watch(currentUserDocumentProvider);
    final userData = userDoc.valueOrNull?.data() ?? <String, dynamic>{};
    final activePairId = userData['activePairId'] as String?;
    final paired = activePairId != null && activePairId.isNotEmpty;

    final partnerProfileDoc = ref.watch(partnerProfileProvider);
    final partnerProfileData =
        partnerProfileDoc.valueOrNull?.data() ?? <String, dynamic>{};
    final partnerName =
        partnerProfileData['displayName'] as String? ??
        partnerProfileData['username'] as String? ??
        'Partner';
    final partnerPhoto = partnerProfileData['photoURL'] as String?;

    final userName =
        userData['displayName'] as String? ??
        userData['username'] as String? ??
        ref.read(authServiceProvider).currentUser?.displayName ??
        'You';
    final userPhoto =
        userData['photoURL'] as String? ??
        ref.read(authServiceProvider).currentUser?.photoURL;

    final mySpeedBadge = _isSharingLocation
        ? SpeedSmoother.formatVehicleSpeedBadge(_mySmoothedSpeedKmh)
        : null;

    _updateUserMarker(userName, userPhoto, mySpeedBadge);

    // ── 2. Partner Live GPS Location, Speed & Trail ─────────────────────────
    final partnerLocationDoc = ref.watch(partnerLocationStreamProvider);
    final partnerLocData = partnerLocationDoc.valueOrNull?.data();
    LatLng? rawPartnerLatLng;
    bool isPartnerSharingLoc = false;
    Timestamp? partnerLocTimestamp;
    double? partnerSpeedKmh;

    if (partnerLocData != null) {
      isPartnerSharingLoc = partnerLocData['isSharing'] == true;
      final lat = partnerLocData['latitude'];
      final lng = partnerLocData['longitude'];
      if (lat is num && lng is num) {
        rawPartnerLatLng = LatLng(lat.toDouble(), lng.toDouble());
      }
      partnerLocTimestamp = partnerLocData['timestamp'] as Timestamp?;
      final rawSpeedKmh = partnerLocData['speedKmh'];
      final rawSpeedMs = partnerLocData['speed'];
      if (rawSpeedKmh is num && rawSpeedKmh >= 0) {
        partnerSpeedKmh = rawSpeedKmh.toDouble();
      } else if (rawSpeedMs is num && rawSpeedMs >= 0) {
        partnerSpeedKmh = rawSpeedMs.toDouble() * 3.6;
      }

      // Parse partner movement trail
      final rawTrail = partnerLocData['trail'] as List<dynamic>?;
      _partnerTrail.clear();
      if (rawTrail != null && isPartnerSharingLoc) {
        for (final item in rawTrail) {
          if (item is Map) {
            final tLat = item['lat'];
            final tLng = item['lng'];
            if (tLat is num && tLng is num) {
              _partnerTrail.add(LatLng(tLat.toDouble(), tLng.toDouble()));
            }
          }
        }
        if (rawPartnerLatLng != null &&
            (_partnerTrail.isEmpty || _partnerTrail.last != rawPartnerLatLng)) {
          _partnerTrail.add(rawPartnerLatLng);
        }
      }
    }

    // Resolve actual Live / Updating / Paused / Offline statuses
    final myStatus = LocationStatusHelper.resolve(
      isSharing: _isSharingLocation,
      hasCoordinates: _currentLatLng != null,
      lastUpdatedAt: _lastAcceptedFixTime,
      now: now,
      isUpdating:
          _permissionState == LocationPermissionState.grantedAlways ||
          _permissionState == LocationPermissionState.grantedWhileInUse,
    );

    final partnerStatus = LocationStatusHelper.resolve(
      isSharing: isPartnerSharingLoc,
      hasCoordinates: rawPartnerLatLng != null,
      lastUpdatedAt: partnerLocTimestamp?.toDate(),
      now: now,
    );

    final isPartnerLive = partnerStatus == LiveLocationStatus.live;
    final showPartnerMarker = isPartnerSharingLoc && rawPartnerLatLng != null;
    final partnerSpeedBadge = isPartnerLive
        ? SpeedSmoother.formatVehicleSpeedBadge(partnerSpeedKmh)
        : null;

    final partnerIsDrivingNow =
        isPartnerLive && (partnerSpeedKmh ?? 0.0) >= 10.0;
    if (rawPartnerLatLng != null && showPartnerMarker) {
      _animatePartnerMarkerTo(rawPartnerLatLng, isDriving: partnerIsDrivingNow);
    } else if (_isPartnerDriving) {
      _isPartnerDriving = false;
      _syncPulseAnimation();
    }

    if (paired) {
      _updatePartnerMarker(partnerName, partnerPhoto, partnerSpeedBadge);
    }

    final displayPartnerLatLng = _animatedPartnerLatLng ?? rawPartnerLatLng;

    // ── 3. Real-Time Distance Calculation ───────────────────────────────────
    double? distanceKm;
    if (_currentLatLng != null &&
        displayPartnerLatLng != null &&
        showPartnerMarker) {
      final meters = Geolocator.distanceBetween(
        _currentLatLng!.latitude,
        _currentLatLng!.longitude,
        displayPartnerLatLng.latitude,
        displayPartnerLatLng.longitude,
      );
      distanceKm = meters / 1000.0;
    }

    // ── 4. Partner Live Battery Status ──────────────────────────────────────
    final partnerDeviceDoc = ref.watch(partnerDeviceStatusStreamProvider);
    final partnerDeviceData = partnerDeviceDoc.valueOrNull?.data();
    int? partnerBatteryLevel;
    bool isPartnerCharging = false;

    if (partnerDeviceData != null) {
      final isPartnerSharingBatt = partnerDeviceData['isSharing'] != false;
      if (isPartnerSharingBatt) {
        partnerBatteryLevel = (partnerDeviceData['batteryLevel'] as num?)
            ?.toInt();
        isPartnerCharging = partnerDeviceData['isCharging'] == true;
      }
    }

    // MainShellScaffold uses `extendBody: true` with `bottomNavigationBar`,
    // so MediaQuery.padding.bottom ALREADY includes GlassBottomNavBar's height.
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    final panelBottom = bottomPadding + 12.0;

    final partnerLastSeen = _formatRelativeTime(partnerLocTimestamp);
    final markers = _buildMarkers(
      partnerLatLng: displayPartnerLatLng,
      showPartnerMarker: showPartnerMarker,
      isPartnerLive: isPartnerLive,
      partnerName: partnerName,
      partnerLastSeenLabel: partnerLastSeen,
      distanceKm: distanceKm,
      mySpeedBadge: mySpeedBadge,
      partnerSpeedBadge: partnerSpeedBadge,
    );
    final polylines = _buildPolylines(
      isPartnerLive: showPartnerMarker,
      animatedPartnerLatLng: displayPartnerLatLng,
    );
    final circles = _buildDrivingHalos(
      partnerLatLng: displayPartnerLatLng,
      showPartnerMarker: showPartnerMarker,
    );

    final needsPermissionBanner =
        _permissionState != LocationPermissionState.grantedAlways;

    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // ── 1. Full-screen Google Map ────────────────────────────────────
          Positioned.fill(
            child: Listener(
              onPointerDown: (_) {
                // Pause auto-follow when user manually pans or zooms the map
                _isCameraAutoFollow = false;
              },
              child: GoogleMap(
                onMapCreated: _onMapCreated,
                initialCameraPosition: CameraPosition(
                  target: _currentLatLng ?? _initialPosition,
                  zoom: _defaultZoom,
                ),
                markers: markers,
                polylines: polylines,
                circles: circles,
                mapType: mapType,
                myLocationEnabled: false,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                compassEnabled: false,
                mapToolbarEnabled: false,
                buildingsEnabled: true,
                trafficEnabled: false,
                padding: EdgeInsets.fromLTRB(16, 110, 16, panelBottom + 125),
              ),
            ),
          ),

          // ── 2. Floating Top Header (with Live Status & Sharing Toggle) ───
          Positioned(
            top: MediaQuery.of(context).padding.top + 10,
            left: 16,
            right: 16,
            child: MapHeaderBar(
              paired: paired,
              partnerName: paired ? partnerName : null,
              isSharingLocation: _isSharingLocation,
              isPartnerSharing: isPartnerLive,
              myStatus: myStatus,
              partnerStatus: partnerStatus,
              onToggleSharing: _toggleLocationSharing,
            ),
          ),

          // ── 4. Floating Right Map Controls ───────────────────────────────
          Positioned(
            right: 16,
            top: MediaQuery.of(context).padding.top + 82,
            child: MapFloatingControls(
              onZoomIn: _zoomIn,
              onZoomOut: _zoomOut,
              isTrailVisible: _isTrailVisible,
              onToggleTrail: () =>
                  setState(() => _isTrailVisible = !_isTrailVisible),
              onCenterUser: () {
                _isCameraAutoFollow = true;
                if (_currentLatLng != null) {
                  _centerOnLocation(_currentLatLng!);
                } else {
                  _initLocationTracking(promptAlwaysIfNeeded: true);
                }
              },
              onFitBoth: () {
                _isCameraAutoFollow = false;
                if (_currentLatLng != null && displayPartnerLatLng != null) {
                  _fitBothPartners(_currentLatLng!, displayPartnerLatLng);
                } else if (_currentLatLng != null) {
                  _centerOnLocation(_currentLatLng!);
                }
              },
              hasPartnerLocation:
                  paired && displayPartnerLatLng != null && showPartnerMarker,
            ),
          ),

          // ── 5. Allow-All-The-Time / Permission Upgrade Banner ────────────
          if (needsPermissionBanner)
            Positioned(
              top: MediaQuery.of(context).padding.top + 82,
              left: 16,
              right: 76,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context).withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppColors.accentOf(context).withValues(alpha: 0.3),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.16),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.share_location_rounded,
                      color: AppColors.accentOf(context),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _permissionState ==
                                LocationPermissionState.grantedWhileInUse
                            ? 'Aktifkan "Allow all the time" untuk background'
                            : 'Izin lokasi diperlukan untuk live tracking',
                        style: AppTextStyles.caption.copyWith(
                          color: AppColors.textPrimaryOf(context),
                          fontWeight: FontWeight.w600,
                          fontSize: 11,
                        ),
                        maxLines: 2,
                      ),
                    ),
                    TextButton(
                      onPressed: () => _runAllowAlwaysPermissionFlow(
                        currentState: _permissionState,
                      ),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        foregroundColor: AppColors.dustyRose,
                      ),
                      child: const Text(
                        'Atur',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // ── 5. Floating Bottom Info Panel (above bottom nav) ─────────────
          Positioned(
            left: 16,
            right: 16,
            bottom: panelBottom,
            child: MapBottomInfoPanel(
              paired: paired,
              partnerName: paired ? partnerName : null,
              partnerPhotoUrl: paired ? partnerPhoto : null,
              distanceKm: distanceKm,
              partnerBatteryLevel: partnerBatteryLevel,
              isPartnerCharging: isPartnerCharging,
              myBatteryLevel: _myBatteryLevel,
              isMyCharging: _isMyCharging,
              partnerSpeedText: partnerSpeedBadge,
              mySpeedText: mySpeedBadge,
              lastLocationUpdate: _formatRelativeTime(partnerLocTimestamp),
              isSharingLocation: _isSharingLocation,
              onToggleLocationSharing: _toggleLocationSharing,
              onConnectPartner: () => context.push(AppRoutes.pairing),
            ),
          ),
        ],
      ),
    );
  }
}

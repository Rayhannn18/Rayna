import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';

/// Detailed location permission state for Android foreground & background flows.
enum LocationPermissionState {
  grantedAlways,
  grantedWhileInUse,
  denied,
  deniedForever,
  serviceDisabled,
}

/// Real-time location status shown in the Maps UI.
enum LiveLocationStatus {
  live('Live'),
  updating('Updating Location'),
  paused('Location Paused'),
  offline('Offline');

  const LiveLocationStatus(this.label);
  final String label;
}

/// Pure helper to resolve accurate location status without showing stale data as Live.
class LocationStatusHelper {
  const LocationStatusHelper._();

  static const Duration staleThreshold = Duration(minutes: 5);

  static LiveLocationStatus resolve({
    required bool isSharing,
    required bool hasCoordinates,
    required DateTime? lastUpdatedAt,
    required DateTime now,
    bool isUpdating = false,
  }) {
    if (!isSharing) return LiveLocationStatus.paused;
    if (isUpdating && !hasCoordinates) return LiveLocationStatus.updating;
    if (!hasCoordinates || lastUpdatedAt == null) {
      return LiveLocationStatus.offline;
    }
    if (now.difference(lastUpdatedAt) > staleThreshold) {
      return LiveLocationStatus.offline;
    }
    return LiveLocationStatus.live;
  }
}

/// Smooths raw GPS speed readings (`m/s` -> `km/h`) and suppresses stationary jitter.
class SpeedSmoother {
  SpeedSmoother({this.alpha = 0.45, this.stationaryThresholdKmh = 1.8});

  final double alpha;
  final double stationaryThresholdKmh;
  double? _smoothedKmh;

  double? get currentKmh => _smoothedKmh;

  /// Updates the smoothed speed from a raw GPS reading in meters per second.
  /// Returns `null` if input is invalid/unavailable (`< 0` or `NaN`).
  double? addSampleMetersPerSecond(double? speedMetersPerSecond) {
    if (speedMetersPerSecond == null ||
        speedMetersPerSecond.isNaN ||
        speedMetersPerSecond.isInfinite ||
        speedMetersPerSecond < 0) {
      _smoothedKmh = null;
      return null;
    }

    final rawKmh = speedMetersPerSecond * 3.6;
    if (rawKmh < stationaryThresholdKmh) {
      _smoothedKmh = 0.0;
      return 0.0;
    }

    if (_smoothedKmh == null || _smoothedKmh == 0.0) {
      _smoothedKmh = rawKmh;
    } else {
      _smoothedKmh = alpha * rawKmh + (1 - alpha) * _smoothedKmh!;
    }
    return _smoothedKmh;
  }

  void reset() {
    _smoothedKmh = null;
  }

  /// Minimum speed (`km/h`) considered travelling by vehicle (hides badge when
  /// stationary or walking slowly).
  static const double vehicleSpeedThresholdKmh = 10.0;

  /// Formats a `km/h` value for display (`0 km/h`, `42 km/h`, or `-- km/h`).
  static String formatKmh(double? kmh) {
    if (kmh == null || kmh.isNaN || kmh.isInfinite || kmh < 0) {
      return '-- km/h';
    }
    if (kmh < 1.8) return '0 km/h';
    return '${kmh.round()} km/h';
  }

  /// Returns a formatted `km/h` badge ONLY when travelling in a vehicle
  /// (`>= 10 km/h`), otherwise returns `null` so the UI stays clean while
  /// stationary or walking.
  static String? formatVehicleSpeedBadge(double? kmh) {
    if (kmh == null ||
        kmh.isNaN ||
        kmh.isInfinite ||
        kmh < vehicleSpeedThresholdKmh) {
      return null;
    }
    return '${kmh.round()} km/h';
  }
}

/// Filters noisy or teleporting GPS samples to prevent unnatural marker jumps.
class GpsNoiseFilter {
  const GpsNoiseFilter._();

  /// Accepts indoor Wi-Fi/cell fused fixes up to 150m while still rejecting
  /// wildly inaccurate readings and impossible teleport spikes.
  static const double maxAcceptableAccuracyMeters = 150.0;
  static const double maxPlausibleSpeedKmh = 260.0;

  /// Returns `true` if the incoming sample should be accepted.
  static bool shouldAccept({
    required double? previousLat,
    required double? previousLng,
    required DateTime? previousTime,
    required double newLat,
    required double newLng,
    required DateTime newTime,
    required double accuracyMeters,
  }) {
    // Always accept the very first fix if coordinates are reasonably valid
    if (previousLat == null || previousLng == null || previousTime == null) {
      return accuracyMeters <= 250.0;
    }

    // Reject very poor accuracy updates once we already have a fix
    if (accuracyMeters > maxAcceptableAccuracyMeters) {
      return false;
    }

    final dtSeconds = newTime.difference(previousTime).inMilliseconds / 1000.0;
    if (dtSeconds <= 0) return true;

    final distanceMeters = Geolocator.distanceBetween(
      previousLat,
      previousLng,
      newLat,
      newLng,
    );
    final impliedSpeedKmh = (distanceMeters / dtSeconds) * 3.6;

    // Reject impossible GPS teleport spikes unless accuracy is very sharp
    if (impliedSpeedKmh > maxPlausibleSpeedKmh && accuracyMeters > 15.0) {
      return false;
    }

    return true;
  }
}

/// Service managing GPS location permissions, streaming, and Firestore synchronization.
class LocationService {
  final FirebaseFirestore _firestore;
  DateTime? _lastFirestoreSync;
  Position? _lastSyncedPosition;

  LocationService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  /// Inspects current GPS service + permission status without prompting.
  Future<LocationPermissionState> checkDetailedPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationPermissionState.serviceDisabled;
    }

    final permission = await Geolocator.checkPermission();
    switch (permission) {
      case LocationPermission.always:
        return LocationPermissionState.grantedAlways;
      case LocationPermission.whileInUse:
        return LocationPermissionState.grantedWhileInUse;
      case LocationPermission.deniedForever:
        return LocationPermissionState.deniedForever;
      case LocationPermission.denied:
      case LocationPermission.unableToDetermine:
        return LocationPermissionState.denied;
    }
  }

  /// Requests foreground location permission first, then checks whether
  /// "Allow all the time" (background) permission is granted.
  ///
  /// On Android 11+, the OS does not allow direct one-tap background grant from
  /// the first dialog; callers should inspect the returned state and guide the
  /// user to Settings when `grantedWhileInUse` or `deniedForever`.
  Future<LocationPermissionState> requestAlwaysPermission() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      return LocationPermissionState.serviceDisabled;
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }

    // On Android 10 (API 29) and some OEM builds, calling requestPermission()
    // again when whileInUse can surface the "Allow all the time" upgrade dialog.
    if (permission == LocationPermission.whileInUse) {
      final upgraded = await Geolocator.requestPermission();
      permission = upgraded;
    }

    switch (permission) {
      case LocationPermission.always:
        return LocationPermissionState.grantedAlways;
      case LocationPermission.whileInUse:
        return LocationPermissionState.grantedWhileInUse;
      case LocationPermission.deniedForever:
        return LocationPermissionState.deniedForever;
      case LocationPermission.denied:
      case LocationPermission.unableToDetermine:
        return LocationPermissionState.denied;
    }
  }

  Future<bool> openAppSettings() => Geolocator.openAppSettings();
  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  /// Check GPS service and request location permissions gracefully
  Future<bool> checkAndRequestPermission() async {
    final state = await requestAlwaysPermission();
    return state == LocationPermissionState.grantedAlways ||
        state == LocationPermissionState.grantedWhileInUse;
  }

  /// Get current one-time GPS fix with indoor fallback.
  Future<Position?> getCurrentPosition() async {
    final state = await checkDetailedPermission();
    if (state != LocationPermissionState.grantedAlways &&
        state != LocationPermissionState.grantedWhileInUse) {
      return null;
    }

    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
    } catch (_) {
      try {
        return await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 6),
          ),
        );
      } catch (_) {
        return await Geolocator.getLastKnownPosition();
      }
    }
  }

  /// Real-time position stream tuned for silky-smooth 1-second driving glides.
  ///
  /// When [enableForegroundService] is true on Android, attaches a transparent
  /// foreground notification so live location and Speed Alert stay active while
  /// the app is in the background (stopping cleanly when sharing is turned off).
  Stream<Position> getPositionStream({bool enableForegroundService = false}) {
    if (enableForegroundService) {
      return Geolocator.getPositionStream(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 1,
          intervalDuration: const Duration(seconds: 1),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: 'Rayna Live Location',
            notificationText: 'Berbagi lokasi langsung dengan pasanganmu',
            enableWakeLock: false,
            setOngoing: true,
          ),
        ),
      );
    }

    return Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 1,
        intervalDuration: const Duration(seconds: 1),
      ),
    );
  }

  /// Syncs current location to Firestore under `/pairs/{pairId}/locations/{uid}`
  /// Includes throttling (minimum 4 seconds between writes or significant distance move)
  Future<void> syncLocationToFirestore({
    required String pairId,
    required String uid,
    required Position position,
    required bool isSharing,
    double? smoothedSpeedKmh,
    List<Map<String, double>>? trail,
    bool force = false,
  }) async {
    if (pairId.isEmpty || uid.isEmpty) return;

    final isDriving =
        (smoothedSpeedKmh != null &&
            smoothedSpeedKmh >= SpeedSmoother.vehicleSpeedThresholdKmh) ||
        (position.speed >= 0 &&
            position.speed * 3.6 >= SpeedSmoother.vehicleSpeedThresholdKmh);

    final now = DateTime.now();
    if (!force && _lastFirestoreSync != null && _lastSyncedPosition != null) {
      final elapsedMs = now.difference(_lastFirestoreSync!).inMilliseconds;
      final distanceMoved = Geolocator.distanceBetween(
        _lastSyncedPosition!.latitude,
        _lastSyncedPosition!.longitude,
        position.latitude,
        position.longitude,
      );

      // Faster 2s sync while driving so partner sees smooth Jagat-style glide;
      // 4s / 12m throttle when stationary or walking to save battery & writes.
      final minIntervalMs = isDriving ? 1800 : 4000;
      final minDistanceM = isDriving ? 8.0 : 12.0;
      if (elapsedMs < minIntervalMs && distanceMoved < minDistanceM) {
        return;
      }
    }

    final speedMs = position.speed >= 0 ? position.speed : -1.0;
    final speedKmh = smoothedSpeedKmh != null
        ? double.parse(smoothedSpeedKmh.toStringAsFixed(1))
        : (speedMs >= 0
              ? double.parse((speedMs * 3.6).toStringAsFixed(1))
              : null);

    try {
      final updateData = <String, dynamic>{
        'latitude': position.latitude,
        'longitude': position.longitude,
        'accuracy': position.accuracy,
        'speed': speedMs,
        'speedKmh': speedKmh,
        'speedAccuracy': position.speedAccuracy,
        'heading': position.heading,
        'timestamp': FieldValue.serverTimestamp(),
        'isSharing': isSharing,
      };

      if (trail != null && trail.isNotEmpty) {
        updateData['trail'] = trail;
      }

      await _firestore
          .collection('pairs')
          .doc(pairId)
          .collection('locations')
          .doc(uid)
          .set(updateData, SetOptions(merge: true));

      _lastFirestoreSync = now;
      _lastSyncedPosition = position;
    } catch (_) {
      // Fail silently on transient network drops
    }
  }

  /// Stop or resume sharing location explicitly in Firestore
  Future<void> setSharingStatus({
    required String pairId,
    required String uid,
    required bool isSharing,
  }) async {
    if (pairId.isEmpty || uid.isEmpty) return;
    try {
      await _firestore
          .collection('pairs')
          .doc(pairId)
          .collection('locations')
          .doc(uid)
          .set({
            'isSharing': isSharing,
            'timestamp': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
    } catch (_) {}
  }
}

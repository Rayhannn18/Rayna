import 'package:flutter_test/flutter_test.dart';
import 'package:rayna_app/core/notifications/notification_action_handler.dart';
import 'package:rayna_app/features/map/services/location_service.dart';
import 'package:rayna_app/features/map/services/map_reaction_service.dart';
import 'package:rayna_app/features/moments/data/moments_service.dart';

void main() {
  group('SpeedSmoother & Formatting', () {
    test('returns null / -- km/h for negative, NaN, or null speed', () {
      final smoother = SpeedSmoother();
      expect(smoother.addSampleMetersPerSecond(null), isNull);
      expect(smoother.addSampleMetersPerSecond(-1.0), isNull);
      expect(smoother.addSampleMetersPerSecond(double.nan), isNull);
      expect(SpeedSmoother.formatKmh(null), '-- km/h');
      expect(SpeedSmoother.formatKmh(-5), '-- km/h');
    });

    test('suppresses stationary GPS drift below 1.8 km/h to 0 km/h', () {
      final smoother = SpeedSmoother();
      // 0.3 m/s = 1.08 km/h -> 0 km/h
      expect(smoother.addSampleMetersPerSecond(0.3), 0.0);
      expect(SpeedSmoother.formatKmh(0.0), '0 km/h');
      expect(SpeedSmoother.formatKmh(1.2), '0 km/h');
    });

    test('smooths realistic movement speeds in km/h', () {
      final smoother = SpeedSmoother(alpha: 0.5);
      // 10 m/s = 36 km/h
      final first = smoother.addSampleMetersPerSecond(10.0);
      expect(first, closeTo(36.0, 0.01));
      // 20 m/s = 72 km/h -> EMA(0.5) = 54 km/h
      final second = smoother.addSampleMetersPerSecond(20.0);
      expect(second, closeTo(54.0, 0.01));
      expect(SpeedSmoother.formatKmh(second), '54 km/h');
    });

    test(
      'hides vehicle speed badge when stationary or walking (< 10 km/h)',
      () {
        expect(SpeedSmoother.formatVehicleSpeedBadge(null), isNull);
        expect(SpeedSmoother.formatVehicleSpeedBadge(0.0), isNull);
        expect(SpeedSmoother.formatVehicleSpeedBadge(5.5), isNull);
        expect(SpeedSmoother.formatVehicleSpeedBadge(9.9), isNull);
        expect(SpeedSmoother.formatVehicleSpeedBadge(10.0), '10 km/h');
        expect(SpeedSmoother.formatVehicleSpeedBadge(42.4), '42 km/h');
      },
    );
  });

  group('LocationStatusHelper', () {
    final now = DateTime(2026, 12, 1, 10, 0, 0);

    test('returns paused when sharing is disabled', () {
      final status = LocationStatusHelper.resolve(
        isSharing: false,
        hasCoordinates: true,
        lastUpdatedAt: now,
        now: now,
      );
      expect(status, LiveLocationStatus.paused);
    });

    test('returns updating when sharing is on and waiting for first fix', () {
      final status = LocationStatusHelper.resolve(
        isSharing: true,
        hasCoordinates: false,
        lastUpdatedAt: null,
        now: now,
        isUpdating: true,
      );
      expect(status, LiveLocationStatus.updating);
    });

    test('returns offline for stale data older than 5 minutes', () {
      final status = LocationStatusHelper.resolve(
        isSharing: true,
        hasCoordinates: true,
        lastUpdatedAt: now.subtract(const Duration(minutes: 6)),
        now: now,
      );
      expect(status, LiveLocationStatus.offline);
    });

    test('returns live for fresh actively shared coordinates', () {
      final status = LocationStatusHelper.resolve(
        isSharing: true,
        hasCoordinates: true,
        lastUpdatedAt: now.subtract(const Duration(seconds: 20)),
        now: now,
      );
      expect(status, LiveLocationStatus.live);
    });
  });

  group('GpsNoiseFilter', () {
    final t0 = DateTime(2026, 12, 1, 10, 0, 0);

    test('rejects very poor accuracy updates (> 150m) after first fix', () {
      final accepted = GpsNoiseFilter.shouldAccept(
        previousLat: -6.2088,
        previousLng: 106.8456,
        previousTime: t0,
        newLat: -6.2089,
        newLng: 106.8457,
        newTime: t0.add(const Duration(seconds: 5)),
        accuracyMeters: 200.0,
      );
      expect(accepted, isFalse);
    });

    test(
      'rejects physically impossible teleport spikes with poor accuracy',
      () {
        final accepted = GpsNoiseFilter.shouldAccept(
          previousLat: -6.2088,
          previousLng: 106.8456,
          previousTime: t0,
          // ~11 km jump in 2 seconds -> ~19,800 km/h
          newLat: -6.3088,
          newLng: 106.8456,
          newTime: t0.add(const Duration(seconds: 2)),
          accuracyMeters: 25.0,
        );
        expect(accepted, isFalse);
      },
    );

    test('accepts realistic movement with good accuracy', () {
      final accepted = GpsNoiseFilter.shouldAccept(
        previousLat: -6.2088,
        previousLng: 106.8456,
        previousTime: t0,
        // ~50m in 5s = 36 km/h
        newLat: -6.20925,
        newLng: 106.8456,
        newTime: t0.add(const Duration(seconds: 5)),
        accuracyMeters: 8.0,
      );
      expect(accepted, isTrue);
    });
  });

  group('MapReactionService & Expiry Filtering', () {
    test('contains all 12 required map reaction emojis', () {
      expect(MapReactionEmojis.all.length, 12);
      expect(
        MapReactionEmojis.all,
        containsAll([
          '❤️',
          '😂',
          '😍',
          '😘',
          '🥺',
          '😭',
          '😡',
          '👍',
          '👋',
          '🔥',
          '🎉',
          '🥰',
        ]),
      );
    });

    test('filters out expired, pre-session, and already-shown reactions', () {
      final sessionStart = DateTime(2026, 12, 1, 10, 0, 0);
      final now = DateTime(2026, 12, 1, 10, 0, 10);

      final events = [
        // Expired
        MapReactionEvent(
          id: 'expired',
          senderId: 'u2',
          receiverId: 'u1',
          emoji: '❤️',
          senderName: 'Partner',
          createdAt: sessionStart.add(const Duration(seconds: 1)),
          expiresAt: now.subtract(const Duration(seconds: 1)),
        ),
        // Created way before map opened
        MapReactionEvent(
          id: 'old',
          senderId: 'u2',
          receiverId: 'u1',
          emoji: '😂',
          senderName: 'Partner',
          createdAt: sessionStart.subtract(const Duration(seconds: 30)),
          expiresAt: now.add(const Duration(seconds: 10)),
        ),
        // Already shown
        MapReactionEvent(
          id: 'shown',
          senderId: 'u2',
          receiverId: 'u1',
          emoji: '🔥',
          senderName: 'Partner',
          createdAt: sessionStart.add(const Duration(seconds: 3)),
          expiresAt: now.add(const Duration(seconds: 10)),
        ),
        // Fresh & active
        MapReactionEvent(
          id: 'fresh',
          senderId: 'u2',
          receiverId: 'u1',
          emoji: '🥰',
          senderName: 'Partner',
          createdAt: sessionStart.add(const Duration(seconds: 5)),
          expiresAt: now.add(const Duration(seconds: 10)),
        ),
      ];

      final filtered = MapReactionEvent.filterFresh(
        events: events,
        now: now,
        sessionStartedAt: sessionStart,
        alreadyShownIds: {'shown'},
      );
      expect(filtered.map((e) => e.id).toList(), ['fresh']);
    });
  });

  group('Moment Reactions & Notification Routing', () {
    test('MomentReactionOption matches NotificationActionIds', () {
      for (final opt in MomentReactionOption.all) {
        expect(NotificationActionIds.reactionEmojiFor(opt.actionId), opt.emoji);
        expect(NotificationActionIds.reactionLabelFor(opt.actionId), opt.label);
      }
    });

    test(
      'comment_reply notification routes directly to target moment detail',
      () {
        final route = NotificationActionHandler.resolveRoute({
          'type': 'comment_reply',
          'momentId': 'moment_abc',
          'pairId': 'pair_123',
        });
        expect(route, '/moments/moment_abc');
      },
    );
  });
}

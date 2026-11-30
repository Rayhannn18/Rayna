import 'package:flutter_test/flutter_test.dart';
import 'package:rayna_app/core/update/app_update_service.dart';

void main() {
  group('AppUpdateService version comparison & parsing', () {
    test('detects strictly newer semantic versions', () {
      expect(AppUpdateService.isNewerVersion('1.0.0', 'v1.0.1'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.0.0+1', 'v1.1.0'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.2.0', '1.10.0'), isTrue);
      expect(AppUpdateService.isNewerVersion('1.0.1', 'v2.0.0'), isTrue);

      expect(AppUpdateService.isNewerVersion('1.0.0', 'v1.0.0'), isFalse);
      expect(AppUpdateService.isNewerVersion('1.0.2', 'v1.0.1'), isFalse);
      expect(AppUpdateService.isNewerVersion('2.0.0', 'v1.9.9'), isFalse);
      expect(AppUpdateService.isNewerVersion('1.0.0', ''), isFalse);
    });

    test('parses GitHub Releases latest payload with APK asset', () {
      final info = AppUpdateService.parseLatestRelease(
        currentVersion: '1.0.0',
        json: {
          'tag_name': 'v1.0.1',
          'body': '- Perbaikan performa\n- Widget makin rapi',
          'assets': [
            {
              'name': 'Rayna.apk',
              'browser_download_url':
                  'https://github.com/Rayhannn18/Rayna/releases/download/v1.0.1/Rayna.apk',
            },
          ],
        },
      );

      expect(info, isNotNull);
      expect(info!.currentVersion, equals('1.0.0'));
      expect(info.latestVersion, equals('1.0.1'));
      expect(
        info.downloadUrl,
        equals(
          'https://github.com/Rayhannn18/Rayna/releases/download/v1.0.1/Rayna.apk',
        ),
      );
      expect(info.releaseNotes, contains('Perbaikan performa'));
    });

    test('returns null when installed version is already latest', () {
      final info = AppUpdateService.parseLatestRelease(
        currentVersion: '1.0.1',
        json: {'tag_name': 'v1.0.1', 'body': 'Same version', 'assets': []},
      );
      expect(info, isNull);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:bebineem/core/services/remote_config_service.dart';

void main() {
  group('RemoteConfigService', () {
    test('compares semantic versions accurately', () {
      expect(RemoteConfigService.isNewerVersion('1.1.0', '1.0.0'), isTrue);
      expect(RemoteConfigService.isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(RemoteConfigService.isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(RemoteConfigService.isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(RemoteConfigService.isNewerVersion('0.9.9', '1.0.0'), isFalse);
    });

    test('parses server fallback list and release notes from config JSON', () {
      final config = RemoteAppConfig.fromJson({
        'servers': [
          'https://primary.hf.space/',
          'https://backup.onrender.com',
          'invalid-url',
        ],
        'latestVersion': '1.2.0',
        'minRequiredVersion': '1.0.0',
        'releaseNotes': ['آپدیت روباهی جدید'],
      });

      expect(config.servers, [
        'https://primary.hf.space',
        'https://backup.onrender.com',
      ]);
      expect(config.latestVersion, '1.2.0');
      expect(config.releaseNotes, ['آپدیت روباهی جدید']);
    });
  });
}

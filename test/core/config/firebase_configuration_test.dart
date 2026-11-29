import 'package:bloom/core/config/app_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Firebase flavor configuration', () {
    test('maps Android production to the production app registration', () {
      final options = AppConfig.fromNativeFlavor('prod')
          .firebaseOptionsFor(TargetPlatform.android);

      expect(options.appId, '1:816048962988:android:aea835b2150581b6434e09');
      expect(options.projectId, 'bloom-f3b03');
    });

    test('maps Android development to the development app registration', () {
      final options = AppConfig.fromNativeFlavor('dev')
          .firebaseOptionsFor(TargetPlatform.android);

      expect(options.appId, '1:816048962988:android:3603f781adf00dff434e09');
      expect(options.projectId, 'bloom-f3b03');
    });

    test('maps iOS production to the production app registration', () {
      final options = AppConfig.fromNativeFlavor('prod')
          .firebaseOptionsFor(TargetPlatform.iOS);

      expect(options.appId, '1:816048962988:ios:63a21e2903bc37f2434e09');
      expect(options.iosBundleId, 'com.mayudevid.bloom');
      expect(options.iosClientId, isNotEmpty);
    });

    test('maps iOS development to the development app registration', () {
      final options = AppConfig.fromNativeFlavor('dev')
          .firebaseOptionsFor(TargetPlatform.iOS);

      expect(options.appId, '1:816048962988:ios:14d689c2a19ae5b1434e09');
      expect(options.iosBundleId, 'com.mayudevid.bloom.dev');
      expect(options.iosClientId, isNotEmpty);
    });

    test('rejects a mismatched Firebase App ID', () {
      final config = AppConfig.fromNativeFlavor('dev');

      expect(
        () => config.validateFirebaseAppId(
          '1:816048962988:android:aea835b2150581b6434e09',
          TargetPlatform.android,
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('rejects Firebase platforms that have no flavor options', () {
      final config = AppConfig.fromNativeFlavor('prod');

      expect(
        () => config.firebaseOptionsFor(TargetPlatform.macOS),
        throwsA(isA<UnsupportedError>()),
      );
    });

    test('missing native flavor cannot fall back to production options', () {
      expect(
        () => AppConfig.fromNativeFlavor(null),
        throwsA(isA<StateError>()),
      );
    });
  });
}

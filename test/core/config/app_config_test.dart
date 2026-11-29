import 'package:bloom/core/config/app_config.dart';
import 'package:bloom/core/config/app_flavor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppConfig', () {
    test('production values come from the native prod flavor', () {
      final config = AppConfig.fromNativeFlavor('prod');

      expect(config.flavor, AppFlavor.prod);
      expect(config.isProduction, isTrue);
      expect(config.isDevelopment, isFalse);
      expect(config.environmentName, 'prod');
      expect(config.applicationDisplayName, 'Bloom');
      expect(config.expectedApplicationId, 'com.mayudevid.bloom');
    });

    test('development values come from the native dev flavor', () {
      final config = AppConfig.fromNativeFlavor('dev');

      expect(config.flavor, AppFlavor.dev);
      expect(config.isProduction, isFalse);
      expect(config.isDevelopment, isTrue);
      expect(config.environmentName, 'dev');
      expect(config.applicationDisplayName, '(DEV) Bloom');
      expect(config.expectedApplicationId, 'com.mayudevid.bloom.dev');
    });

    test('rejects a native application identifier mismatch', () {
      final config = AppConfig.fromNativeFlavor('dev');

      expect(
        () => config.validateNativeApplicationId('com.mayudevid.bloom'),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('does not match com.mayudevid.bloom.dev'),
          ),
        ),
      );
    });

    test('rejects a native display name mismatch', () {
      final config = AppConfig.fromNativeFlavor('dev');

      expect(
        () => config.validateApplicationDisplayName('Bloom'),
        throwsA(isA<StateError>()),
      );
    });

    test('rejects a Firebase project mismatch', () {
      final config = AppConfig.fromNativeFlavor('prod');

      expect(
        () => config.validateFirebaseProjectId('bloom-616ad'),
        throwsA(isA<StateError>()),
      );
    });
  });
}

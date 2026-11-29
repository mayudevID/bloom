import 'package:bloom/core/config/app_flavor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppFlavor.fromNative', () {
    test('resolves production flavor', () {
      expect(appFlavorFromNative('prod'), AppFlavor.prod);
    });

    test('resolves development flavor', () {
      expect(appFlavorFromNative('dev'), AppFlavor.dev);
    });

    test('rejects a missing flavor instead of choosing production', () {
      expect(
        () => appFlavorFromNative(null),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('--flavor prod or --flavor dev'),
          ),
        ),
      );
    });

    test('rejects an empty flavor', () {
      expect(() => appFlavorFromNative(''), throwsA(isA<StateError>()));
    });

    test('rejects unsupported flavors', () {
      expect(
        () => appFlavorFromNative('staging'),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Unsupported application flavor'),
          ),
        ),
      );
    });
  });
}

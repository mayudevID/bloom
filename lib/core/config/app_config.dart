import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show appFlavor;

import '../../firebase/firebase_options_dev.dart';
import '../../firebase/firebase_options_prod.dart';
import 'app_flavor.dart';

class AppConfig {
  const AppConfig._(this.flavor);

  factory AppConfig.fromNativeFlavor(String? nativeFlavor) =>
      AppConfig._(appFlavorFromNative(nativeFlavor));

  final AppFlavor flavor;

  bool get isProduction => flavor == AppFlavor.prod;
  bool get isDevelopment => flavor == AppFlavor.dev;
  String get environmentName => isProduction ? 'prod' : 'dev';
  String get applicationDisplayName => isProduction ? 'Bloom' : '(DEV) Bloom';
  String get expectedApplicationId =>
      isProduction ? 'com.mayudevid.bloom' : 'com.mayudevid.bloom.dev';

  FirebaseOptions firebaseOptionsFor(TargetPlatform platform) {
    final options = isProduction
        ? FirebaseOptionsProd.forPlatform(platform)
        : FirebaseOptionsDev.forPlatform(platform);
    validateFirebaseAppId(options.appId, platform);
    validateFirebaseProjectId(options.projectId);

    if (platform == TargetPlatform.iOS &&
        options.iosBundleId != expectedApplicationId) {
      throw StateError(
        'Firebase iOS bundle ID ${options.iosBundleId} does not match '
        '$expectedApplicationId for $environmentName.',
      );
    }

    return options;
  }

  String expectedFirebaseAppIdFor(TargetPlatform platform) {
    if (isProduction) {
      if (platform == TargetPlatform.android) {
        return '1:816048962988:android:aea835b2150581b6434e09';
      }
      if (platform == TargetPlatform.iOS) {
        return '1:816048962988:ios:63a21e2903bc37f2434e09';
      }
    } else {
      if (platform == TargetPlatform.android) {
        return '1:816048962988:android:3603f781adf00dff434e09';
      }
      if (platform == TargetPlatform.iOS) {
        return '1:816048962988:ios:14d689c2a19ae5b1434e09';
      }
    }
    throw UnsupportedError(
      'Firebase $environmentName configuration is unavailable for $platform.',
    );
  }

  void validateNativeApplicationId(String actualApplicationId) {
    if (actualApplicationId != expectedApplicationId) {
      throw StateError(
        'Native application ID $actualApplicationId does not match '
        '$expectedApplicationId for $environmentName.',
      );
    }
  }

  void validateApplicationDisplayName(String actualDisplayName) {
    if (actualDisplayName != applicationDisplayName) {
      throw StateError(
        'Native application display name "$actualDisplayName" does not '
        'match "$applicationDisplayName" for $environmentName.',
      );
    }
  }

  void validateFirebaseAppId(String actualAppId, TargetPlatform platform) {
    final expected = expectedFirebaseAppIdFor(platform);
    if (actualAppId != expected) {
      throw StateError(
        'Firebase App ID $actualAppId does not match $expected '
        'for $environmentName on $platform.',
      );
    }
  }

  void validateFirebaseProjectId(String? actualProjectId) {
    if (actualProjectId != 'bloom-f3b03') {
      throw StateError(
        'Firebase project $actualProjectId does not match bloom-f3b03 '
        'for $environmentName.',
      );
    }
  }

  static AppConfig current() => AppConfig.fromNativeFlavor(appFlavor);
}

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

class FirebaseOptionsDev {
  static FirebaseOptions forPlatform(TargetPlatform platform) {
    if (platform == TargetPlatform.android) {
      return const FirebaseOptions(
        apiKey: "AIzaSyCim1-5lo-JsWFun1BJZd_nUPeXGxTKCTM",
        appId: "1:816048962988:android:3603f781adf00dff434e09",
        messagingSenderId: "816048962988",
        projectId: "bloom-f3b03",
        storageBucket: "bloom-f3b03.firebasestorage.app",
      );
    }
    if (platform == TargetPlatform.iOS) {
      return const FirebaseOptions(
        apiKey: "AIzaSyAHy7YPNw9WBu6eDbcrs9iTJBvudIIP51o",
        appId: "1:816048962988:ios:14d689c2a19ae5b1434e09",
        messagingSenderId: "816048962988",
        projectId: "bloom-f3b03",
        storageBucket: "bloom-f3b03.firebasestorage.app",
        iosClientId:
            "816048962988-p0hku8ba6djv2hb40tg6i937jj646fel.apps.googleusercontent.com",
        iosBundleId: "com.mayudevid.bloom.dev",
      );
    }
    throw UnsupportedError(
      'Firebase development configuration is unavailable for $platform.',
    );
  }
}

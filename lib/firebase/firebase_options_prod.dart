import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

class FirebaseOptionsProd {
  static FirebaseOptions forPlatform(TargetPlatform platform) {
    if (platform == TargetPlatform.android) {
      return const FirebaseOptions(
        apiKey: "AIzaSyCim1-5lo-JsWFun1BJZd_nUPeXGxTKCTM",
        appId: "1:816048962988:android:aea835b2150581b6434e09",
        messagingSenderId: "816048962988",
        projectId: "bloom-f3b03",
        storageBucket: "bloom-f3b03.firebasestorage.app",
      );
    }
    if (platform == TargetPlatform.iOS) {
      return const FirebaseOptions(
        apiKey: "AIzaSyAHy7YPNw9WBu6eDbcrs9iTJBvudIIP51o",
        appId: "1:816048962988:ios:63a21e2903bc37f2434e09",
        messagingSenderId: "816048962988",
        projectId: "bloom-f3b03",
        storageBucket: "bloom-f3b03.firebasestorage.app",
        iosClientId:
            "816048962988-s9ouqo0mi1ajoe9p82eqbes95ajpi3mi.apps.googleusercontent.com",
        iosBundleId: "com.mayudevid.bloom",
      );
    }
    throw UnsupportedError(
      'Firebase production configuration is unavailable for $platform.',
    );
  }
}

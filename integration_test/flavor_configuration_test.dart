import 'package:bloom/core/config/app_config.dart';
import 'package:bloom/main.dart' as app;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native flavor, Firebase, startup, and local storage agree',
      (tester) async {
    final config = AppConfig.current();
    final packageInfo = await PackageInfo.fromPlatform();
    config.validateNativeApplicationId(packageInfo.packageName);
    config.validateApplicationDisplayName(packageInfo.appName);
    expect(appFlavor, config.environmentName);

    await app.main();
    await tester.pump(const Duration(seconds: 2));

    expect(find.byType(app.BloomApp), findsOneWidget);
    expect(Firebase.apps, hasLength(1));
    expect(
      Firebase.app().options.appId,
      config.expectedFirebaseAppIdFor(defaultTargetPlatform),
    );
    expect(Firebase.app().options.projectId, 'bloom-f3b03');
    expect(tester.takeException(), isNull);

    final preferences = await SharedPreferences.getInstance();
    const probeKey = 'bloom.integration.flavor_configuration_probe';
    await preferences.setString(probeKey, config.environmentName);
    expect(preferences.getString(probeKey), config.environmentName);
    expect(await preferences.remove(probeKey), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(milliseconds: 250));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
  });
}

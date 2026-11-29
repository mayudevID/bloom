import 'dart:convert';
import 'dart:io';

const projectId = 'bloom-f3b03';
const configurations = ['Debug', 'Profile', 'Release'];
const expected = {
  'prod': {
    'displayName': 'Bloom',
    'android': {
      'applicationId': 'com.mayudevid.bloom',
      'appId': '1:816048962988:android:aea835b2150581b6434e09',
    },
    'ios': {
      'applicationId': 'com.mayudevid.bloom',
      'appId': '1:816048962988:ios:63a21e2903bc37f2434e09',
    },
  },
  'dev': {
    'displayName': '(DEV) Bloom',
    'android': {
      'applicationId': 'com.mayudevid.bloom.dev',
      'appId': '1:816048962988:android:3603f781adf00dff434e09',
    },
    'ios': {
      'applicationId': 'com.mayudevid.bloom.dev',
      'appId': '1:816048962988:ios:14d689c2a19ae5b1434e09',
    },
  },
};

final failures = <String>[];

void check(bool condition, String message) {
  if (!condition) failures.add(message);
}

String? readIfPresent(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    failures.add('Missing required file: $path');
    return null;
  }
  return file.readAsStringSync();
}

Map<String, dynamic>? readJson(String path) {
  final text = readIfPresent(path);
  if (text == null) return null;
  try {
    return jsonDecode(text) as Map<String, dynamic>;
  } on Object catch (error) {
    failures.add('$path is not valid JSON: $error');
    return null;
  }
}

String? plistValue(String path, String contents, String key) {
  final match = RegExp(
    '<key>${RegExp.escape(key)}</key>\\s*<string>(.*?)</string>',
    dotAll: true,
  ).firstMatch(contents);
  if (match == null) {
    failures.add('$path is missing plist key $key');
    return null;
  }
  return match.group(1);
}

String? dartOptionValue(String source, String platform, String key) {
  final optionBlock = RegExp(
    'if \\(platform == TargetPlatform\\.$platform\\)\\s*\\{\\s*'
    'return const FirebaseOptions\\(([\\s\\S]*?)\\);',
  ).firstMatch(source);
  if (optionBlock == null) return null;
  final value = RegExp(
    '$key:\\s*"([^"]+)"',
  ).firstMatch(optionBlock.group(1)!);
  return value?.group(1);
}

String? setting(String block, String key) {
  final value = RegExp(
    '(?:^|\\n)\\s*${RegExp.escape(key)}\\s*=\\s*([^;\\n]+);',
  ).firstMatch(block)?.group(1)?.trim();
  if (value == null) return null;
  return value.replaceAll(RegExp(r'^"|"$'), '');
}

List<String> xcodeConfigurationBlocks(String project, String name) {
  final marker = RegExp(
    '[A-F0-9]{24} /\\* ${RegExp.escape(name)} \\*/ = \\{',
  );
  final blocks = <String>[];
  for (final match in marker.allMatches(project)) {
    final start = project.indexOf('{', match.start);
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var index = start; index < project.length; index++) {
      final character = project[index];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (character == r'\') {
          escaped = true;
        } else if (character == '"') {
          inString = false;
        }
        continue;
      }
      if (character == '"') {
        inString = true;
      } else if (character == '{') {
        depth++;
      } else if (character == '}') {
        depth--;
        if (depth == 0) {
          blocks.add(project.substring(start, index + 1));
          break;
        }
      }
    }
  }
  return blocks;
}

bool sameBytes(File first, File second) {
  if (!first.existsSync() || !second.existsSync()) return false;
  final firstBytes = first.readAsBytesSync();
  final secondBytes = second.readAsBytesSync();
  if (firstBytes.length != secondBytes.length) return false;
  for (var index = 0; index < firstBytes.length; index++) {
    if (firstBytes[index] != secondBytes[index]) return false;
  }
  return true;
}

void main() {
  final fvm = readJson('.fvmrc');
  check(fvm?['flutter'] == '3.41.1', 'Pin Flutter 3.41.1 in .fvmrc.');

  final gradle = readIfPresent('android/app/build.gradle') ?? '';
  final manifest =
      readIfPresent('android/app/src/main/AndroidManifest.xml') ?? '';
  check(
    manifest.contains(
      'android:name="firebase_analytics_collection_enabled" android:value="false"',
    ),
    'Android Analytics collection must default to disabled before Flutter startup.',
  );
  final iosInfoPlist = readIfPresent('ios/Runner/Info.plist') ?? '';
  check(
    iosInfoPlist.contains(
      '<key>FIREBASE_ANALYTICS_COLLECTION_ENABLED</key>\n    <false/>',
    ),
    'iOS Analytics collection must default to disabled before Flutter startup.',
  );
  check(
    iosInfoPlist.contains('<key>UIApplicationSceneManifest</key>') &&
        iosInfoPlist.contains(r'$(PRODUCT_MODULE_NAME).SceneDelegate'),
    'iOS must declare Flutter UIScene lifecycle support for current simulator runtimes.',
  );
  final notificationSource =
      readIfPresent('lib/core/utils/notifications.dart') ?? '';
  check(
    notificationSource.contains(
          'requestAlertPermission: requestPermissions',
        ) &&
        notificationSource.contains(
          'requestBadgePermission: requestPermissions',
        ) &&
        notificationSource.contains(
          'requestSoundPermission: requestPermissions',
        ),
    'Integration-test builds must not trigger the iOS notification permission prompt.',
  );
  check(
    gradle.contains('flavorDimensions "environment"'),
    'Android environment flavor dimension is missing.',
  );
  check(
    gradle.contains('applicationId "com.mayudevid.bloom"'),
    'Android production application ID must remain com.mayudevid.bloom.',
  );
  check(
    gradle.contains('applicationIdSuffix ".dev"'),
    'Android development flavor must add the .dev application ID suffix.',
  );
  check(
    manifest.contains('android:label="@string/app_name"'),
    'Android manifest must read its display name from the flavor app_name resource.',
  );
  check(
    gradle.contains('minifyEnabled true') &&
        gradle.contains('shrinkResources true'),
    'Android release minification and resource shrinking settings changed.',
  );
  check(
    gradle.contains('signingConfig signingConfigs.debug'),
    'Android release signing changed; review before altering signing identities.',
  );

  for (final flavor in expected.keys) {
    final flavorExpected = expected[flavor]!;
    final androidExpected = flavorExpected['android']! as Map<String, String>;
    final androidPath = 'android/app/src/$flavor/google-services.json';
    final android = readJson(androidPath);
    if (android != null) {
      check(
        (android['project_info'] as Map?)?['project_id'] == projectId,
        '$androidPath must point to Firebase project $projectId.',
      );
      final clients = (android['client'] as List? ?? const []).cast<Map>();
      check(
        clients.length == 1,
        '$androidPath must contain exactly one client, preventing cross-flavor config selection.',
      );
      if (clients.length == 1) {
        final client = clients.single;
        check(
          client['client_info']?['android_client_info']?['package_name'] ==
              androidExpected['applicationId'],
          '$androidPath package name does not match ${androidExpected['applicationId']}.',
        );
        check(
          client['client_info']?['mobilesdk_app_id'] ==
              androidExpected['appId'],
          '$androidPath has the wrong Firebase App ID.',
        );
      }
    }

    final iosExpected = flavorExpected['ios']! as Map<String, String>;
    final plistPath = 'ios/Runner/Firebase/$flavor/GoogleService-Info.plist';
    final plist = readIfPresent(plistPath);
    if (plist != null) {
      check(
        plistValue(plistPath, plist, 'PROJECT_ID') == projectId,
        '$plistPath has the wrong Firebase project.',
      );
      check(
        plistValue(plistPath, plist, 'BUNDLE_ID') ==
            iosExpected['applicationId'],
        '$plistPath has the wrong bundle identifier.',
      );
      check(
        plistValue(plistPath, plist, 'GOOGLE_APP_ID') == iosExpected['appId'],
        '$plistPath has the wrong Firebase App ID.',
      );
    }

    final dartPath = 'lib/firebase/firebase_options_$flavor.dart';
    final dartOptions = readIfPresent(dartPath);
    if (dartOptions != null) {
      for (final platform in ['android', 'iOS']) {
        final platformExpected =
            flavorExpected[platform.toLowerCase()]! as Map<String, String>;
        check(
          dartOptionValue(dartOptions, platform, 'appId') ==
              platformExpected['appId'],
          '$dartPath has the wrong $platform Firebase App ID.',
        );
        check(
          dartOptionValue(dartOptions, platform, 'projectId') == projectId,
          '$dartPath has the wrong $platform Firebase project ID.',
        );
      }
      if (plist != null) {
        check(
          dartOptions.contains(
                "iosBundleId: '${iosExpected['applicationId']}'",
              ) ||
              dartOptions.contains(
                'iosBundleId: "${iosExpected['applicationId']}"',
              ),
          '$dartPath iOS bundle ID does not match its native plist.',
        );
        check(
          dartOptions.contains(plistValue(plistPath, plist, 'CLIENT_ID') ?? ''),
          '$dartPath iOS OAuth client ID does not match its native plist.',
        );
      }
    }

    final androidNamePath = 'android/app/src/$flavor/res/values/strings.xml';
    final androidNames = readIfPresent(androidNamePath) ?? '';
    check(
      RegExp('<string name="app_name">${RegExp.escape(flavorExpected['displayName'] as String)}</string>')
          .hasMatch(androidNames),
      '$androidNamePath has the wrong application display name.',
    );

    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      for (final iconName in ['launcher_icon.png', 'ic_launcher.png']) {
        final path = 'android/app/src/$flavor/res/mipmap-$density/$iconName';
        final icon = File(path);
        check(icon.existsSync() && icon.lengthSync() > 0, 'Missing $path.');
        if (flavor == 'prod' && icon.existsSync()) {
          check(
            sameBytes(
              icon,
              File('android/app/src/main/res/mipmap-$density/$iconName'),
            ),
            '$path must remain byte-identical to Bloom’s current production icon.',
          );
        }
        if (flavor == 'dev' && icon.existsSync()) {
          check(
            !sameBytes(
              icon,
              File('android/app/src/prod/res/mipmap-$density/$iconName'),
            ),
            '$path must be grayscale and distinct from the production icon.',
          );
        }
      }
    }
  }

  check(
    !File('android/app/google-services.json').existsSync(),
    'Remove the shared Android Firebase file to prevent variant fallback.',
  );
  check(
    !File('ios/Runner/GoogleService-Info.plist').existsSync(),
    'Remove the shared iOS Firebase plist; use the validating build phase.',
  );
  check(
    !File('ios/firebase_app_id_file.json').existsSync(),
    'Remove stale single-app FlutterFire metadata from ios/.',
  );
  check(
    !File('lib/firebase_options.dart').existsSync(),
    'Remove the obsolete single-flavor Dart Firebase options file.',
  );

  final firebase = readJson('firebase.json');
  if (firebase != null) {
    final platforms = firebase['flutter']?['platforms'] as Map?;
    final android = platforms?['android'] as Map?;
    final ios = platforms?['ios'] as Map?;
    final dart = platforms?['dart'] as Map?;
    for (final flavor in expected.keys) {
      final androidEntry =
          (android?['buildConfigurations'] as Map?)?[flavor] as Map?;
      check(
        androidEntry?['appId'] ==
            (expected[flavor]!['android'] as Map)['appId'],
        'firebase.json Android mapping for $flavor is incorrect.',
      );
      check(
        androidEntry?['fileOutput'] ==
            'android/app/src/$flavor/google-services.json',
        'firebase.json Android output for $flavor is incorrect.',
      );
      for (final mode in configurations) {
        final iosEntry =
            (ios?['buildConfigurations'] as Map?)?['$mode-$flavor'] as Map?;
        check(
          iosEntry?['appId'] == (expected[flavor]!['ios'] as Map)['appId'],
          'firebase.json iOS mapping for $mode-$flavor is incorrect.',
        );
        check(
          iosEntry?['fileOutput'] ==
              'ios/Runner/Firebase/$flavor/GoogleService-Info.plist',
          'firebase.json iOS output for $mode-$flavor is incorrect.',
        );
      }
      final dartEntry =
          dart?['lib/firebase/firebase_options_$flavor.dart'] as Map?;
      check(
        dartEntry?['projectId'] == projectId,
        'firebase.json Dart mapping for $flavor has the wrong project.',
      );
    }
  }

  final pbx = readIfPresent('ios/Runner.xcodeproj/project.pbxproj') ?? '';
  check(
    !pbx.contains('GoogleService-Info.plist in Resources'),
    'Firebase plist must not be copied as a shared Xcode resource.',
  );
  check(
    pbx.contains('Select flavor Firebase configuration') &&
        pbx.contains('EXPECTED_FIREBASE_APP_ID'),
    'iOS flavor-specific Firebase copy and identity validation phase is missing.',
  );
  check(
    pbx.contains('SceneDelegate.swift in Sources') &&
        File('ios/Runner/SceneDelegate.swift').existsSync(),
    'iOS Runner target must compile the Flutter UIScene delegate.',
  );
  final productionIconContents =
      readJson('ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json');
  final developmentIconContents = readJson(
    'ios/Runner/Assets.xcassets/AppIconDev.appiconset/Contents.json',
  );
  if (productionIconContents != null && developmentIconContents != null) {
    final productionImages = productionIconContents['images'] as List? ?? [];
    final developmentImages = developmentIconContents['images'] as List? ?? [];
    check(
      productionImages.length == developmentImages.length,
      'Development iOS AppIcon does not include all production icon sizes.',
    );
    for (final image in developmentImages.cast<Map>()) {
      final filename = image['filename'] as String?;
      if (filename == null) continue;
      final developmentIcon = File(
        'ios/Runner/Assets.xcassets/AppIconDev.appiconset/$filename',
      );
      check(
        developmentIcon.existsSync() && developmentIcon.lengthSync() > 0,
        'Missing iOS development icon $filename.',
      );
      final productionIcon = File(
        'ios/Runner/Assets.xcassets/AppIcon.appiconset/$filename',
      );
      if (productionIcon.existsSync() && developmentIcon.existsSync()) {
        check(
          !sameBytes(developmentIcon, productionIcon),
          'Development icon $filename must differ from production.',
        );
      }
    }
  }

  for (final flavor in expected.keys) {
    final schemePath =
        'ios/Runner.xcodeproj/xcshareddata/xcschemes/$flavor.xcscheme';
    final scheme = readIfPresent(schemePath) ?? '';
    for (final mode in configurations) {
      final configuration = '$mode-$flavor';
      final blocks = xcodeConfigurationBlocks(pbx, configuration);
      check(
        blocks.length == 2,
        'Expected project and target configuration $configuration.',
      );
      String? targetBlock;
      for (final block in blocks) {
        if (setting(block, 'PRODUCT_BUNDLE_IDENTIFIER') != null) {
          targetBlock = block;
          break;
        }
      }
      check(
        targetBlock != null,
        '$configuration has no Runner target build settings.',
      );
      if (targetBlock != null) {
        final baseConfiguration = RegExp(
          r'baseConfigurationReference = [A-F0-9]{24} /\* ([^*]+) \*/;',
        ).firstMatch(targetBlock)?.group(1)?.trim();
        check(
          baseConfiguration == '$configuration.xcconfig',
          '$configuration must include its flavor-specific Flutter xcconfig.',
        );
        final podsConfiguration =
            'Pods-Runner.${mode.toLowerCase()}-$flavor.xcconfig';
        final flutterConfigurationPath = 'ios/Flutter/$configuration.xcconfig';
        final flutterConfiguration =
            readIfPresent(flutterConfigurationPath) ?? '';
        check(
          flutterConfiguration.contains(podsConfiguration),
          '$flutterConfigurationPath must include $podsConfiguration.',
        );
        check(
          flutterConfiguration.contains('#include "Generated.xcconfig"'),
          '$flutterConfigurationPath must include Flutter Generated.xcconfig.',
        );
        check(
          (readIfPresent('ios/Podfile') ?? '').contains(
            "'$podsConfiguration'",
          ),
          'ios/Podfile must preserve Swift compatibility settings for $podsConfiguration.',
        );
        final flavorExpected = expected[flavor]!;
        check(
          setting(targetBlock, 'APP_FLAVOR') == flavor,
          '$configuration selects the wrong native flavor.',
        );
        check(
          setting(targetBlock, 'PRODUCT_BUNDLE_IDENTIFIER') ==
              (flavorExpected['ios'] as Map)['applicationId'],
          '$configuration has the wrong iOS bundle ID.',
        );
        check(
          setting(targetBlock, 'APP_DISPLAY_NAME') ==
              flavorExpected['displayName'],
          '$configuration has the wrong iOS application display name.',
        );
        check(
          setting(targetBlock, 'EXPECTED_FIREBASE_APP_ID') ==
              (flavorExpected['ios'] as Map)['appId'],
          '$configuration selects the wrong Firebase App ID.',
        );
        check(
          setting(targetBlock, 'ASSETCATALOG_COMPILER_APPICON_NAME') ==
              (flavor == 'prod' ? 'AppIcon' : 'AppIconDev'),
          '$configuration selects the wrong iOS AppIcon set.',
        );
        check(
          setting(targetBlock, 'INFOPLIST_FILE') == 'Runner/Info.plist',
          '$configuration does not use Runner/Info.plist.',
        );
      }
      check(
        scheme.contains('buildConfiguration = "$configuration"'),
        '$flavor scheme does not select $configuration.',
      );
    }
    check(
      scheme.contains('ReferencedContainer = "container:Runner.xcodeproj"'),
      '$schemePath does not build the Runner target.',
    );
  }

  final flavorSource = readIfPresent('lib/core/config/app_flavor.dart') ?? '';
  check(
    flavorSource.contains('value == null || value.isEmpty') &&
        flavorSource.contains('Unsupported application flavor'),
    'Dart flavor parsing must reject missing and unsupported values.',
  );
  final appConfig = readIfPresent('lib/core/config/app_config.dart') ?? '';
  check(
    appConfig.contains('AppConfig.fromNativeFlavor(appFlavor)'),
    'AppConfig must derive its environment from the native appFlavor value.',
  );
  check(
    appConfig.contains('FirebaseOptionsProd.forPlatform(platform)') &&
        appConfig.contains('FirebaseOptionsDev.forPlatform(platform)'),
    'AppConfig must select Firebase options explicitly for each flavor.',
  );

  final launch = readJson('.vscode/launch.json');
  if (launch != null) {
    final entries = (launch['configurations'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final expectedLaunch = [
      {'name': 'Bloom — Development (Debug)', 'flavor': 'dev', 'mode': 'debug'},
      {
        'name': 'Bloom — Development (Profile)',
        'flavor': 'dev',
        'mode': 'profile',
      },
      {
        'name': 'Bloom — Development (Release)',
        'flavor': 'dev',
        'mode': 'release',
      },
      {'name': 'Bloom — Production (Debug)', 'flavor': 'prod', 'mode': 'debug'},
      {
        'name': 'Bloom — Production (Profile)',
        'flavor': 'prod',
        'mode': 'profile',
      },
      {
        'name': 'Bloom — Production (Release)',
        'flavor': 'prod',
        'mode': 'release',
      },
    ];
    check(
      entries.length == expectedLaunch.length,
      '.vscode/launch.json must have six flavor and mode launch configurations.',
    );
    for (var index = 0;
        index < entries.length && index < expectedLaunch.length;
        index++) {
      final launchExpected = expectedLaunch[index];
      final name = launchExpected['name'];
      final flavor = launchExpected['flavor'];
      final mode = launchExpected['mode'];
      final entry = entries[index];
      check(
        entry['name'] == name,
        'Launch entry $index must be named "$name".',
      );
      check(
        entry['program'] == 'lib/main.dart',
        '$name must use the shared entry point.',
      );
      check(entry['flutterMode'] == mode, '$name must use $mode mode.');
      check(
        entry['toolArgs'] is List &&
            (entry['toolArgs'] as List).join(' ') == '--flavor $flavor',
        '$name must pass --flavor $flavor.',
      );
    }
  }

  if (failures.isEmpty) {
    stdout.writeln(
      'PASS: Android, iOS, Dart, Firebase, icon, and VS Code flavor mappings agree.',
    );
  } else {
    for (final failure in failures) {
      stderr.writeln('FAIL: $failure');
    }
    exitCode = 1;
  }
}

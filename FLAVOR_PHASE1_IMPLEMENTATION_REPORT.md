# Bloom Flavor Phase 1 Implementation Report

**Date:** 2026-11-30  
**Repository:** `mayudevID/bloom`  
**Baseline commit:** `86fefa48e37ddd012a34d9cf3a2beac58471bd12`  
**Final verdict:** `PARTIALLY COMPLETE`

## 1. Executive summary

Bloom now has a shared Flutter entry point with native `prod` and `dev` flavors,
distinct Android application IDs and iOS bundle IDs, flavor-specific Firebase
configuration, display names, icons, Xcode schemes, build configurations,
VS Code launch entries, unit tests, an installed-app integration test, a
validation tool, and developer documentation.

The production app remains `com.mayudevid.bloom` / **Bloom**. Development is
`com.mayudevid.bloom.dev` / **(DEV) Bloom**. Official Firebase app registrations
were retrieved from the existing `bloom-f3b03` project. Both apps still use the
same Firebase backend resources.

Static validation and 17 unit tests pass. Development integration tests pass
on an iOS Simulator and an Android 16 emulator. All six Android APK variants
and the production AAB built before the final iOS notification-prompt
adjustment; a final-source Android dev debug integration build also passed.
Android production integration stopped at a disk-full build error. The iOS
production integration run timed out and its later rerun was stopped at the
user’s direction to stop testing. The iOS profile/release matrix was not run.

The remaining platform verification means the acceptance criteria are not all
met. See sections 12–20 for exact outcomes and follow-up work.

## 2. Initial repository findings

- The initial worktree was clean at baseline commit
  `86fefa48e37ddd012a34d9cf3a2beac58471bd12`.
- `.fvmrc` pins Flutter **3.41.1**; all Flutter commands used that FVM version.
- Bloom initially had one Android application ID, one iOS Runner scheme, one
  shared Firebase JSON/plist, and one shared Dart Firebase options file.
- The app uses its existing BLoC and repository structure, Firebase Auth,
  Firestore-backed profile/backup flows, SharedPreferences, local notifications,
  and existing feature navigation. This implementation keeps those owners and
  flows in place.
- Android release builds were already configured to use debug signing. No
  production signing material was present or added.
- The original launcher source is `assets/icons/logo_launcher.png`; existing
  splash and in-app branding assets were left alone.
- The repository contains tracked Android build outputs. Builds were directed
  to temporary validation copies; no tracked Android build output was changed.
- The supplied `AGENTS.md` asks for code-review-graph MCP exploration. Those
  tools were not available in this session, so repository relationships were
  checked in source and project configuration instead.

## 3. Reference implementation comparison with Cling!

Cling!’s flavor pattern informed the strict `AppFlavor`/`AppConfig` split,
native `appFlavor` resolution, flavor-specific Firebase options and source
sets, shared iOS schemes, generated development icon, and validation/test
structure.

Bloom retains its existing BLoC and repository architecture, notification
service, Firebase backup behavior, and dependencies except for the Firebase
plugin versions needed to keep the existing iOS CocoaPods integration buildable
at Bloom’s iOS 15 deployment target. Cling-specific services, entitlements,
capabilities, and unrelated dependencies were not copied. The iOS
`SceneDelegate` addition follows the Flutter 3.41.1 lifecycle expected by the
available iOS 27 simulator runtime.

## 4. Implemented Flutter architecture

- `lib/core/config/app_flavor.dart` defines only `prod` and `dev`. Missing,
  empty, and unsupported native flavors throw; there is no production fallback.
- `lib/core/config/app_config.dart` resolves Flutter’s native `appFlavor`,
  returns the flavor’s name, environment, display name, app ID, and platform
  Firebase options, and validates Firebase project/App IDs and native identity.
- `lib/main.dart` remains the only app entry point. It validates the native
  package/bundle ID and display name, initializes Firebase, validates the
  initialized app, and only then constructs existing repositories and
  services. Invalid startup configuration displays a clear failure screen.
- `lib/firebase/firebase_options_{prod,dev}.dart` contains the separate
  platform options.
- Native Analytics collection defaults to disabled. Flutter enables it for
  ordinary production runs and keeps it disabled in development and in
  integration tests.
- Integration-test builds suppress both the explicit notification permission
  request and iOS’s implicit `DarwinInitializationSettings` request. Ordinary
  launches retain the existing notification permission behavior.

## 5. Android implementation

- `android/app/build.gradle` defines the `environment` dimension with `prod`
  and `dev`; `dev` adds `.dev` while production keeps its original ID and the
  `com.mayudevid.bloom` namespace/MainActivity package.
- Flavor-specific labels and Firebase client files live under
  `android/app/src/prod/` and `android/app/src/dev/`. The obsolete shared
  `android/app/google-services.json` was removed after both official files were
  retrieved and validated.
- Existing permissions, activities, services, receivers, ProGuard rules,
  resource shrinking, and notification implementation remain in place.
- `aapt dump badging` and resource-table inspection of all six APK outputs
  confirmed the package ID, label, and Firebase App ID for every flavor/mode.
- Android release still uses debug signing. These artifacts are local
  validation builds and are not distributable production packages.
- Build output warns that NDK 27.0.12077973 is configured while `jni` and
  `integration_test` request NDK 28.2.13676358. The requested APK/AAB builds
  completed, so the NDK setting was not changed in this phase.

## 6. iOS implementation

- Shared schemes `prod` and `dev` map Debug, Profile, and Release to
  `Debug-prod`/`Profile-prod`/`Release-prod` and
  `Debug-dev`/`Profile-dev`/`Release-dev` respectively.
- Each configuration sets the matching bundle ID, display name, bundle name,
  app icon catalog, Firebase plist path, and Google Sign-In client/reversed
  client IDs. The Runner target’s existing signing approach is preserved.
- The build phase **Select flavor Firebase configuration** copies the selected
  plist into the app bundle and rejects missing/invalid flavor input. No shared
  `GoogleService-Info.plist` is included as a target resource.
- `Info.plist` declares the Flutter scene lifecycle, flavor-driven Google
  Sign-In URL scheme, and Analytics collection default. `SceneDelegate.swift`
  matches Flutter 3.41.1’s scene lifecycle.
- `ios/Podfile` maps all six configurations and retains Bloom’s Swift module
  interface compatibility post-install settings. Deployment target remains
  iOS 15.
- A targeted dev simulator build and dev integration build succeeded. The
  generic `--simulator` packaging path hit Flutter 3.41.1’s `lipo` architecture
  verification under Xcode 27.2; targeting the booted simulator with `-d`
  avoided that packaging error.
- Production iOS simulator/profile/release builds and signed distribution
  builds were not completed in this phase.

## 7. Firebase configuration matrix

All four app registrations were checked against project `bloom-f3b03` using
the authenticated Firebase CLI. Native SDK configurations were retrieved from
those existing registrations; no Firebase app was created and no client key
was fabricated.

| Platform | Flavor | Native ID | Firebase App ID | Configuration |
| --- | --- | --- | --- | --- |
| Android | prod | `com.mayudevid.bloom` | `1:816048962988:android:aea835b2150581b6434e09` | `android/app/src/prod/google-services.json` |
| Android | dev | `com.mayudevid.bloom.dev` | `1:816048962988:android:3603f781adf00dff434e09` | `android/app/src/dev/google-services.json` |
| iOS | prod | `com.mayudevid.bloom` | `1:816048962988:ios:63a21e2903bc37f2434e09` | `ios/Runner/Firebase/prod/GoogleService-Info.plist` |
| iOS | dev | `com.mayudevid.bloom.dev` | `1:816048962988:ios:14d689c2a19ae5b1434e09` | `ios/Runner/Firebase/dev/GoogleService-Info.plist` |

Matching Dart options are in `lib/firebase/firebase_options_prod.dart` and
`lib/firebase/firebase_options_dev.dart`. `firebase.json` records per-flavor
native and Dart outputs. The flavor validator checks native/Dart App ID
consistency and the absence of unsafe fallback.

## 8. Launcher icon implementation

- Production continues to use Bloom’s original launcher asset and existing
  production launcher resources.
- `scripts/generate_dev_icons.swift` deterministically creates grayscale
  development variants from `assets/icons/logo_launcher.png`, preserving alpha
  and proportions.
- Android dev resources provide mdpi, hdpi, xhdpi, xxhdpi, and xxxhdpi launcher
  images. iOS dev uses `AppIconDev.appiconset`; production continues to use
  `AppIcon`.
- Android APK metadata resolves to the expected flavor launcher resource in
  debug/profile builds. Release APK resource names are optimized by Android’s
  resource shrinker. Static validation confirms the flavor icon source sets.
- Splash assets and in-app branding were not changed.

## 9. Authentication compatibility findings

The existing authentication repository still uses Firebase email/password and
Google Sign-In with Firebase credentials; sign-out, profile lookup, backup, and
restore code was not replaced. Flavor configuration supplies the appropriate
iOS OAuth client, server client, and reversed URL scheme. Each Android
`google-services.json` contains the corresponding Android app registration.

Firebase CLI reported **no SHA-1 or SHA-256 fingerprints** registered for
either Android app. Android Google Sign-In therefore remains unverified until
the owner adds the debug and release signing certificate fingerprints for both
registrations in Firebase Console and retrieves refreshed Android config.
No real user sign-in, sign-out, or backup mutation was run.

## 10. Firebase data isolation assessment

The flavor app IDs do not isolate backend data. Both registrations belong to
the same Firebase project, so Firebase Authentication users, Firestore
collections, Cloud Storage buckets, and security rules are shared. Separate
package/bundle IDs provide separate OS app sandboxes and local preferences;
they do not create separate backend environments.

Integration tests use a fresh simulator/emulator, a temporary SharedPreferences
probe that is removed, and no real account. The production Analytics collection
is disabled during tests. No test creates, edits, or deletes production user,
Firestore, or Storage records. Authentication session isolation and actual
notification delivery were not tested.

## 11. Modified, added, and removed files

**Modified:** `.gitignore`, `README.md`, `android/app/build.gradle`,
`android/app/src/{debug,main,profile}/AndroidManifest.xml`,
`android/gradle.properties`, `android/settings.gradle`, `firebase.json`,
`ios/Podfile`, `ios/Runner.xcodeproj/project.pbxproj`,
`ios/Runner/Info.plist`, `lib/core/utils/notifications.dart`, `lib/main.dart`,
`pubspec.yaml`, `pubspec.lock`, and the existing build/run scripts under
`scripts/`.

**Added:** `.vscode/launch.json`; flavor-specific Android Firebase files,
strings, and launcher images under `android/app/src/{dev,prod}/`;
`integration_test/flavor_configuration_test.dart`; six iOS flavor xcconfigs;
shared iOS `dev`/`prod` schemes; `AppIconDev.appiconset`; iOS flavor Firebase
plists and `SceneDelegate.swift`; `lib/core/config/{app_flavor,app_config}.dart`;
`lib/firebase/firebase_options_{prod,dev}.dart`;
`scripts/generate_dev_icons.swift`; three flavor unit test files;
`tool/validate_flavors.dart`; and this report.

**Removed after validating replacement configuration:**
`android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist`,
`ios/firebase_app_id_file.json`, `lib/firebase_options.dart`, and the old
`Runner.xcscheme`.

No Android build output, signing credential, private key, or service account
file was added to the repository.

## 12. Unit test results

**PASS — 17 tests.** Command: `fvm flutter test`.

Coverage includes strict prod/dev flavor resolution, missing/empty/unsupported
flavor rejection, flavor IDs and labels, all four platform Firebase App IDs,
unsupported platforms, identity mismatch rejection, project mismatch, and
prevention of production fallback.

## 13. Integration test results

| Platform/flavor | Status | Evidence |
| --- | --- | --- |
| iOS Simulator / dev | **PASS** | `fvm flutter test integration_test/flavor_configuration_test.dart --flavor dev -d CBAB4C92-F1F2-4D6D-AEBD-70C87A91DE1E --dart-define=BLOOM_FLAVOR_INTEGRATION_TEST=true`; output: “native flavor, Firebase, startup, and local storage agree” and “All tests passed!” |
| Android 16 emulator / dev | **PASS** | Same test with `--flavor dev -d emulator-5554`; first cold-start attempt lost the VM service while the emulator went offline; retry completed with “All tests passed!”. |
| iOS Simulator / prod | **NOT COMPLETED** | An earlier run timed out after 12 minutes without test completion. A later run was stopped at the user’s instruction to stop testing; no production assertions passed. |
| Android 16 emulator / prod | **BLOCKED** | Build stopped with `FileSystemException ... No space left on device` while writing `app.dill`; integration test did not start. The user then directed no further tests. |

The iOS dev test ran again on a freshly erased simulator. Android dev ran on a
clean `Smartphone_Android_16` emulator. The attached personal Android handset
was not used.

## 14. Android build results

All requested APK/AAB build commands returned success in the isolated Android
validation copy:

| Command variant | Result |
| --- | --- |
| `apk --flavor dev --debug` | **PASS** |
| `apk --flavor prod --debug` | **PASS** |
| `apk --flavor dev --profile` | **PASS** |
| `apk --flavor prod --profile` | **PASS** |
| `apk --flavor dev --release` | **PASS** |
| `apk --flavor prod --release` | **PASS** |
| `appbundle --flavor prod --release` | **PASS** |

`aapt` inspection of all six APKs confirmed expected application IDs, labels,
and matching Android Firebase App IDs. The AAB was generated successfully;
its manifest was present, but package/label inspection with bundletool was not
performed. These APK/AAB outputs were built before the final change that made
iOS notification initialization honor the integration-test permission flag.
The final-source dev debug integration build passed on Android; the remaining
APK/AAB variants were not rebuilt after that Dart change.

Release builds emitted Kotlin metadata and NDK-version warnings but exited
successfully. Android release artifacts use debug signing and are not suitable
for distribution.

## 15. iOS build results

- **PASS:** targeted dev simulator debug build in the temporary validation
  copy; the resulting bundle was inspected for `com.mayudevid.bloom.dev`,
  `(DEV) Bloom`, dev Firebase App ID
  `1:816048962988:ios:14d689c2a19ae5b1434e09`, and Analytics default `false`.
- **FAIL:** generic `fvm flutter build ios --flavor dev --simulator` compiled
  through Xcode but Flutter 3.41.1 failed its `lipo -verify_arch` packaging
  check under Xcode 27.2. Targeting the booted simulator with `-d` succeeded.
- **NOT EXECUTED:** prod simulator debug build and both flavors’ profile and
  release `--no-codesign` builds.
- **NOT EXECUTED:** signed device/archive builds; owner signing identities and
  provisioning profiles were not supplied, and production signing identity
  changes were out of scope.

CocoaPods installation succeeded with the selected Firebase SDK 12.19.0 set.
It emitted CocoaPods deprecation notices for Firebase and Google Sign-In and
build-setting override warnings. These did not prevent the dev simulator
integration build.

## 16. Automated flavor validation results

**PASS:** `fvm dart run tool/validate_flavors.dart` printed:
`PASS: Android, iOS, Dart, Firebase, icon, and VS Code flavor mappings agree.`
The validator exits nonzero on invalid mappings and unsafe flavor fallback.

## 17. Existing feature compatibility assessment

The shared entry point retains the existing Firebase Auth, Firestore, local
repository construction, SharedPreferences, BLoC observer, notification
initialization, and app navigation path. `fvm flutter analyze` reports no
issues. The installed-app dev integration tests validate startup, Firebase
identity, local storage availability, and pause/resume on iOS and Android.

No feature-level authentication, habit/to-do/pomodoro regression suite,
notification delivery, backup/restore mutation, or real account flow was run.
Those behaviors were not refactored, but they are not covered by the flavor
integration evidence in this phase.

## 18. Required manual configuration

1. In Firebase Console, add SHA-1 and SHA-256 fingerprints for the Android
   debug certificate and the eventual release certificate to **both** Android
   app registrations. Download fresh matching `google-services.json` files.
2. In Apple Developer, register both bundle IDs, assign the owner’s team, and
   provide matching distribution certificates and provisioning profiles for
   signed release distribution.
3. Replace Android debug signing with owner-approved release signing before
   publishing. Do not commit the keystore or credentials.
4. Keep Google Sign-In’s iOS client/reversed-client values tied to the Firebase
   plist for each flavor. Revalidate after OAuth client changes.
5. Continue to use Firebase Emulator Suite or an explicitly approved isolated
   environment for backend mutation tests; these app registrations share
   production backend resources.

## 19. Known issues, blockers, and technical risks

- Android Google Sign-In has no registered SHA fingerprints yet.
- Android release builds still use debug signing.
- Firebase Auth, Firestore, and Storage are shared between flavors.
- Current CocoaPods plugin configuration uses Firebase Apple SDK 12.19.0.
  Newer FlutterFire releases selected 12.19.3, for which the Analytics pod
  could not be resolved from the CocoaPods specs in this environment. Moving
  beyond the pin needs a coordinated FlutterFire Swift Package Manager
  integration.
- iOS prod integration did not complete; iOS prod/profile/release builds remain
  unverified.
- Android prod integration did not reach the test because the temporary
  validation filesystem filled. Android release builds also report the NDK
  27.0.12077973 versus plugin-required 28.2.13676358 warning.
- A generic iOS simulator build hit Flutter’s multi-architecture `lipo` check;
  the targeted simulator build path worked for dev.
- Neither Google Sign-In nor notification delivery was exercised with a real
  user/device.

## 20. Acceptance criteria checklist

- [x] Android defines `prod` and `dev` flavors with distinct IDs.
- [x] iOS defines `prod` and `dev` schemes and all six configurations.
- [x] Production identifiers remain unchanged; dev uses `.dev`.
- [x] Flavor display names and icon source sets are configured.
- [x] Four Firebase App IDs and project IDs match official registrations.
- [x] Firebase selection is flavor-specific and startup rejects invalid config.
- [x] Six Android APK variants and production AAB built successfully before the
      final iOS-only notification-permission adjustment.
- [ ] iOS prod/profile/release build matrix completed.
- [ ] Integration passed for production on both platforms.
- [ ] Side-by-side installation observed for both flavors on a device.
- [x] Unit tests and automated flavor validator pass.
- [x] Six VS Code launch configurations and developer instructions are present.
- [x] Tests did not mutate production user, Firestore, or Storage data.
- [x] No tracked Android build artifact or signing credential was added.

## 21. Recommended next steps

1. Re-run Android production integration on the clean emulator after confirming
   sufficient disk space; verify both packages remain installed together.
2. Run the iOS production integration test on an erased simulator and build the
   remaining prod/profile/release simulator variants with `--no-codesign`.
3. Rebuild the Android profile/release matrix and AAB once against the final
   notification-permission source snapshot.
4. Register Android SHA fingerprints and repeat Google Sign-In checks with an
   approved test account or emulator-backed test setup.
5. Provide owner-managed signing and provisioning configuration before any
   distributable release.
6. Plan a coordinated FlutterFire Swift Package Manager migration before
   updating Firebase Core beyond the current CocoaPods-compatible pin.

## 22. Final implementation verdict

**PARTIALLY COMPLETE**

The flavor architecture, official Firebase mappings, icons, launch profiles,
unit tests, static validator, developer documentation, Android APK/AAB builds,
and dev integration checks are implemented or verified. Production integration
and the iOS build matrix remain unverified, Android production integration
stopped before test execution, and the complete Android matrix was not rebuilt
after the final iOS notification-permission adjustment. The project should not
be marked complete until those checks and the owner’s signing/OAuth setup are
resolved.

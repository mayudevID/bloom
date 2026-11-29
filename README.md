# Bloom - Productivity App

Flutter: 3.41.1

Productivity application that helps users carry out their daily productive activities with the **To-do List**, **Pomodoro Timer**, and **Habits Tracker** methods. Display a notification for reminder at certain time.

Design by [Raissa Gabriella Putri](https://www.linkedin.com/in/raissa-gabriella-563b0a1b6)

<img src="assets/images/cover.png" alt="Cover" width="1000">

## Flavors

Bloom has two native build flavors. Use the Flutter SDK pinned in `.fvmrc`
through FVM. The flavor selects the app identifier, display name, icon, and
Firebase app registration in every build mode.

| Flavor | Android / iOS identifier | Display name |
| --- | --- | --- |
| `prod` | `com.mayudevid.bloom` | Bloom |
| `dev` | `com.mayudevid.bloom.dev` | (DEV) Bloom |

### Run and build

```sh
# Run development
fvm flutter run --flavor dev

# Run production
fvm flutter run --flavor prod

# Build development APK
fvm flutter build apk --flavor dev --release

# Build production APK
fvm flutter build apk --flavor prod --release

# Build production Android App Bundle
fvm flutter build appbundle --flavor prod --release

# Build production iOS IPA
fvm flutter build ipa --flavor prod --release
```

Android supports debug, profile, and release for both flavors. In Xcode, choose
the shared `dev` or `prod` scheme; each scheme maps Debug, Profile, and Release
to its matching flavor configuration. VS Code has six matching launch entries.

Distributable releases require the project owner’s Android release signing
identity and Apple Developer team, certificates, and provisioning profiles.
Android currently retains the repository’s debug signing configuration for
release builds. It is suitable for local validation only and must not be used
to distribute a production release. No signing key or Apple credential is
stored in this repository.

### Firebase configuration

Both flavors use app registrations in Firebase project `bloom-f3b03`:

- Android: `android/app/src/prod/google-services.json` and
  `android/app/src/dev/google-services.json`.
- iOS: `ios/Runner/Firebase/prod/GoogleService-Info.plist` and
  `ios/Runner/Firebase/dev/GoogleService-Info.plist`.
- Dart: `lib/firebase/firebase_options_prod.dart` and
  `lib/firebase/firebase_options_dev.dart`.

The iOS Xcode build phase validates and copies only the plist selected by the
scheme. Do not add a shared `GoogleService-Info.plist` build resource. Android
Gradle reads the matching flavor source set, and each checked-in JSON contains
only that flavor’s Android package.

To inspect the existing registrations, authenticate with Firebase CLI and list
the apps in the existing project:

```sh
firebase login
firebase projects:list
firebase apps:list ANDROID --project bloom-f3b03
firebase apps:list IOS --project bloom-f3b03
```

Retrieve an official native client configuration with
`firebase apps:sdkconfig ANDROID <firebase-app-id> --project bloom-f3b03` or
`firebase apps:sdkconfig IOS <firebase-app-id> --project bloom-f3b03`. Keep only
the Android client whose package name matches the destination flavor. For Dart
options, install FlutterFire CLI with
`fvm dart pub global activate flutterfire_cli`, then run
`flutterfire configure` with the explicit project, Android package, iOS bundle
ID, and output file for the selected flavor. Review the generated identifiers
and paths before replacing any files. `firebase.json` records the per-flavor
outputs. Run `fvm dart run tool/validate_flavors.dart` afterward.

Google Sign-In uses each iOS registration’s OAuth client and reversed client ID.
Both Android registrations currently have no SHA certificate fingerprints.
Before Android Google Sign-In can be verified, add the SHA-1 and SHA-256
fingerprints for each signing certificate to its Android app in Firebase
Console, then retrieve the updated client configuration. The debug signing
certificate and any future release certificate must be registered separately
when they differ.

The app registrations share one Firebase project. Authentication users,
Firestore data, and Cloud Storage are shared across flavors; the `.dev` package
and bundle IDs only provide separate app identity and local OS storage. A user
who signs into both apps may reach the same backend records. Native Analytics
collection defaults to disabled; Flutter enables it for production runs and
keeps it disabled for development. Integration runs must include the test
define below so production Analytics stays disabled. Tests require a clean,
signed-out app, initialize notifications without requesting OS permission, and
do not create, edit, or delete backend data.

### iOS signing and Firebase SDK compatibility

Register both `com.mayudevid.bloom` and `com.mayudevid.bloom.dev` as Apple
Developer App IDs. Distributable builds need the owner’s team, signing
certificate, and provisioning profile for the selected bundle ID. Local
notifications do not require an APNs entitlement. Google Sign-In URL schemes
are selected from the flavor’s Firebase OAuth configuration by the Xcode
scheme.

Bloom keeps iOS 15 as its deployment target. `firebase_core` is pinned to
`4.15.0`, which selects Firebase Apple SDK `12.19.0` for CocoaPods. The newer
FlutterFire release selected Firebase `12.19.3`, but its Analytics pod was not
available from the CocoaPods specs used for this build. Keep the Firebase
plugin versions in `pubspec.yaml` and `pubspec.lock` compatible with that pin.
Before upgrading Firebase Core past it, migrate the iOS Firebase plugins to
FlutterFire’s Swift Package Manager integration as one coordinated change.

### Icons, validation, and tests

Regenerate the grayscale development launcher icons from the original Bloom
launcher asset with:

```sh
scripts/generate_dev_icons.swift
```

The script writes only development Android mipmap resources and
`AppIconDev.appiconset`; it leaves the production icon and splash assets alone.

Run static validation and unit tests with:

```sh
fvm dart run tool/validate_flavors.dart
fvm flutter analyze
fvm flutter test
```

Run the installed-app integration test on a clean, signed-out device or
simulator for each flavor:

```sh
fvm flutter test integration_test/flavor_configuration_test.dart --flavor dev -d <device-id> --dart-define=BLOOM_FLAVOR_INTEGRATION_TEST=true
fvm flutter test integration_test/flavor_configuration_test.dart --flavor prod -d <device-id> --dart-define=BLOOM_FLAVOR_INTEGRATION_TEST=true
```

Use an Android emulator or iOS Simulator for clean-state checks. The app asks
for local notification permission during startup. The test checks native
flavor, package/bundle identifier, display name, Firebase initialization,
repository startup, local storage, and a safe pause/resume lifecycle without
signing into a real account.

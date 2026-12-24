# pirc app

The Flutter client for Android, Web and macOS. See [plans/client.md](../../plans/client.md).

## Web build

```sh
flutter pub get          # at the repository root (a Dart workspace)
cd apps/app
tool/build_web.sh        # writes build/web: what the release archives and the Nix package ship
```

`tool/build_web.sh` is the one place for the production flags (self-hosted CanvasKit, no
generated service worker) and checks the result. Pass `--no-pub` after `flutter pub get`.
The page's content security policy is in `web/index.html` (no inline scripts; the loader's
configuration is `web/flutter_bootstrap.js`). The engine's fallback fonts are mirrored in
`web/fonts`; after a Flutter upgrade run `tool/mirror_web_fonts.py --update`. To try it:
serve `build/web` with any static server behind the Gateway's `/api/` (see
[Reverse proxy](../../docs/deploy/reverse-proxy.md#web-bundle)).

## macOS build

For Apple silicon Macs. The project declares macOS 12, but `objective_c.framework`, a
native asset that Flutter builds for `path_provider`, needs macOS 13. Installing a release
is in [pirc for macOS](../../docs/deploy/macos-app.md). Building needs Xcode 26 or later (the
`connectivity_plus` plugin uses a symbol of the macOS 26 SDK) and the pinned Flutter:

```sh
flutter pub get          # at the repository root
cd apps/app
flutter build macos --release   # writes build/macos/Build/Products/Release/pirc.app
flutter run -d macos            # a debug build from the source
```

The plugins are Swift packages in the pub cache, so `pubspec.lock` pins them: there is no
`Podfile` and no `Package.resolved` to commit.

The app is ad-hoc signed, not Developer ID signed and not notarized. It runs in the App
Sandbox with `macos/Runner/Release.entitlements`: outgoing connections, and reading the
files the user picks in the open panel. A release build carries no other entitlement.

`scripts/package-macos-app.ts` makes the release asset
`pirc-app-v<version>-macos-arm64.zip`: a clean release build, the zip, and checks of what
unpacks from it (the version in `Info.plist`, the signature, the entitlements, arm64 only,
the licences). The **Client** workflow and the release run it with `--start`, which also
opens the unpacked app and so is allowed on a CI runner only:

```sh
bun scripts/package-macos-app.ts <out dir>
```

The version reaches `Info.plist` through `macos/Runner/Configs/Version.xcconfig`, which
`bun run version:bump` writes: `CFBundleShortVersionString` is `MAJOR.MINOR.PATCH`,
`CFBundleVersion` the build number of `pubspec.yaml`, and `PircVersion` the release version
in full. Flutter's `--build-name` has no effect on macOS.

A CI run of the **Client** workflow uploads the zip in the artifact `pirc-macos-app`:

```sh
gh run download <run-id> -n pirc-macos-app
ditto -x -k pirc-app-v*-macos-arm64.zip .   # keeps the bundle's symlinks and signature
```

A copy downloaded with a browser carries a quarantine mark, and macOS refuses its first
start: see [First start](../../docs/deploy/macos-app.md#first-start).

### The device token

The token is a generic password in the login keychain (service
`flutter_secure_storage_service`, account `deviceToken`), in no file of the app. The data
protection keychain needs an entitlement that only a provisioned signing identity grants.

- macOS lets the build that saved the token read it without asking. Another program has to
  ask, and macOS shows the user a prompt for the keychain password.
- An ad-hoc signature identifies one build. After installing another build, macOS asks for
  the keychain password before the app may read the token; choose Always Allow.
- If the prompt is denied, or the read fails otherwise, the app says it could not read its
  sign-in and offers Try again, which reads it again. The item is not deleted or replaced,
  and the app does not go back to pairing by itself. To pair again instead, delete the
  item in Keychain Access and choose Try again. Android shows the same page when its
  credential store fails.
- The keychain is unlocked while the user is logged in, and is part of backups and
  Migration Assistant transfers, encrypted with the keychain password.

`tool/macos_keychain_proof.sh` checks this behaviour in CI with a probe entry point
(`tool/macos_keychain_probe.dart`). It writes to the login keychain, so it runs only on a
CI runner.

### Notifications

macOS has no push (P34). While the app runs and its window is not in front, the app shows
a notification for what newly waits for you: a question, a model or effect approval, a
budget request, a pot's handover, or a missed schedule run (unless the schedule is told not
to notify). What already waited when the app started does not notify. **Settings →
Notifications** asks macOS for the permission when you tap **Allow**, and has a switch for
each of the two categories, kept on this Mac. Closing the window quits the app, so nothing
arrives after that.

The same proof script asks the packed app's notification channel for its permission state,
which shows no prompt. Whether macOS shows the notifications of an ad-hoc signed build and
brings the window forward on a click is checked on a Mac (roadmap M11, check M3).

## Android release APK

A release ships one APK for `arm64-v8a`: 64-bit ARM phones (Android 10 or later). 32-bit ARM
and x86 devices are not supported, and a release build holds no native code for them
(`androidComponents` in `android/app/build.gradle.kts` leaves other ABIs out, and
`tool/verify_release.py` checks it). Build it the way the release workflow does:

```sh
flutter build apk --release --flavor standard --dart-define=PIRC_TAILSCALE=false \
  --target-platform android-arm64 --split-debug-info=build/symbols/standard
```

The directory given to `--split-debug-info` holds the Dart symbols that turn a release's stack
traces readable (`flutter symbolize`). Release CI keeps it as a workflow artifact, never a
release asset. Without the signing environment a local release build uses the debug key.

## Android build inputs

Gradle checks what it downloads. `android/gradle/wrapper/gradle-wrapper.properties` pins the
Gradle distribution with `distributionSha256Sum` (the value published beside the release at
`services.gradle.org/distributions/gradle-<version>-all.zip.sha256`; change it with
`distributionUrl`). `android/gradle/verification-metadata.xml` holds the SHA-256 of every
dependency, plugin and Flutter engine artifact the Android builds resolve, and a download
that does not match fails the build.

When an Android dependency, a Flutter plugin or the Flutter SDK changes and the build reports
a missing or mismatching checksum, regenerate the file with the tasks the CI and release builds
run. The first build (which may itself stop on the missing checksum) puts the Gradle wrapper and
`local.properties` in place:

```sh
flutter pub get
cd apps/app && flutter build apk --debug --flavor standard
cd android
./gradlew --write-verification-metadata sha256 --no-configuration-cache \
  :app:assembleStandardDebug :app:assembleTailscaleDebug :app:testStandardDebugUnitTest \
  :app:assembleStandardRelease :app:assembleTailscaleRelease
```

Review the diff before committing it. Gradle records only the artifacts for the machine it ran
on; the AAPT2 jars for the other host systems (`aapt2-<version>-linux.jar`, `-windows.jar`
and `-osx.jar`) have to be present for each AAPT2 version, with the checksums published on
`dl.google.com/android/maven2`.

The CI job "OSV advisories" reads this file, `pubspec.lock` and `bun.lock` against the OSV
database; its exceptions are in the repository's `osv-scanner.toml`.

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

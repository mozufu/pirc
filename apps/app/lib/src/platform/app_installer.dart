import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What Android's package installer answered for the update the app handed
/// it (plans/updates.md "After M10, before 0.11.0", P70).
enum InstallOutcome {
  /// The system asks the user to confirm; the app is not replaced yet.
  confirm,

  /// The new version is installed. The system usually ends this process
  /// first, so the app seldom sees it.
  success,

  /// The user declined.
  cancelled,

  /// The APK is signed with another certificate than the installed app. The
  /// user must uninstall the app first (which removes its pairing).
  signature,

  /// The APK does not fit this phone (an older Android, another ABI).
  incompatible,

  /// Not enough storage.
  storage,

  /// Any other refusal.
  failed;

  static InstallOutcome? fromWire(Object? wire) {
    for (final outcome in values) {
      if (outcome.name == wire) return outcome;
    }
    return null;
  }
}

/// Error codes of [AppInstallFailure].
abstract final class AppInstallError {
  /// "Install unknown apps" is not allowed for pirc.
  static const notAllowed = 'NOT_ALLOWED';

  /// The path is not a downloaded update.
  static const invalid = 'INVALID';

  /// The installer could not take the file.
  static const failed = 'INSTALL';
}

class AppInstallFailure implements Exception {
  const AppInstallFailure(this.code);
  final String code;

  @override
  String toString() => 'AppInstallFailure($code)';
}

/// Installs a downloaded APK of this app through Android's package installer
/// (a `PackageInstaller` session), through the `org.mozufu.pirc/appupdate`
/// channel. Kotlin streams the file into the session and deletes it; nothing
/// in it is loaded or run in this process. Android checks the signing
/// certificate itself.
abstract interface class AppInstaller {
  /// The folder in the app's private cache where updates are downloaded; it
  /// exists. Kotlin removes whatever an earlier run left there when the app
  /// starts.
  Future<String> directory();

  /// Whether Android lets this app ask to install packages ("Install unknown
  /// apps"), which the user allows per app in the system settings.
  Future<bool> canInstall();

  /// Opens that system setting for this app.
  Future<void> openInstallSettings();

  /// Hands the downloaded file at [path] (inside [directory]) to the
  /// installer and deletes it. Returns once the installer has taken it; what
  /// the system answers comes on [status]. Throws [AppInstallFailure].
  Future<void> install(String path);

  /// The installer's answers after [install].
  Stream<InstallOutcome> get status;

  /// Whether the installer is still working on what it was handed.
  Future<bool> installing();
}

class ChannelAppInstaller implements AppInstaller {
  ChannelAppInstaller();

  static const channel = MethodChannel('org.mozufu.pirc/appupdate');

  StreamController<InstallOutcome>? _status;

  @override
  Future<String> directory() async {
    final path = await channel.invokeMethod<String>('directory');
    if (path == null || path.isEmpty) {
      throw const AppInstallFailure(AppInstallError.invalid);
    }
    return path;
  }

  @override
  Future<bool> canInstall() async =>
      await channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<void> openInstallSettings() =>
      channel.invokeMethod<void>('openInstallSettings');

  @override
  Future<bool> installing() async =>
      await channel.invokeMethod<bool>('installing') ?? false;

  @override
  Future<void> install(String path) async {
    try {
      await channel.invokeMethod<void>('install', {'path': path});
    } on PlatformException catch (error) {
      throw AppInstallFailure(error.code);
    }
  }

  @override
  Stream<InstallOutcome> get status {
    final status = _status ??= StreamController<InstallOutcome>.broadcast(
      onListen: () => channel.setMethodCallHandler((call) async {
        if (call.method != 'status') return;
        final arguments = call.arguments;
        final outcome = InstallOutcome.fromWire(
          arguments is Map ? arguments['outcome'] : null,
        );
        if (outcome != null) _status?.add(outcome);
      }),
      onCancel: () => channel.setMethodCallHandler(null),
    );
    return status.stream;
  }
}

/// For tests: records what the app did and plays the system's answers.
class FakeAppInstaller implements AppInstaller {
  FakeAppInstaller({this.allowed = true, this.path = '/cache/updates'});

  bool allowed;
  final String path;

  /// A code to fail [install] with.
  String? installFails;
  int settingsOpened = 0;
  bool stillInstalling = false;
  final installed = <String>[];
  final _status = StreamController<InstallOutcome>.broadcast();

  /// The installer answers [outcome].
  void answer(InstallOutcome outcome) => _status.add(outcome);

  @override
  Future<String> directory() async => path;

  @override
  Future<bool> canInstall() async => allowed;

  @override
  Future<void> openInstallSettings() async => settingsOpened++;

  @override
  Future<bool> installing() async => stillInstalling;

  @override
  Future<void> install(String path) async {
    if (installFails case final code?) throw AppInstallFailure(code);
    installed.add(path);
  }

  @override
  Stream<InstallOutcome> get status => _status.stream;
}

/// The installer of this platform: Android only. Elsewhere the app does not
/// install itself.
final appInstallerProvider = Provider<AppInstaller?>(
  (ref) => !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? ChannelAppInstaller()
      : null,
);

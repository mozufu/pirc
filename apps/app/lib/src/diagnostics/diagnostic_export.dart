import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../cache/snapshot_reads.dart' show knownCapabilitiesProvider;
import '../connection/connection.dart' show isWebProvider;
import '../format.dart' show clockProvider;
import '../settings/settings_widgets.dart' show appBuild, appVersion;
import 'diagnostic_event.dart';
import 'diagnostic_storage.dart';
import 'diagnostics.dart';

/// The version of the file's shape.
const diagnosticFormat = 1;

/// The first line of an export: what made it. No address and no account.
@immutable
class DiagnosticHeader {
  const DiagnosticHeader({
    required this.appVersion,
    required this.build,
    required this.platform,
    required this.osVersion,
    required this.gatewayVersion,
    required this.apiVersion,
    required this.timeZoneOffsetMinutes,
    required this.exportedAt,
  });

  final String appVersion;
  final int build;

  /// `android`, `web` or `macos`.
  final String platform;
  final String osVersion;
  final String? gatewayVersion;

  /// The Gateway's API version, when it has answered.
  final int? apiVersion;
  final int timeZoneOffsetMinutes;

  /// Milliseconds since 1970 in UTC, as the events.
  final int exportedAt;

  static final _version = RegExp(r'^[0-9A-Za-z.+-]{1,40}$');

  Map<String, Object?> toJson() {
    final os = osVersion.replaceAll(RegExp(r'[^\x20-\x7e]'), '?');
    final gateway = gatewayVersion;
    return {
      'type': 'header',
      'format': diagnosticFormat,
      'appVersion': appVersion,
      'build': build,
      'platform': platform,
      'osVersion': os.length > 200 ? os.substring(0, 200) : os,
      'gatewayVersion': gateway != null && _version.hasMatch(gateway)
          ? gateway
          : null,
      'apiVersion': apiVersion,
      'timeZoneOffsetMinutes': timeZoneOffsetMinutes,
      'exportedAt': exportedAt,
    };
  }
}

/// The exported file: the header and then one event per line.
Uint8List diagnosticFile(
  DiagnosticHeader header,
  List<DiagnosticEvent> events,
) => utf8.encode(
  [
    for (final line in [
      header.toJson(),
      for (final event in events) event.toJson(),
    ])
      '${jsonEncode(line)}\n',
  ].join(),
);

/// `pirc-diagnostics-<date>-<time>.jsonl`, in the device's time.
String diagnosticFileName(DateTime now) {
  final local = now.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return 'pirc-diagnostics-${local.year}${two(local.month)}${two(local.day)}'
      '-${two(local.hour)}${two(local.minute)}${two(local.second)}.jsonl';
}

/// An export ready to be saved.
@immutable
class DiagnosticExport {
  const DiagnosticExport(this.name, this.bytes);

  final String name;
  final Uint8List bytes;
}

/// Builds the export of what is recorded now. Nothing is sent anywhere.
final diagnosticExportProvider = Provider<Future<DiagnosticExport> Function()>(
  (ref) => () async {
    final now = ref.read(clockProvider)();
    final capabilities = ref.read(knownCapabilitiesProvider);
    final events = await ref.read(diagnosticsProvider).record.readAll();
    return DiagnosticExport(
      diagnosticFileName(now),
      diagnosticFile(
        DiagnosticHeader(
          appVersion: appVersion,
          build: appBuild,
          platform: ref.read(isWebProvider) ? 'web' : diagnosticPlatform(),
          osVersion: diagnosticOsVersion(),
          gatewayVersion: capabilities?.serverVersion,
          apiVersion: capabilities?.apiVersion,
          timeZoneOffsetMinutes: now.toLocal().timeZoneOffset.inMinutes,
          exportedAt: now.millisecondsSinceEpoch,
        ),
        events,
      ),
    );
  },
);

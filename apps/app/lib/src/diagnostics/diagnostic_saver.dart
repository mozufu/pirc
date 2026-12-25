import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../platform/files.dart';
import 'diagnostic_export.dart';

/// Where an export went.
@immutable
class DiagnosticSaveResult {
  const DiagnosticSaveResult({this.savedName});

  /// The name the system saved it under; null where the system does not say
  /// (the share sheet and a browser download) or the user cancelled.
  final String? savedName;
}

/// Hands an export to the system, the way the app saves and shares other
/// files: the save picker on Android, `share_plus` on the Web (a download
/// where the browser cannot share it) and on macOS. It throws when that fails.
typedef DiagnosticSaver =
    Future<DiagnosticSaveResult> Function(
      DiagnosticExport export, {
      Rect? origin,
    });

final diagnosticSaverProvider = Provider<DiagnosticSaver>((ref) {
  final files = ref.watch(filesPlatformProvider);
  return (export, {origin}) async {
    if (files != null) {
      final saved = await files.save(
        export.bytes,
        name: export.name,
        // A JSON type would make Android add `.json` to the name.
        mimeType: 'application/octet-stream',
      );
      return DiagnosticSaveResult(savedName: saved);
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(export.bytes, mimeType: 'application/x-ndjson')],
        fileNameOverrides: [export.name],
        sharePositionOrigin: origin,
      ),
    );
    return const DiagnosticSaveResult();
  };
});

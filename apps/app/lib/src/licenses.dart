import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The notice of ported code for Flutter's licence page. The server releases
/// ship the same file. Loading is deferred until the page reads it.
void registerPortedCodeNotices() {
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/PORTED-NOTICES.txt');
    yield LicenseEntryWithLineBreaks(const ['Ported code'], text);
  });
}

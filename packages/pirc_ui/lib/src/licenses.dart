import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The notice of the Lucide icons for Flutter's licence page: the
/// `lucide_icons_flutter` package carries the licence of its Dart code only.
/// Loading is deferred until the page reads it.
void registerIconLicenses() {
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString(
      'packages/pirc_ui/assets/lucide-license.txt',
    );
    yield LicenseEntryWithLineBreaks(const ['Lucide icons'], text);
  });
}

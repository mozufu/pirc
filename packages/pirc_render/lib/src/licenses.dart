import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Include in the installed app, as well as in the repository, the notices
/// Flutter does not collect itself: the adapted renderer's source and the KaTeX
/// fonts of `flutter_math_fork`, whose licence is beside the fonts. Loading is
/// deferred until Flutter's license page reads them.
void registerNativeRendererLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (name, asset) in const [
      ('d3-sankey', 'd3-sankey-license.txt'),
      ('KaTeX fonts', 'katex-fonts-license.txt'),
    ]) {
      final text = await rootBundle.loadString(
        'packages/pirc_render/assets/$asset',
      );
      yield LicenseEntryWithLineBreaks([name], text);
    }
  });
}

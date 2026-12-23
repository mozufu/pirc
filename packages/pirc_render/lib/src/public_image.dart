// The image provider for remote images: the checked one where `dart:io`
// exists (Android, macOS), the browser's own under the Web rules otherwise.
export 'public_image_web.dart' if (dart.library.io) 'public_image_io.dart';

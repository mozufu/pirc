import 'package:flutter/painting.dart';

/// The one provider every remote image of the app is loaded through. The Web
/// build has no address check here: the browser loads the image, under the
/// rules the page's policy gives it, and the Web build's rules for remote
/// images arrive with the Web cutover. The Android and macOS builds use
/// `public_image_io.dart`.
ImageProvider<Object> publicNetworkImage(String url, {double scale = 1.0}) =>
    NetworkImage(url, scale: scale);

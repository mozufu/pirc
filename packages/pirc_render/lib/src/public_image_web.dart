import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:web/web.dart' as web;

/// The address a reference in content may reach on the Web, as the browser
/// resolves it, or null when content may not reach it.
///
/// Content is a message, a tool result or a file preview. The app shares its
/// origin with the Gateway, and a request there carries the user's sign-in, so
/// an address counts only when:
///
/// - it is whole by itself: it names the same place with and without the
///   page's base, so no relative or protocol-relative reference passes;
/// - its scheme is `http` or `https`, and it holds no user name or password;
/// - it is not the page's own server: the same host (a trailing dot aside) on
///   the same port, whatever the scheme.
///
/// The decision is made on what the browser's own parser answers, never on the
/// text, and the answer is what a tap opens.
Uri? publicContentAddress(String reference) {
  try {
    final alone = web.URL(reference);
    final resolved = web.URL(reference, web.document.baseURI);
    if (resolved.href != alone.href) return null;
    if (resolved.protocol != 'http:' && resolved.protocol != 'https:') {
      return null;
    }
    if (resolved.username.isNotEmpty || resolved.password.isNotEmpty) {
      return null;
    }
    final page = web.URL(web.window.location.href);
    if (_server(resolved) == _server(page)) return null;
    return Uri.parse(resolved.href);
  } catch (_) {
    // Neither the browser nor Dart reads it as an address.
    return null;
  }
}

/// The default port is empty for both schemes, so `http` and `https` of one
/// host are the same server here.
String _server(web.URL url) =>
    '${url.hostname.replaceFirst(RegExp(r'\.+$'), '')}:${url.port}';

/// The one provider every remote image of the app is loaded through, on the
/// Web: inline `data:` bytes, or an address [publicContentAddress] accepts,
/// which the browser then loads under the page's policy. Everything else fails
/// without a request. The Android and macOS builds use `public_image_io.dart`.
ImageProvider<Object> publicNetworkImage(String url, {double scale = 1.0}) {
  final uri = Uri.tryParse(url);
  if (uri != null && uri.scheme == 'data') {
    try {
      return MemoryImage(uri.data!.contentAsBytes(), scale: scale);
    } on FormatException {
      return _RefusedImage(url);
    }
  }
  final address = publicContentAddress(url);
  if (address == null) return _RefusedImage(url);
  return NetworkImage(address.toString(), scale: scale);
}

/// An image that fails at once.
class _RefusedImage extends ImageProvider<_RefusedImage> {
  const _RefusedImage(this.url);

  final String url;

  @override
  Future<_RefusedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_RefusedImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _RefusedImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    Future<ImageInfo>.error(
      StateError('Content may not load an image from "${key.url}"'),
    ),
  );

  @override
  bool operator ==(Object other) => other is _RefusedImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

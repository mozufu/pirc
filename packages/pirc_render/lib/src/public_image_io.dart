import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'public_image_fetch.dart';

/// The address content may open in a browser tab: none here, since only the
/// Web build runs in one (`public_image_web.dart`).
Uri? publicContentAddress(String reference) => null;

/// The one provider every remote image of the app is loaded through (the
/// Android and macOS builds): a message names the address, so the bytes come
/// only from a public address, with every redirect checked
/// ([PublicImageFetcher]).
ImageProvider<Object> publicNetworkImage(String url, {double scale = 1.0}) =>
    PublicNetworkImage(url, scale: scale);

class PublicNetworkImage extends ImageProvider<PublicNetworkImage> {
  const PublicNetworkImage(this.url, {this.scale = 1.0});

  final String url;
  final double scale;

  @override
  Future<PublicNetworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<PublicNetworkImage>(this);

  @override
  ImageStreamCompleter loadImage(
    PublicNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<PublicNetworkImage>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _load(
    PublicNetworkImage key,
    ImageDecoderCallback decode,
  ) async {
    try {
      final uri = Uri.tryParse(key.url);
      if (uri == null) throw const PublicImageRefused('not an address');
      final bytes = await PublicImageFetcher.shared.fetch(uri);
      if (bytes.isEmpty) throw const PublicImageRefused('an empty image');
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // As NetworkImage: a failure is not kept, the next use loads again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PublicNetworkImage && other.url == url && other.scale == scale;

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() =>
      '$runtimeType("$url", scale: ${scale.toStringAsFixed(1)})';
}

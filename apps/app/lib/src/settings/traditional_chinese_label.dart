import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// The self-hosted Noto Sans TC slices covering 繁, 體, 中 and 文 in the native
/// language name. CanvasKit picks its CJK fallback from `navigator.language`,
/// so an English browser never selects the self-hosted Noto Sans TC files.
/// Each slice gets its own family and the label falls back across them, so the
/// existing files stay readable without touching the engine or fetching from
/// another host.
const _fontRoot = '/fonts/notosanstc/v36/';
const _fontHash =
    '-nFuOG829Oofr2wohFbTp9ifNAn722rq0MXz76Cy_C8mrWSt1KeqzFVoizG-KdWhyhvKuGOf8EUcrq3YKp7nxxk';
const _labelFonts = [
  (family: 'PircNotoSansTC114', path: '$_fontRoot$_fontHash.114.woff2'),
  (family: 'PircNotoSansTC118', path: '$_fontRoot$_fontHash.118.woff2'),
  (family: 'PircNotoSansTC119', path: '$_fontRoot$_fontHash.119.woff2'),
];

Future<void>? _loadFuture;

Future<ByteData> _fetchSlice(String path) async {
  final base = Uri.base;
  final uri = base.replace(path: path, query: null, fragment: null);
  final response = await http.get(uri);
  if (response.statusCode != 200) {
    throw StateError('Font slice $path returned ${response.statusCode}');
  }
  return ByteData.sublistView(response.bodyBytes);
}

Future<void> _loadLabelFont() {
  return _loadFuture ??= () async {
    final loaders = <FontLoader>[];
    for (final font in _labelFonts) {
      final loader = FontLoader(font.family)..addFont(_fetchSlice(font.path));
      loaders.add(loader);
    }
    await Future.wait(loaders.map((loader) => loader.load()));
  }();
}

/// The native language name `繁體中文`, rendered with the self-hosted Noto
/// Sans TC slices on the Web. Native builds already have a CJK system font.
class TraditionalChineseLabel extends StatefulWidget {
  const TraditionalChineseLabel(this.text, {super.key});

  final String text;

  @override
  State<TraditionalChineseLabel> createState() =>
      _TraditionalChineseLabelState();
}

class _TraditionalChineseLabelState extends State<TraditionalChineseLabel> {
  Future<void>? _loading;

  @override
  void initState() {
    super.initState();
    if (kIsWeb) _loading = _loadLabelFont();
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb || _loading == null) return Text(widget.text);
    return FutureBuilder<void>(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) return Text(widget.text);
        if (snapshot.connectionState != ConnectionState.done) {
          return Semantics(
            label: widget.text,
            child: const ExcludeSemantics(
              child: SizedBox(width: 64, height: 20),
            ),
          );
        }
        return Text(
          widget.text,
          style: const TextStyle(
            fontFamily: 'PircNotoSansTC114',
            fontFamilyFallback: ['PircNotoSansTC118', 'PircNotoSansTC119'],
          ),
        );
      },
    );
  }
}

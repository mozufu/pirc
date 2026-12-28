import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_render/src/public_image_fetch.dart';
import 'package:pirc_render/src/remote_content_gate.dart';

import 'support/render_theme.dart';

void main() {
  setUp(() {
    PublicImageFetcher.debugShared = PublicImageFetcher(
      lookup: (_) async => [InternetAddress('93.184.216.34')],
    );
  });
  tearDown(() => PublicImageFetcher.debugShared = null);

  testWidgets('a picture that failed once loads again on a tap', (t) async {
    final requests = <String>[];
    await HttpOverrides.runZoned(() async {
      await t.pumpWidget(
        MaterialApp(
          theme: renderTestTheme(),
          home: const Scaffold(
            body: NativeRemoteImage(
              'https://img.example.test/r.png',
              alt: 'chart',
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(requests, hasLength(1));
      await t.tap(find.textContaining('Tap to try again'));
      await t.pumpAndSettle();
      expect(requests, hasLength(2));
    }, createHttpClient: (_) => _FailingHttp(requests));
  });
}

class _FailingHttp implements HttpClient {
  _FailingHttp(this.urls);
  final List<String> urls;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if ('${invocation.memberName}'.contains('Url')) {
      urls.add('${invocation.positionalArguments.last}');
      throw const SocketException('offline');
    }
    return null;
  }
}

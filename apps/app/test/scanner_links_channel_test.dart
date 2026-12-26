import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pirc_app/src/platform/links.dart';
import 'package:pirc_app/src/platform/scanner.dart';

const _address = 'https://gateway.test';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(MethodChannel channel, Future<Object?> Function(MethodCall) on) {
    messenger.setMockMethodCallHandler(channel, on);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  group('scanner channel', () {
    test('a scan answers the text, or null when closed', () async {
      final answers = <Object?>[_address, null];
      final calls = <String>[];
      answer(ChannelScanner.channel, (call) async {
        calls.add(call.method);
        return answers.removeAt(0);
      });
      const scanner = ChannelScanner();
      expect(await scanner.scan(), _address);
      expect(await scanner.scan(), isNull);
      expect(calls, ['scan', 'scan']);
    });

    test('a failure keeps only its code', () async {
      answer(
        ChannelScanner.channel,
        (call) async => throw PlatformException(
          code: 'SCAN_UNSUPPORTED',
          message: 'The scanner could not be opened',
        ),
      );
      await expectLater(
        const ChannelScanner().scan(),
        throwsA(
          isA<ScanFailure>().having((f) => f.code, 'code', 'SCAN_UNSUPPORTED'),
        ),
      );
    });
  });

  group('links channel', () {
    test('opens an address in the browser', () async {
      final calls = <MethodCall>[];
      answer(ChannelAppLinks.channel, (call) async {
        calls.add(call);
        return null;
      });
      await ChannelAppLinks().openBrowser(
        Uri.parse('https://gateway.test/?pair=p1'),
      );
      expect(calls.single.method, 'openBrowser');
      expect(calls.single.arguments, {'url': 'https://gateway.test/?pair=p1'});
    });

    test('Android and macOS use it, other platforms none', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        final container = ProviderContainer();
        addTearDown(container.dispose);
        expect(
          container.read(appLinksProvider),
          platform == TargetPlatform.android || platform == TargetPlatform.macOS
              ? isA<ChannelAppLinks>()
              : isNull,
          reason: '$platform',
        );
      }
    });
  });
}

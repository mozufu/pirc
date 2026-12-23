import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_app/src/platform/web_page.dart';
import 'package:pirc_render/pirc_render.dart';

import 'harness.dart';
import 'session_fixture.dart';

/// The Web build's renderer host for tests on the VM: the app's media
/// placeholder, [page] for the tabs, and a stand-in for the browser's address
/// rule (the real one needs a browser: public_image_web_test.dart and
/// scripts/e2e/web-bundle.mjs). A whole `http(s)` address of a host other than
/// `gateway.test` passes.
void installWebRenderHost(FakeWebPage page) {
  RenderHost.fallback = RenderHost(
    mediaBuilder: nativeLinkedMedia,
    remoteTab: RenderRemoteTab(
      address: (reference) {
        final uri = Uri.tryParse(reference);
        return uri != null &&
                const {'http', 'https'}.contains(uri.scheme) &&
                uri.host != 'gateway.test'
            ? uri
            : null;
      },
      open: page.open,
    ),
  );
}

const webPicture = 'https://images.example.test/build/coverage.png';
const webClip = 'https://media.example.test/demo.mp4';

/// An assistant reply with a picture elsewhere, one of a host with a long
/// name, one of the page's own server and a clip.
const webContentReply =
    'Here is what I found.\n\n'
    '![Coverage chart]($webPicture)\n\n'
    '![Sign-in page](https://accounts.example.com.signin.session-check.'
    'login-verification.example.test/page.png)\n\n'
    '![Saved screenshot](/api/files/screenshot.png)\n\n'
    '<video controls src="$webClip"></video>';

/// A work session whose last reply is [webContentReply].
FakeGateway webContentGateway() {
  final session = FixtureSession('joined-mid-stream.json');
  (session.snapshot['history']! as List).add({
    'role': 'assistant',
    'content': [
      {'type': 'text', 'text': webContentReply},
    ],
    'stopReason': 'stop',
    'timestamp': 5000,
  });
  return session.install();
}

/// Unfolds the reply, so all of it is on screen.
Future<void> showWholeReply(WidgetTester tester) async {
  final expand = find.byIcon(LucideIcons.chevronDown);
  if (expand.evaluate().isEmpty) return;
  await tester.tap(expand.last);
  await tester.pumpAndSettle();
}

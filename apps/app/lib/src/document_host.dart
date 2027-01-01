import 'package:flutter/foundation.dart';
import 'package:pirc_render/pirc_render.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'platform/files.dart';
import 'platform/web_page_stub.dart'
    if (dart.library.js_interop) 'platform/web_page_web.dart';

/// The renderer host on Web: no message media player, no document runtime.
/// A remote image or media of content opens in a new tab on the user's tap,
/// under the address rules of [publicContentAddress]; nothing of it loads in
/// the app's page.
///
/// Android and macOS get `document_host_io.dart` instead, through the
/// conditional import in `app.dart`, so the Web build never compiles the
/// runtime or the scripts channel.
RenderHost documentRenderHost({TargetPlatform? platform}) {
  final page = browserPage();
  return RenderHost(
    mediaBuilder: nativeLinkedMedia,
    textMenu: pircTextMenu,
    selectionMenu: pircSelectionMenu,
    remoteTab: page == null
        ? null
        : RenderRemoteTab(address: publicContentAddress, open: page.open),
  );
}

/// Closes every document script session (unpairing); nothing to close here.
Future<void> closeDocumentScripts() async {}

/// Saves the target of an `<a download>` (Android only); refused here.
Future<String?> saveDocumentLink(
  FilesPlatform files,
  String href, {
  String? download,
}) async => throw UnsupportedError('Document downloads need Android');

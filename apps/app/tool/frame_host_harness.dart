/// A Web page holding only the app's host of the frame for agent HTML
/// (DocumentFrameView), for scripts/e2e/web-frame-host.mjs: nothing in the app
/// itself opens the frame. Never part of a release.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_app/l10n/app_localizations.dart';
import 'package:pirc_app/src/document_frame.dart';
import 'package:pirc_app/src/render_bridge.dart';

/// The documents, by the `doc` query of the page's address.
const _documents = {
  'short': '<body style="margin:0"><div style="height:120px">short</div>',
  // Far taller and wider than the room, with a layer that would cover the app
  // if it could leave the frame.
  'large':
      '<body style="margin:0"><div style="width:5000px;height:5000px">large</div>'
      '<div style="position:fixed;left:-500px;top:-500px;width:5000px;'
      'height:5000px;background:red;z-index:2147483647"></div>',
};

void main() {
  runApp(
    ProviderScope(
      child: MaterialApp(
        theme: appTheme(Brightness.light),
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(40),
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 400,
                height: 300,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: DocumentFrameView(
                    html: _documents[Uri.base.queryParameters['doc']] ?? '',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

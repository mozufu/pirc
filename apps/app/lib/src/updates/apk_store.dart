import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'apk_download.dart';
import 'apk_store_stub.dart' if (dart.library.io) 'apk_store_io.dart';

/// Creates the file a downloaded update is written to, named [name], in the
/// folder [directory] (the app's private cache, from the installer). Only
/// Android has one; the Web build never gets here.
typedef ApkStore = Future<ApkSink> Function(String directory, String name);

final apkStoreProvider = Provider<ApkStore>((ref) => createApkFile);

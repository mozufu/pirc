import 'apk_download.dart';

/// No files on the Web: the app does not install itself there.
Future<ApkSink> createApkFile(String directory, String name) async =>
    throw UnsupportedError('Updating the app needs Android');

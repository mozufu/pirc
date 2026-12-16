/// Downloading this app's own update (P70): the APK of a GitHub release,
/// checked against the size and SHA-256 of the release file the Gateway
/// reported. Nothing here runs or loads the file; the installer gets it only
/// after every check passed.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;
import 'package:pirc_client/pirc_client.dart';

/// Hosts a release download may be redirected to: exactly the list
/// `pirc-release-fetch` (the updater's and the Gateway's reader) follows
/// (`REDIRECT_HOSTS` in `crates/pirc-release-fetch/src/lib.rs`). The first
/// request goes to `github.com` only; release assets then move to an asset
/// host.
const releaseAssetHosts = {
  'github.com',
  'api.github.com',
  'raw.githubusercontent.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};

/// Redirects followed at most, as in `pirc-release-fetch`.
const maxRedirects = 3;

/// No release asset of pirc is larger; a bigger `size` in a release file is
/// not trusted.
const maxApkBytes = 512 * 1024 * 1024;

/// How long the body may stall before the download fails.
const apkStallTimeout = Duration(seconds: 60);

final _tag = RegExp(r'^v[0-9A-Za-z.+-]+$');
final _apkName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}\.apk$');

/// A file name a release asset may have: letters, digits and `._+-`, ending
/// in `.apk`.
bool isApkName(String name) => _apkName.hasMatch(name);

/// The address of release asset [name] of [tag], or null for a tag or name
/// that is not plain. Always `https://github.com/mozufu/pirc/releases/…`.
Uri? releaseAssetUri(String tag, String name) {
  if (!_tag.hasMatch(tag) || !isApkName(name)) return null;
  return Uri.parse('${releasesUrlPrefix}download/$tag/$name');
}

/// Whether a redirect may be followed to [url]: https on the default port,
/// no user info, and one of [releaseAssetHosts].
bool isAllowedRedirect(Uri url) =>
    url.scheme == 'https' &&
    !url.hasPort &&
    url.userInfo.isEmpty &&
    releaseAssetHosts.contains(url.host);

/// Why a download did not produce a checked file.
enum ApkFailure {
  /// The size or name in the release file, or the tag, is not usable.
  invalid,

  /// A redirect led outside [releaseAssetHosts] (or to a plain-HTTP address).
  foreignHost,

  /// More than [maxRedirects] redirects.
  tooManyRedirects,

  /// GitHub answered with an error status.
  http,

  /// More bytes than the release file's `size`.
  tooLarge,

  /// The size or SHA-256 differs from the release file's.
  mismatch,

  /// No answer, a broken connection or a stalled one.
  network,

  /// The file could not be written.
  storage,

  /// The user cancelled.
  cancelled,
}

class ApkDownloadException implements Exception {
  const ApkDownloadException(this.failure);
  final ApkFailure failure;

  @override
  String toString() => 'ApkDownloadException(${failure.name})';
}

/// Where the downloaded bytes go: one file in the app's private cache.
abstract interface class ApkSink {
  /// The file's absolute path.
  String get path;

  Future<void> write(Uint8List bytes);

  /// Flushes and closes; the file stays.
  Future<void> close();

  /// Closes and deletes the file; harmless when it is gone.
  Future<void> discard();
}

/// Asks a running [ApkDownloader.download] to stop.
class ApkCancel {
  final _done = Completer<void>();

  bool get cancelled => _done.isCompleted;

  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// Downloads a release APK. [client] makes a client per download; it is
/// closed when the download ends. The client is never the Gateway's: no
/// device token goes anywhere near GitHub.
class ApkDownloader {
  ApkDownloader(this._client, {this.stall = apkStallTimeout});

  final http.Client Function() _client;
  final Duration stall;

  /// Downloads asset [name] of release [tag] into [sink]: at most [size]
  /// bytes, and exactly [size] bytes whose SHA-256 is [sha256] (lower-case
  /// hex). On success [sink] is closed and holds the verified file; on any
  /// failure it is discarded, and an [ApkDownloadException] says why.
  /// [onProgress] gets the bytes read so far.
  Future<void> download({
    required String tag,
    required String name,
    required int size,
    required String sha256,
    required ApkSink sink,
    void Function(int received)? onProgress,
    ApkCancel? cancel,
  }) async {
    final client = _client();
    var finished = false;
    try {
      final start = releaseAssetUri(tag, name);
      if (start == null || size <= 0 || size > maxApkBytes) {
        throw const ApkDownloadException(ApkFailure.invalid);
      }
      await _fetch(client, start, size, sha256, sink, onProgress, cancel);
      await sink.close();
      finished = true;
    } on ApkDownloadException {
      rethrow;
    } on Exception {
      throw const ApkDownloadException(ApkFailure.network);
    } finally {
      client.close();
      if (!finished) await sink.discard();
    }
  }

  Future<void> _fetch(
    http.Client client,
    Uri start,
    int size,
    String sha256,
    ApkSink sink,
    void Function(int received)? onProgress,
    ApkCancel? cancel,
  ) async {
    var url = start;
    http.StreamedResponse response;
    for (var redirects = 0; ; redirects++) {
      final request = http.Request('GET', url)
        ..followRedirects = false
        ..headers['accept'] = 'application/octet-stream'
        ..headers['user-agent'] = 'pirc-app';
      response = await _race(client.send(request), cancel);
      final status = response.statusCode;
      if (status < 300 || status >= 400) break;
      // Not read: a redirect has nothing this app needs in its body.
      unawaited(response.stream.listen((_) {}).cancel());
      if (redirects >= maxRedirects) {
        throw const ApkDownloadException(ApkFailure.tooManyRedirects);
      }
      final location = response.headers['location'];
      final next = location == null ? null : url.resolve(location);
      if (next == null) throw const ApkDownloadException(ApkFailure.http);
      if (!isAllowedRedirect(next)) {
        throw const ApkDownloadException(ApkFailure.foreignHost);
      }
      url = next;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      unawaited(response.stream.listen((_) {}).cancel());
      throw const ApkDownloadException(ApkFailure.http);
    }
    final length = response.contentLength;
    if (length != null && length > size) {
      unawaited(response.stream.listen((_) {}).cancel());
      throw const ApkDownloadException(ApkFailure.tooLarge);
    }
    final digest = _DigestCapture();
    final hasher = crypto.sha256.startChunkedConversion(digest);
    final chunks = StreamIterator(response.stream);
    var read = 0;
    try {
      while (await _race(chunks.moveNext().timeout(stall), cancel)) {
        final chunk = chunks.current;
        read += chunk.length;
        // Checked before anything is written: never more than `size` bytes.
        if (read > size) {
          throw const ApkDownloadException(ApkFailure.tooLarge);
        }
        hasher.add(chunk);
        try {
          await sink.write(
            chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
          );
        } on Exception {
          throw const ApkDownloadException(ApkFailure.storage);
        }
        onProgress?.call(read);
      }
    } finally {
      unawaited(chunks.cancel());
    }
    hasher.close();
    if (read != size || digest.value?.toString() != sha256) {
      throw const ApkDownloadException(ApkFailure.mismatch);
    }
  }

  /// [work], or a cancelled failure as soon as [cancel] fires.
  Future<T> _race<T>(Future<T> work, ApkCancel? cancel) {
    if (cancel == null) return work;
    if (cancel.cancelled) {
      unawaited(work.then<void>((_) {}, onError: (_) {}));
      return Future.error(const ApkDownloadException(ApkFailure.cancelled));
    }
    return Future.any([
      work,
      cancel._done.future.then<T>(
        (_) => throw const ApkDownloadException(ApkFailure.cancelled),
      ),
    ]);
  }
}

/// Takes the one digest a chunked hash ends with.
class _DigestCapture implements Sink<crypto.Digest> {
  crypto.Digest? value;

  @override
  void add(crypto.Digest data) => value = data;

  @override
  void close() {}
}

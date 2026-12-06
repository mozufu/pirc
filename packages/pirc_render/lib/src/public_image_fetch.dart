import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'public_address.dart';

/// Resolves a host name to its addresses.
typedef PublicAddressLookup =
    Future<List<InternetAddress>> Function(String host);

/// A remote image the app refused to fetch, and why. Nothing was sent to
/// the address it names, unless the refusal is of a response (a redirect to
/// a refused address, a body too large).
class PublicImageRefused implements Exception {
  const PublicImageRefused(this.reason);
  final String reason;

  @override
  String toString() => 'PublicImageRefused: $reason';
}

/// Fetches a remote image a message names, from public addresses only.
///
/// Per request, and again per redirect hop:
///
/// - the host is resolved here, and every address it resolves to must be a
///   public one ([isPublicAddress]); a literal address is checked as it is;
/// - the connection is made to an address that passed the check, never to a
///   second resolution of the name (the TLS name and the `Host` header stay
///   the URL's);
/// - redirects are not followed by the HTTP client: at most
///   [maxRedirects] are followed here, each target checked the same way;
/// - no environment proxy, cookies, `Referer` or credentials; the URL must be
///   `http` or `https` and carry no user info.
class PublicImageFetcher {
  PublicImageFetcher({
    PublicAddressLookup? lookup,
    bool Function(InternetAddress address)? allowed,
    this.maxRedirects = 3,
    this.maxBytes = 32 * 1024 * 1024,
    this.timeout = const Duration(seconds: 30),
  }) : _lookup = lookup ?? _systemLookup,
       _allowed = allowed ?? isPublicAddress;

  final PublicAddressLookup _lookup;
  final bool Function(InternetAddress address) _allowed;
  final int maxRedirects;
  final int maxBytes;
  final Duration timeout;

  static Future<List<InternetAddress>> _systemLookup(String host) =>
      InternetAddress.lookup(host);

  static PublicImageFetcher _shared = PublicImageFetcher();

  /// The fetcher every remote image of the app uses.
  static PublicImageFetcher get shared => _shared;

  /// Test seam: replace the shared fetcher (a lookup that needs no network).
  /// Only honored while assertions are enabled, so it cannot loosen the
  /// check in a release build.
  static set debugShared(PublicImageFetcher? fetcher) {
    assert(() {
      _shared = fetcher ?? PublicImageFetcher();
      return true;
    }());
  }

  /// The bytes of the image at [uri], or [PublicImageRefused] or an I/O
  /// error.
  Future<Uint8List> fetch(Uri uri) async {
    var current = uri;
    for (var redirects = 0; ; redirects++) {
      final addresses = await _publicAddresses(current);
      final hop = await _get(current, addresses);
      final location = hop.redirect;
      if (location == null) return hop.body;
      if (redirects >= maxRedirects) {
        throw const PublicImageRefused('too many redirects');
      }
      current = current.resolveUri(location);
    }
  }

  Future<List<InternetAddress>> _publicAddresses(Uri uri) async {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw PublicImageRefused('not an http(s) address: ${uri.scheme}');
    }
    if (uri.host.isEmpty) throw const PublicImageRefused('no host');
    if (uri.userInfo.isNotEmpty) {
      throw const PublicImageRefused('credentials in the address');
    }
    final literal = InternetAddress.tryParse(uri.host);
    final addresses = literal != null
        ? [literal]
        : await _lookup(uri.host).timeout(timeout);
    if (addresses.isEmpty) {
      throw PublicImageRefused('${uri.host} does not resolve');
    }
    for (final address in addresses) {
      if (!_allowed(address)) {
        throw PublicImageRefused('${uri.host} is not a public address');
      }
    }
    return addresses;
  }

  Future<({Uri? redirect, Uint8List body})> _get(
    Uri uri,
    List<InternetAddress> addresses,
  ) async {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(seconds: 10)
      ..connectionFactory = (url, proxyHost, proxyPort) {
        // The checked addresses, in order; the client secures the socket for
        // https itself, for the URL's host name.
        var cancelled = false;
        return Future.value(
          ConnectionTask.fromSocket(
            _connectFirst(addresses, url.port, () => cancelled),
            () => cancelled = true,
          ),
        );
      };
    try {
      return await (() async {
        final request = await client.getUrl(uri);
        request
          ..followRedirects = false
          ..persistentConnection = false
          ..headers.set(HttpHeaders.acceptHeader, 'image/*');
        final response = await request.close();
        if (response.isRedirect ||
            const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          await response.drain<void>();
          final location = response.headers.value(HttpHeaders.locationHeader);
          final target = location == null ? null : Uri.tryParse(location);
          if (target == null) {
            throw const PublicImageRefused('a redirect without a target');
          }
          return (redirect: target, body: Uint8List(0));
        }
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw PublicImageRefused('status ${response.statusCode}');
        }
        if (response.contentLength > maxBytes) {
          await response.drain<void>();
          throw const PublicImageRefused('the image is too large');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response) {
          bytes.add(chunk);
          if (bytes.length > maxBytes) {
            throw const PublicImageRefused('the image is too large');
          }
        }
        return (redirect: null, body: bytes.takeBytes());
      })().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  static Future<Socket> _connectFirst(
    List<InternetAddress> addresses,
    int port,
    bool Function() cancelled,
  ) async {
    Object? failure;
    for (final address in addresses) {
      if (cancelled()) break;
      try {
        return await Socket.connect(
          address,
          port,
          timeout: const Duration(seconds: 10),
        );
      } on Object catch (error) {
        failure = error;
      }
    }
    throw failure ?? const SocketException('connection cancelled');
  }
}

/// The release file (`pirc-release.json`, an asset of an immutable GitHub
/// Release), read strictly: it never changes after publication, so a field this
/// reader does not know is a refusal, not something to skip.
library;

import 'dart:convert';

import 'package:meta/meta.dart';

import 'index.dart' show checkFormat;
import 'version.dart';

/// Every link shown to a user starts with this (P22).
const releasesUrlPrefix = 'https://github.com/mozufu/pirc/releases/';

/// The page of one release, `…/releases/tag/<tag>`.
String releasePageUrl(String tag) => '${releasesUrlPrefix}tag/$tag';

/// State files an update's migration rewrites, so that its snapshot copies
/// them (P51).
enum ReleaseRewrite { transcripts, uploads }

@immutable
class ReleaseSchemaPath {
  const ReleaseSchemaPath({required this.target, required this.from});

  final int target;

  /// Schema numbers an update can start from.
  final List<int> from;
}

@immutable
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.platform,
    required this.sha256,
    required this.size,
  });

  final String name;
  final String platform;
  final String sha256;
  final int size;
}

@immutable
class ReleaseImage {
  const ReleaseImage({required this.name, required this.digest});

  final String name;
  final String digest;
}

@immutable
class ReleaseFile {
  const ReleaseFile({
    required this.version,
    required this.tag,
    required this.commit,
    required this.url,
    required this.apiVersion,
    required this.nodeProtocol,
    required this.gatewaySchema,
    required this.nodeSchema,
    required this.rewrites,
    required this.chromiumMinimum,
    required this.assets,
    required this.images,
  });

  final ReleaseVersion version;
  final String tag;
  final String commit;
  final String url;
  final int apiVersion;
  final int nodeProtocol;
  final ReleaseSchemaPath gatewaySchema;
  final ReleaseSchemaPath nodeSchema;
  final List<ReleaseRewrite> rewrites;

  /// The oldest host Chromium the node starts (P53).
  final String chromiumMinimum;
  final List<ReleaseAsset> assets;

  /// Any list, empty included (P47).
  final List<ReleaseImage> images;
}

final _commit = RegExp(r'^(?:[0-9a-f]{40}|[0-9a-f]{64})$');
final _sha256 = RegExp(r'^[0-9a-f]{64}$');
final _digest = RegExp(r'^sha256:[0-9a-f]{64}$');
final _chromium = RegExp(r'^(?:0|[1-9]\d{0,8})(?:\.(?:0|[1-9]\d{0,8})){0,3}$');

/// An object whose every field must be named in [allowed].
Map<String, Object?> _strictObject(
  Object? value,
  String path,
  Set<String> allowed,
) {
  if (value is! Map<String, Object?>) {
    throw invalidField('$path must be an object');
  }
  for (final key in value.keys) {
    if (!allowed.contains(key)) {
      throw ReleaseInfoException(
        ReleaseInfoErrorCode.unknownField,
        'unknown field `$key` in $path',
      );
    }
  }
  return value;
}

String _string(Map<String, Object?> map, String key, String path) {
  final value = map[key];
  if (value is String) return value;
  throw invalidField('$path.$key must be a string');
}

int _unsigned(Map<String, Object?> map, String key, String path, int max) {
  final value = map[key];
  if (value is int && value >= 0 && value <= max) return value;
  throw invalidField('$path.$key must be a whole number');
}

List<Object?> _list(Map<String, Object?> map, String key, String path) {
  final value = map[key];
  if (value is List<Object?>) return value;
  throw invalidField('$path.$key must be an array');
}

const _u32 = 4294967295;

ReleaseSchemaPath _schema(Object? value, String path) {
  final map = _strictObject(value, path, const {'target', 'from'});
  return ReleaseSchemaPath(
    target: _unsigned(map, 'target', path, _u32),
    from: [
      for (final item in _list(map, 'from', path))
        item is int && item >= 0 && item <= _u32
            ? item
            : throw invalidField('$path.from must hold whole numbers'),
    ],
  );
}

/// Reads and checks a release file text: the format, every field, the URL rule
/// and the shape of every hash. Throws [ReleaseInfoException].
ReleaseFile parseReleaseFile(String text) {
  final Object? document;
  try {
    document = jsonDecode(text);
  } on FormatException catch (error) {
    throw ReleaseInfoException(ReleaseInfoErrorCode.invalidJson, error.message);
  }
  if (document is! Map) {
    throw invalidField('the release file must be an object');
  }
  // The format comes first: a newer format may add fields this reader would
  // otherwise report as unknown.
  checkFormat(document);
  const path = 'release file';
  final map = _strictObject(document, path, const {
    'format',
    'version',
    'tag',
    'commit',
    'url',
    'apiVersion',
    'nodeProtocol',
    'schema',
    'rewrites',
    'chromiumMinimum',
    'assets',
    'images',
  });

  final versionText = _string(map, 'version', path);
  final ReleaseVersion version;
  try {
    version = ReleaseVersion.parse(versionText);
  } on FormatException catch (error) {
    throw invalidField(error.message);
  }
  final tag = _string(map, 'tag', path);
  if (tag != 'v$versionText') throw invalidField('tag must be v$versionText');
  final url = _string(map, 'url', path);
  if (url != releasePageUrl(tag)) {
    throw ReleaseInfoException(
      ReleaseInfoErrorCode.foreignUrl,
      '`$url` is not ${releasePageUrl(tag)}',
    );
  }
  final commit = _string(map, 'commit', path);
  if (!_commit.hasMatch(commit)) {
    throw invalidField('commit must be a lower-case hex commit id');
  }
  final apiVersion = _unsigned(map, 'apiVersion', path, _u32);
  final nodeProtocol = _unsigned(map, 'nodeProtocol', path, _u32);
  final schema = _strictObject(map['schema'], 'schema', const {
    'gateway',
    'node',
  });
  final gatewaySchema = _schema(schema['gateway'], 'schema.gateway');
  final nodeSchema = _schema(schema['node'], 'schema.node');
  final rewrites = <ReleaseRewrite>[];
  if (map.containsKey('rewrites')) {
    for (final item in _list(map, 'rewrites', path)) {
      rewrites.add(
        ReleaseRewrite.values.asNameMap()[item] ??
            (throw invalidField(
              'rewrites holds a value this reader does not know',
            )),
      );
    }
  }
  final chromiumMinimum = _string(map, 'chromiumMinimum', path);
  if (!_chromium.hasMatch(chromiumMinimum)) {
    throw invalidField(
      'chromiumMinimum must be a Chromium version like 131.0.6778.0',
    );
  }
  final names = <String>{};
  final assets = <ReleaseAsset>[];
  for (final item in _list(map, 'assets', path)) {
    final asset = _strictObject(item, 'asset', const {
      'name',
      'platform',
      'sha256',
      'size',
    });
    final name = _string(asset, 'name', 'asset');
    final platform = _string(asset, 'platform', 'asset');
    final sha256 = _string(asset, 'sha256', 'asset');
    final size = _unsigned(asset, 'size', 'asset', 9007199254740991);
    if (name.isEmpty || platform.isEmpty) {
      throw invalidField('an asset needs a name and a platform');
    }
    if (!_sha256.hasMatch(sha256)) {
      throw invalidField('asset $name sha256 must be 64 lower-case hex digits');
    }
    if (!names.add(name)) throw invalidField('asset $name is listed twice');
    assets.add(
      ReleaseAsset(name: name, platform: platform, sha256: sha256, size: size),
    );
  }
  final images = <ReleaseImage>[];
  for (final item in _list(map, 'images', path)) {
    final image = _strictObject(item, 'image', const {'name', 'digest'});
    final name = _string(image, 'name', 'image');
    final digest = _string(image, 'digest', 'image');
    if (name.isEmpty || !_digest.hasMatch(digest)) {
      throw invalidField(
        'image $name needs a name and a sha256:<64 hex digits> digest',
      );
    }
    images.add(ReleaseImage(name: name, digest: digest));
  }
  return ReleaseFile(
    version: version,
    tag: tag,
    commit: commit,
    url: url,
    apiVersion: apiVersion,
    nodeProtocol: nodeProtocol,
    gatewaySchema: gatewaySchema,
    nodeSchema: nodeSchema,
    rewrites: rewrites,
    chromiumMinimum: chromiumMinimum,
    assets: assets,
    images: images,
  );
}

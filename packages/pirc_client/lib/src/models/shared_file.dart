import 'package:meta/meta.dart';

import '../json.dart';

/// A file in a conversation: one that came with a message of Chat, which the
/// Gateway keeps, or one an agent handed over in Work, which its host keeps.
@immutable
class SharedFile {
  const SharedFile({
    required this.id,
    required this.name,
    this.mimeType = 'application/octet-stream',
    this.byteSize,
    this.width,
    this.height,
    this.deleted = false,
  });

  /// Null for what does not name a file.
  static SharedFile? fromJson(Object? json) {
    final id = text(field(json, 'id')) ?? text(field(json, 'uploadId'));
    final name = str(field(json, 'name'));
    if (id == null || id.isEmpty || name == null || name.isEmpty) return null;
    return SharedFile(
      id: id,
      name: name,
      mimeType: str(field(json, 'mimeType')) ?? 'application/octet-stream',
      byteSize: number(field(json, 'byteSize')),
      width: number(field(json, 'width')),
      height: number(field(json, 'height')),
      deleted: field(json, 'deleted') == true,
    );
  }

  final String id;
  final String name;
  final String mimeType;
  final int? byteSize;

  /// How large a picture is shown; only for one every client can show.
  final int? width;
  final int? height;

  /// The content is gone; the name stays.
  final bool deleted;

  bool get isPicture => !deleted && (width ?? 0) > 0 && (height ?? 0) > 0;
}

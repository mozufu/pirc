import '../api_client.dart';
import '../json.dart';
import '../transport/policy.dart';
import '../transport/transport.dart';

/// What an upload is for (`POST /api/images?role=`), and so what the Gateway
/// checks. It reads the type from the file's signature and the size from its
/// header; it never decodes a picture.
enum ImageRole {
  /// A group's or the user's picture: at most 1 MiB. Sent without a `role`,
  /// as before.
  avatar,

  /// A pot's original picture: PNG, JPEG or WebP, at most 8 MiB and at most
  /// 4096 px on either side.
  original,

  /// A pot's thumbnail, rendered by the app from the original with the
  /// stored composition: a PNG of exactly 512 x 512 px, at most 2 MiB.
  thumbnail,
}

/// `/api/images`: avatar pictures kept by the Gateway.
class ImagesApi {
  const ImagesApi(this.api);
  final ApiClient api;

  /// The path that serves an image to its owner.
  static String path(String id) => '/api/images/${Uri.encodeComponent(id)}';

  /// Stores a PNG, JPEG or WebP picture and returns its ID. [role] says what
  /// it is for (see [ImageRole]; the default is a group's or the user's
  /// picture, at most 1 MiB). A pot's `appearance.image` names the IDs of an
  /// [ImageRole.original] and an [ImageRole.thumbnail] upload. An upload no
  /// pot, group or profile uses is deleted by the Gateway after a day.
  Future<String> upload(
    List<int> bytes, {
    String contentType = 'application/octet-stream',
    ImageRole role = ImageRole.avatar,
  }) async {
    final reply = await api.json(
      ApiRequest(
        'POST',
        '/api/images',
        query: role == ImageRole.avatar ? const {} : {'role': role.name},
        bytes: bytes,
        contentType: contentType,
      ),
    );
    return text(field(reply, 'imageId')) ?? '';
  }

  /// The image bytes; throws the typed error for a non-2xx reply.
  Future<List<int>> read(String id) async =>
      checked(await api.send(ApiRequest.get(path(id)))).body;
}

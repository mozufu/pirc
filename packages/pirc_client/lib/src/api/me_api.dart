import 'package:meta/meta.dart';

import '../api_client.dart';
import '../json.dart';
import '../models/capabilities.dart';

/// The signed-in user as pots and the drawer show them.
///
/// Provisional: `/api/me` comes with M7 step 0.
@immutable
class UserProfile {
  const UserProfile({
    this.displayName = '',
    this.avatarColor = 1,
    this.avatarCustomColor,
    this.avatarImage,
    this.revision = 0,
  });

  factory UserProfile.fromJson(Object? json) => UserProfile(
    displayName: str(field(json, 'displayName')) ?? '',
    avatarColor: number(field(json, 'avatarColor')) ?? 1,
    avatarCustomColor: str(field(json, 'avatarCustomColor')),
    avatarImage: str(field(json, 'avatarImage')),
    revision: number(field(json, 'revision')) ?? 0,
  );

  /// The name pots call the user by.
  final String displayName;

  /// 1–5 (`avatar.<n>`).
  final int avatarColor;

  /// A colour of the user's own, `#RRGGBB`, shown in place of [avatarColor],
  /// which is then the nearest given one.
  final String? avatarCustomColor;

  /// An image ID for `GET /api/images/{id}`.
  final String? avatarImage;

  /// Sent back with every change; a stale one is answered 409.
  final int revision;
}

/// `GET|PATCH /api/me`. Provisional: the route comes with M7 step 0.
class MeApi {
  const MeApi(this.api);
  final ApiClient api;

  // The reply wraps the profile in `profile`.
  UserProfile _profile(Object? reply) =>
      UserProfile.fromJson(field(reply, 'profile'));

  Future<UserProfile> read() async => _profile(await api.get('/api/me'));

  /// Changes the given fields. [removeAvatarImage] sends `avatarImage: null`.
  /// [avatarColor] alone also removes the user's own colour;
  /// [avatarCustomColor] goes with the nearest given one and only to a Gateway
  /// with [Capabilities.supportsCustomColors].
  Future<UserProfile> update({
    required int revision,
    String? displayName,
    int? avatarColor,
    String? avatarCustomColor,
    String? avatarImage,
    bool removeAvatarImage = false,
  }) async {
    assert(avatarImage == null || !removeAvatarImage);
    return _profile(
      await api.patch('/api/me', {
        'revision': revision,
        'displayName': ?displayName,
        'avatarColor': ?avatarColor,
        'avatarCustomColor': ?avatarCustomColor,
        if (removeAvatarImage)
          'avatarImage': null
        else
          'avatarImage': ?avatarImage,
      }),
    );
  }
}

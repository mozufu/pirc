import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

import 'activity/activity_data.dart';
import 'activity/pov_screen.dart';
import 'chat/chat_data.dart';
import 'chat/group_info_screen.dart';
import 'chat/pot_profile_screen.dart';
import 'router.dart';
import 'work/project_screen.dart';

void _ignorePreviewTap() {}

/// A lazy visual preview for a Back destination that is not the tab's list.
///
/// Only read-only screens are returned: a project page (Work `from` a
/// project), a pot's point of view (Activity), and the profile/group-info
/// side destinations of Chat. Conversations, sessions, calendar items
/// (which can ask to skip), retire/handover pages and one-time decision
/// queries return null, so resolving a preview never pre-opens a session,
/// writes, pushes a route or opens a decision sheet.
///
/// The returned builder is not called until the pane actually needs the
/// preview. Its key matches the real destination's key so the scaffold can
/// adopt the element on commit; the scaffold mounts a preview inert (no
/// pointer, focus, semantics or tickers) until then.
WidgetBuilder? resolveBackPreview({
  required AppTab tab,
  required Uri destination,
}) {
  if (destination.path != tab.path) return null;
  final params = destination.queryParameters;
  if (params.containsKey('approval') ||
      params.containsKey('effectApproval') ||
      params.containsKey('budget')) {
    return null;
  }
  final open = params['open'];
  final side = params['side'];
  return switch (tab) {
    AppTab.work when side == null && open != null =>
      open.startsWith('project:') && open.length > 'project:'.length
          ? _projectPreview(open.substring('project:'.length))
          : null,
    AppTab.activity when side == null && open != null =>
      povPotOf(open) != null &&
              povPotOf(open)!.isNotEmpty &&
              params['thread'] == null &&
              params['work'] == null
          ? _povPreview(povPotOf(open)!)
          : null,
    AppTab.chat when side != null && open != null => switch (side) {
      profileSide when open.startsWith('pot:') && open.length > 'pot:'.length =>
        _profilePreview(open.substring('pot:'.length)),
      groupInfoSide when !open.contains(':') => _groupInfoPreview(open),
      _ => null,
    },
    _ => null,
  };
}

WidgetBuilder _projectPreview(String workspaceId) =>
    (context) => ProjectScreen(
      key: ValueKey('project:$workspaceId'),
      workspaceId: workspaceId,
      showBack:
          PircLayout.forWidth(MediaQuery.sizeOf(context).width) !=
          PircLayout.desktop,
    );

WidgetBuilder _povPreview(String potId) =>
    (context) => PovScreen(
      key: ValueKey(povKey(potId)),
      potId: potId,
      showBack:
          PircLayout.forWidth(MediaQuery.sizeOf(context).width) !=
          PircLayout.desktop,
    );

WidgetBuilder _profilePreview(String potId) =>
    (_) => PotProfileScreen(
      key: ValueKey('profile:${potChatKey(potId)}'),
      potId: potId,
      closeIcon: false,
      onClose: _ignorePreviewTap,
    );

WidgetBuilder _groupInfoPreview(String threadId) =>
    (_) => GroupInfoScreen(
      key: ValueKey('group-info:$threadId'),
      threadId: threadId,
      closeIcon: false,
      onClose: _ignorePreviewTap,
    );

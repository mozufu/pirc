import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../cache/snapshot_reads.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../leave_guard.dart';
import '../work/work_data.dart';
import 'any_color.dart';
import 'chat_data.dart';
import 'chat_list_screen.dart';
import 'group_data.dart';
import 'handover_parts.dart';
import 'new_group_screen.dart';
import 'pot_form.dart';

/// A group's info (E35): its avatar and name with "Change name and
/// avatar", the members (you, then the host and the other pots, each
/// opening its profile) with "Add or remove members", the host, and
/// Delete group. Every edit is a `PATCH` with the revision the group had
/// when the edit started; a 409 reads the group again, keeps the edit and
/// says what changed. It sits in the Chat tab's side pane (`side=group-info`).
class GroupInfoScreen extends ConsumerWidget {
  const GroupInfoScreen({
    super.key,
    required this.threadId,
    required this.onClose,
    this.closeIcon = false,
  });

  final String threadId;
  final VoidCallback onClose;

  /// An ✕ instead of Back (the right column at 1200 and wider).
  final bool closeIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final value = ref.watch(groupThreadProvider(threadId));
    final thread = value.value;
    final Widget body;
    if (thread == null) {
      final error = value.error;
      body = error is ApiError && error.status == 404
          ? Center(child: GroupNote(l10n.groupGone))
          : value.hasError
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(l10n.listFailed),
                  ...requestIdLines(shownRequestId(error)),
                  OutlinedButton(
                    onPressed: () =>
                        ref.invalidate(groupThreadProvider(threadId)),
                    child: Text(l10n.retry),
                  ),
                ],
              ),
            )
          : const Center(child: PircProgress(size: PircProgressSize.block));
    } else {
      body = SingleChildScrollView(
        key: const ValueKey('group-info-scroll'),
        padding: const EdgeInsets.only(bottom: 24),
        child: _InfoBody(thread: thread),
      );
    }
    return Scaffold(
      key: const ValueKey('group-info'),
      backgroundColor: colors['surface.grouped'],
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PircTopBar(
              title: l10n.groupInfo,
              leading: IconButton(
                tooltip: closeIcon ? l10n.close : l10n.back,
                color: colors['text.secondary'],
                onPressed: onClose,
                icon: Icon(
                  closeIcon ? LucideIcons.x : LucideIcons.chevronLeft,
                  size: PircSize.iconBar,
                ),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

class _InfoBody extends ConsumerStatefulWidget {
  const _InfoBody({required this.thread});
  final PotThread thread;

  @override
  ConsumerState<_InfoBody> createState() => _InfoBodyState();
}

class _InfoBodyState extends ConsumerState<_InfoBody> {
  PotThread get thread => widget.thread;
  bool _deleting = false;
  bool _deleteChecking = false;
  bool _deleteUnknown = false;
  ShownError? _deleteError;

  bool get _deleteBlocked => _deleting || _deleteChecking || _deleteUnknown;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    if (!mounted || _deleteBlocked) return;
    final l10n = AppLocalizations.of(context);
    final trash = ref.read(knownCapabilitiesProvider)?.keepsTrash ?? false;
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.groupDeleteTitle(thread.name),
      message: trash ? l10n.groupDeleteTrashBody : l10n.groupDeleteBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.delete,
      confirmKey: const ValueKey('confirm-delete-group'),
      danger: true,
    );
    if (sure != true || !mounted || !context.mounted || _deleteBlocked) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _deleting = true;
      _deleteUnknown = false;
      _deleteError = null;
    });
    try {
      await ThreadsApi(api).delete(thread.id);
      if (!mounted) return;
      ref.invalidate(threadsProvider);
      if (context.mounted) {
        if (trash) showPircToast(context, l10n.trashMoved(thread.name));
        context.go('/chat');
      }
    } on PircException catch (error) {
      if (!mounted) return;
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) return;
      if (!context.mounted) return;
      final strings = AppLocalizations.of(context);
      final unknown = error is TransportException;
      setState(() {
        _deleteUnknown = unknown;
        _deleteError = ShownError.of(
          error,
          unknown
              ? strings.groupDeleteUnknown
              : strings.actionFailed(error.message),
        );
      });
      ref.invalidate(groupThreadProvider(thread.id));
      ref.invalidate(threadsProvider);
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  /// Only reads the group's current state; never deletes it again. A group
  /// that is not there was deleted; otherwise the unknown delete and its
  /// notice stay until a read succeeds.
  Future<void> _checkDelete() async {
    if (!mounted || _deleteChecking) return;
    setState(() => _deleteChecking = true);
    ref.invalidate(groupThreadProvider(thread.id));
    ref.invalidate(threadsProvider);
    try {
      await ref.read(groupThreadProvider(thread.id).future);
      if (!mounted) return;
      setState(() {
        _deleteUnknown = false;
        _deleteError = null;
      });
    } on PircException catch (error) {
      if (mounted && error is ApiError && error.status == 404) {
        ref.invalidate(threadsProvider);
        context.go('/chat');
      }
      // Keep the unknown delete and Check status available for another read.
    } finally {
      if (mounted) setState(() => _deleteChecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final pots = ref.watch(potsProvider).value ?? const <PotSummary>[];
    final members = groupMembers(thread, pots);
    final full = watchFullPots(ref, [for (final p in members) p.id]);
    final host = members.where((p) => p.id == thread.hostPotId).firstOrNull;
    final chevron = Icon(
      LucideIcons.chevronRight,
      size: 16,
      color: colors['text.faint'],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            spacing: 4,
            children: [
              GroupThreadAvatar.of(
                thread,
                members: members,
                size: AvatarSize.lg,
                ring: colors['surface.grouped'],
              ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  thread.name,
                  key: const ValueKey('group-info-name'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: PircType.titleHero.size,
                    height: 30 / PircType.titleHero.size,
                    fontWeight: FontWeight.w600,
                    color: colors['text.primary'],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton(
                  key: const ValueKey('group-edit-look'),
                  onPressed: () => _showSheet(
                    context,
                    title: l10n.groupEditLook,
                    builder: (_) =>
                        _LookSheet(thread: thread, members: members),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors['surface.layer'],
                    foregroundColor: colors['text.primary'],
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: const StadiumBorder(),
                    textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontSize: PircType.buttonSmall.size,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  child: Text(l10n.groupEditLook),
                ),
              ),
            ],
          ),
        ),
        GroupLabel(l10n.groupMembersCount(members.length + 1)),
        GroupedList(
          key: const ValueKey('group-info-members'),
          children: [
            GroupedRow(
              leading: Avatar(
                name: l10n.handoverMeAvatar,
                me: true,
                size: AvatarSize.md,
              ),
              title: l10n.chatAuthorYou,
              subtitle: l10n.groupYouDetail,
              wrapSubtitle: true,
            ),
            for (final pot in members)
              GroupedRow(
                key: ValueKey('group-member-${pot.id}'),
                leading: PotAvatar(
                  pot: pot,
                  size: AvatarSize.md,
                  surface: PotSurface.group,
                ),
                titleWidget: Row(
                  spacing: 6,
                  children: [
                    Flexible(
                      child: Text(
                        pot.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    if (pot.id == thread.hostPotId) HostTag(l10n.groupHostTag),
                  ],
                ),
                subtitle: [
                  if (pot.intro.isNotEmpty) pot.intro,
                  potReachBudgetLine(l10n, pot, full[pot.id]),
                ].where((s) => s.isNotEmpty).join(' · '),
                wrapSubtitle: true,
                trailing: chevron,
                onTap: () => context.go(potProfileLocation(pot.id)),
              ),
            GroupedRow(
              key: const ValueKey('group-edit-members'),
              onTap: () => _showSheet(
                context,
                title: l10n.groupMembers,
                builder: (_) => _MembersSheet(thread: thread),
              ),
              titleWidget: Row(
                spacing: 6,
                children: [
                  Icon(
                    LucideIcons.plus,
                    size: 18,
                    color: colors['accent.pressed'],
                  ),
                  Flexible(
                    child: Text(
                      l10n.groupEditMembers,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colors['accent.pressed'],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        GroupNote(l10n.groupPermissionsNote),
        GroupLabel(l10n.settings),
        GroupedList(
          children: [
            GroupedRow(
              key: const ValueKey('group-edit-host'),
              title: l10n.groupHost,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Text(
                    host?.name ?? l10n.groupNoHost,
                    style: TextStyle(
                      fontSize: PircType.row.size,
                      color: colors['text.muted'],
                    ),
                  ),
                  chevron,
                ],
              ),
              onTap: () => _showSheet(
                context,
                title: l10n.groupHost,
                builder: (_) => _HostSheet(thread: thread, members: members),
              ),
            ),
          ],
        ),
        if (_deleteError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('group-delete-error'),
              tone: _deleteUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _deleteError!.text,
              reference: requestReference(context, _deleteError!.requestId),
              actionLabel: _deleteUnknown ? l10n.checkStatus : l10n.retry,
              actionKey: const ValueKey('group-delete-action'),
              onAction: _deleteUnknown
                  ? (_deleteChecking ? null : _checkDelete)
                  : (_deleting ? null : () => _delete(context, ref)),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
          child: FilledButton(
            key: const ValueKey('group-delete'),
            onPressed: _deleteBlocked ? null : () => _delete(context, ref),
            style: FilledButton.styleFrom(
              backgroundColor: colors['status.dangerSoft'],
              foregroundColor: colors['status.danger'],
              minimumSize: const Size.fromHeight(44),
              shape: const StadiumBorder(),
              textStyle: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(fontSize: PircType.button.size),
            ),
            child: Text(l10n.groupDelete),
          ),
        ),
        GroupNote(
          l10n.groupDeleteNote,
          textAlign: TextAlign.center,
          padding: const EdgeInsets.symmetric(horizontal: 32),
        ),
      ],
    );
  }
}

Future<void> _showSheet(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
}) => showPircSheet<void>(
  context,
  title: title,
  grouped: true,
  maxHeightRatio: 0.85,
  contentPadding: const EdgeInsets.only(bottom: PircSpacing.stackSm),
  builder: builder,
);

/// Saving an edit of a group: the group the edit started from, the refusal
/// or conflict to show, and the sheet around the fields.
abstract class _EditState<T extends ConsumerStatefulWidget>
    extends ConsumerState<T> {
  /// The group as the sheet was opened with it. The widget's own thread
  /// follows other devices' saves whenever the sheet is built again.
  PotThread get opened;

  /// What the edit is compared with: [opened], or after a 409 the group
  /// read again. The next save sends its revision.
  late PotThread start;
  bool _busy = false;
  ShownError? _error;
  bool _conflict = false;

  /// Saved; the sheet is on its way out.
  bool _done = false;

  /// What another device changed, one line each.
  List<String> _changes = const [];

  @override
  void initState() {
    super.initState();
    start = opened;
  }

  /// Take [now] for every field the user has not edited since [start].
  void rebase(PotThread now);

  List<String> _describe(PotThread now) {
    final l10n = AppLocalizations.of(context);
    final pots = readPots(ref);
    String name(String? id) =>
        pots.where((p) => p.id == id).firstOrNull?.name ?? l10n.groupNoHost;
    return [
      if (now.name != start.name) l10n.groupChangedName(now.name),
      if (avatarColorOfThread(now) != avatarColorOfThread(start) ||
          now.avatarImage != start.avatarImage)
        l10n.groupChangedAvatar,
      if (!setEquals(now.pots.toSet(), start.pots.toSet()))
        l10n.groupChangedMembers(
          [
            for (final id in inPotOrder(now.pots, pots)) name(id),
          ].join(l10n.potListSeparator),
        ),
      if (now.hostPotId != start.hostPotId)
        l10n.groupChangedHost(name(now.hostPotId)),
    ];
  }

  /// What [save] would change; Save is enabled while it is true.
  bool get changed;

  /// The local problem that keeps Save from sending, if any.
  String? get problem => null;

  Future<PotThread> patch(ThreadsApi threads, int revision);

  Future<void> save() async {
    if (!mounted) return;
    final api = ref.read(apiProvider);
    if (api == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final threads = ThreadsApi(api);
    try {
      await patch(threads, start.revision);
      if (!mounted) return;
      ref.invalidate(groupThreadProvider(start.id));
      ref.invalidate(threadsProvider);
      _done = true;
      Navigator.pop(context);
    } on PircException catch (error) {
      if (!mounted) return;
      if (error is ApiError && error.status == 409) {
        // Another device changed the group: keep the edit, take what else
        // changed, and say so.
        try {
          final now = await threads.read(start.id);
          if (!mounted) return;
          _changes = _describe(now);
          rebase(now);
          start = now;
        } on PircException {
          if (!mounted) return;
          // The next save answers 409 again and reads once more.
        }
        ref.invalidate(groupThreadProvider(start.id));
        ref.invalidate(threadsProvider);
        setState(() {
          _busy = false;
          _conflict = true;
        });
        return;
      }
      setState(() {
        _busy = false;
        _conflict = false;
        _error = ShownError.of(error);
      });
    }
  }

  Widget sheet({required List<Widget> children, String? note}) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final problem = this.problem;
    return LeaveGuard(
      unsaved: changed && !_done,
      onSave: () async {
        if (this.problem == null && !_busy) await save();
        return _done;
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_conflict)
            Container(
              key: const ValueKey('group-conflict'),
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: colors['status.warningSoft'],
                borderRadius: BorderRadius.circular(PircRadius.md),
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(
                  fontSize: PircType.meta.size,
                  height: 20 / PircType.meta.size,
                  color: colors['text.warning'],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l10n.groupConflict),
                    for (final change in _changes) Text(change),
                  ],
                ),
              ),
            ),
          if (_error != null)
            ErrorBox(
              _error!.text,
              requestId: _error!.requestId,
              key: const ValueKey('group-edit-error'),
            ),
          ...children,
          if (problem != null)
            GroupNote(
              problem,
              error: true,
              key: const ValueKey('group-edit-problem'),
            ),
          if (note != null) GroupNote(note),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: FilledButton(
              key: const ValueKey('group-edit-save'),
              style: inkButtonStyle(context),
              onPressed: _busy || !changed || problem != null ? null : save,
              child: Text(l10n.save),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Change name and avatar": the name and the avatar (faces, a colour or
/// a picture).
class _LookSheet extends ConsumerStatefulWidget {
  const _LookSheet({required this.thread, required this.members});
  final PotThread thread;
  final List<PotSummary> members;

  @override
  ConsumerState<_LookSheet> createState() => _LookSheetState();
}

class _LookSheetState extends _EditState<_LookSheet> {
  @override
  PotThread get opened => widget.thread;

  late final _name = TextEditingController(text: start.name);
  late AvatarColor? _color = avatarColorOfThread(start);
  late String? _image = start.avatarImage;
  Uint8List? _bytes;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  void rebase(PotThread now) {
    if (_name.text.trim() == start.name) _name.text = now.name;
    if (_color == avatarColorOfThread(start)) {
      _color = avatarColorOfThread(now);
    }
    if (_image == start.avatarImage) {
      _image = now.avatarImage;
      _bytes = null;
    }
  }

  @override
  bool get changed =>
      _name.text.trim() != start.name ||
      _color != avatarColorOfThread(start) ||
      _image != start.avatarImage;

  @override
  String? get problem {
    final issues = groupIssues(
      name: _name.text,
      members: start.pots,
      host: start.pots.firstOrNull,
    );
    for (final issue in [GroupIssue.nameMissing, GroupIssue.nameTooLong]) {
      if (issues.contains(issue)) {
        return groupIssueText(AppLocalizations.of(context), issue);
      }
    }
    return null;
  }

  @override
  Future<PotThread> patch(ThreadsApi threads, int revision) {
    final name = _name.text.trim();
    final color = _color != avatarColorOfThread(start) ? _color : null;
    return threads.update(
      start.id,
      revision: revision,
      name: name != start.name ? name : null,
      avatarColor: color?.given,
      avatarCustomColor: color?.own,
      removeAvatarColor: _color == null && start.avatarColor != null,
      avatarImage: _image != start.avatarImage ? _image : null,
      removeAvatarImage: _image == null && start.avatarImage != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    return sheet(
      children: [
        Center(
          child: GroupThreadAvatar(
            name: _name.text.trim(),
            members: widget.members,
            color: _color,
            image: _image,
            picture: avatarPicture(ref, _image, _bytes),
            size: AvatarSize.lg,
            ring: colors['surface.grouped'],
          ),
        ),
        AvatarPicker(
          name: _name.text.trim(),
          color: _color,
          image: _image,
          bytes: _bytes,
          note: l10n.groupAvatarNote,
          leading: [
            FacesSwatch(
              selected: _color == null,
              onTap: () => setState(() => _color = null),
            ),
          ],
          onColor: (color) => setState(() => _color = color),
          onPicture: (id, bytes) => setState(() {
            _image = id;
            _bytes = bytes;
          }),
        ),
        GroupLabel(l10n.groupName),
        GroupedList(
          children: [
            FormInputRow(
              field: TextField(
                contextMenuBuilder: pircTextMenu,
                key: const ValueKey('group-edit-name'),
                controller: _name,
                onChanged: (_) => setState(() {}),
                style: formFieldStyle(context, size: PircType.input.size),
                decoration: plainField(context, l10n.groupNameHint),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// "Add or remove members": every pot that is not archived (and any
/// member that is), ticked when a member; the host stays.
class _MembersSheet extends ConsumerStatefulWidget {
  const _MembersSheet({required this.thread});
  final PotThread thread;

  @override
  ConsumerState<_MembersSheet> createState() => _MembersSheetState();
}

class _MembersSheetState extends _EditState<_MembersSheet> {
  @override
  PotThread get opened => widget.thread;

  late final Set<String> _members = {...opened.pots};

  List<String> get _ordered => inPotOrder(_members, readPots(ref));

  /// What the user ticked and unticked is applied to the new members.
  @override
  void rebase(PotThread now) {
    final added = _members.difference(start.pots.toSet());
    final removed = start.pots.toSet().difference(_members);
    _members
      ..clear()
      ..addAll(now.pots)
      ..addAll(added)
      ..removeAll(removed);
    if (now.hostPotId case final host?) _members.add(host);
  }

  @override
  bool get changed =>
      _members.length != start.pots.length || !_members.containsAll(start.pots);

  @override
  String? get problem =>
      _members.length < groupMinMembers || _members.length > groupMaxMembers
      ? AppLocalizations.of(context).groupMemberRule
      : null;

  @override
  Future<PotThread> patch(ThreadsApi threads, int revision) =>
      threads.update(start.id, revision: revision, memberPotIds: _ordered);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pots = [
      for (final pot in ref.watch(potsProvider).value ?? const <PotSummary>[])
        if (pot.state != 'archived' || start.pots.contains(pot.id)) pot,
    ];
    final full = watchFullPots(ref, [for (final p in pots) p.id]);
    final atMost = _members.length >= groupMaxMembers;
    return sheet(
      children: [
        const SizedBox(height: 8),
        GroupedList(
          key: const ValueKey('group-members-sheet'),
          children: [
            for (final pot in pots)
              MemberCheckRow(
                key: ValueKey('member-${pot.id}'),
                pot: pot,
                subtitle: pot.id == start.hostPotId
                    ? l10n.groupHostStays
                    : potMemberLine(l10n, pot, full[pot.id]),
                value: _members.contains(pot.id),
                onChanged:
                    pot.id == start.hostPotId ||
                        (atMost && !_members.contains(pot.id))
                    ? null
                    : () => setState(() {
                        if (!_members.remove(pot.id)) _members.add(pot.id);
                      }),
              ),
          ],
        ),
      ],
    );
  }
}

/// The host: one of the members.
class _HostSheet extends ConsumerStatefulWidget {
  const _HostSheet({required this.thread, required this.members});
  final PotThread thread;
  final List<PotSummary> members;

  @override
  ConsumerState<_HostSheet> createState() => _HostSheetState();
}

class _HostSheetState extends _EditState<_HostSheet> {
  @override
  PotThread get opened => widget.thread;

  late String? _host = opened.hostPotId;

  @override
  void rebase(PotThread now) {
    if (_host == start.hostPotId || !now.pots.contains(_host)) {
      _host = now.hostPotId;
    }
  }

  @override
  bool get changed => _host != null && _host != start.hostPotId;

  @override
  Future<PotThread> patch(ThreadsApi threads, int revision) =>
      threads.update(start.id, revision: revision, hostPotId: _host);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final full = watchFullPots(ref, [for (final p in widget.members) p.id]);
    return sheet(
      note: l10n.groupHostNote,
      children: [
        const SizedBox(height: 8),
        GroupedList(
          key: const ValueKey('group-host-sheet'),
          children: [
            for (final pot in widget.members)
              RadioRow(
                key: ValueKey('host-${pot.id}'),
                title: pot.name,
                subtitle: potMemberLine(l10n, pot, full[pot.id]),
                selected: _host == pot.id,
                onTap: () => setState(() => _host = pot.id),
              ),
          ],
        ),
      ],
    );
  }
}

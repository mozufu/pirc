import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../chat/chat_data.dart';
import '../composer/attachment_strip.dart' show MiddleEllipsis, fileTypeIcon;
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../files/files_banner.dart';
import '../files/save_button.dart';
import '../files/shared_files.dart';
import '../format.dart';
import '../list_ui.dart';
import '../message_search.dart';
import '../work/work_side.dart';
import 'settings_widgets.dart';

/// Where the listed files are: in all of Chat, in one conversation of it, or
/// in Work on one host.
typedef FilesPlace = ({String? thread, String? node});

typedef FilesQuery = ({
  FilesPlace place,
  String search,
  FileKind? kind,
  FileOrder order,
});

/// How often an empty page of a host, whose files belong to conversations the
/// user does not see, is passed over at once.
const _emptyPages = 5;

Future<ListedFiles> _read(
  ApiClient api,
  FilesQuery query, {
  String? after,
}) async {
  final files = FilesApi(api);
  for (var at = 1; ; at++) {
    final page = query.place.node == null
        ? await files.ofChat(
            thread: query.place.thread,
            search: query.search,
            kind: query.kind,
            order: query.order,
            after: after,
          )
        : await files.ofHost(
            query.place.node!,
            search: query.search,
            kind: query.kind,
            order: query.order,
            after: after,
          );
    if (page.files.isNotEmpty || page.next == null || at == _emptyPages) {
      return page;
    }
    after = page.next;
  }
}

final _filesProvider = FutureProvider.autoDispose
    .family<ListedFiles, FilesQuery>(
      (ref, query) => _read(requireApi(ref), query),
      retry: (_, _) => null,
    );

/// Settings → Data → Files (P91): every file that was sent, and how much those
/// of Chat may take.
class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key});

  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  FilesQuery _query = (
    place: (thread: null, node: null),
    search: '',
    kind: null,
    order: FileOrder.newest,
  );
  final _search = TextEditingController();
  Timer? _typing;

  // The pages after the first.
  List<ListedFile> _later = const [];
  String? _next;
  bool _loadingMore = false;
  bool _busy = false;
  ShownError? _error;

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _ask(FilesQuery query) {
    if (query == _query) return;
    setState(() {
      _query = query;
      _later = const [];
      _next = null;
      _loadingMore = false;
      _error = null;
    });
  }

  void _typed(String _) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      _ask((
        place: _query.place,
        search: _search.text.trim(),
        kind: _query.kind,
        order: _query.order,
      ));
    });
  }

  Future<void> _more(String after) async {
    final api = ref.read(apiProvider);
    if (api == null || _loadingMore) return;
    final query = _query;
    setState(() {
      _loadingMore = true;
      _error = null;
    });
    try {
      final page = await _read(api, query, after: after);
      if (!mounted || query != _query) return;
      setState(() {
        _later = [..._later, ...page.files];
        _next = page.next;
      });
    } on PircException catch (error) {
      if (mounted && query == _query) _failed(error);
    } finally {
      if (mounted && query == _query) setState(() => _loadingMore = false);
    }
  }

  void _failed(PircException error) {
    if (ref.read(connectionProvider.notifier).report(error)) return;
    if (!mounted) return;
    setState(
      () => _error = ShownError.of(
        error,
        AppLocalizations.of(context).actionFailed(error.message),
      ),
    );
  }

  /// Runs [change] once; its failure shows above the list.
  Future<void> _run(Future<void> Function(FilesApi api) change) async {
    final api = ref.read(apiProvider);
    if (api == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await change(FilesApi(api));
      if (!mounted) return;
      PircHaptics.light(context);
    } on PircException catch (error) {
      if (!mounted) return;
      PircHaptics.light(context);
      _failed(error);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        ref.invalidate(fileSpaceProvider);
      }
    }
  }

  Future<void> _delete(ListedFile listed) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    final sure = await showPircConfirmSheet(
      context,
      title: l10n.fileDeleteTitle(listed.file.name),
      message: l10n.fileDeleteBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.delete,
      confirmKey: const ValueKey('confirm-file-delete'),
      danger: true,
    );
    if (!sure || !mounted) return;
    await _run((api) async {
      await api.delete(listed.file.id);
      if (!mounted) return;
      setState(() {
        _later = const [];
        _next = null;
      });
      ref.invalidate(_filesProvider);
      showPircToast(context, l10n.fileDeletedNamed(listed.file.name));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final chats = ref.watch(chatListProvider).value?.all ?? const [];
    final chatOf = {
      for (final chat in chats)
        if (chat.thread case final thread?) thread.id: chat,
    };
    final first = ref.watch(_filesProvider(_query));
    final page = first.value;
    final next = _later.isEmpty && _next == null ? page?.next : _next;
    final files = [...?page?.files, ..._later];
    return SettingsPage(
      title: l10n.filesPageTitle,
      children: [
        ..._space(l10n),
        _filters(l10n, chatOf),
        if (_error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: PircInlineNotice(
              key: const ValueKey('files-error'),
              tone: PircInlineNoticeTone.danger,
              text: [
                error.text,
                if (error.requestId case final id?) l10n.requestIdLabel(id),
              ].join('\n'),
            ),
          ),
        if (page == null)
          if (first case AsyncError(:final error))
            SettingsErrorState(
              message: l10n.listFailed,
              detail: '$error',
              requestId: shownRequestId(error),
              retryLabel: l10n.retry,
              onRetry: () => ref.invalidate(_filesProvider(_query)),
            )
          else
            const SettingsLoading()
        else if (files.isEmpty && next == null)
          PircListEmpty(
            key: const ValueKey('files-empty'),
            _query.search.isEmpty &&
                    _query.kind == null &&
                    _query.place.thread == null
                ? l10n.filesNone
                : l10n.filesNoneFound,
          )
        else ...[
          if (files.isNotEmpty)
            GroupedList(
              key: const ValueKey('files-list'),
              children: [for (final file in files) _row(l10n, file, chatOf)],
            ),
          if (next != null)
            Padding(
              padding: const EdgeInsets.only(top: PircSpacing.stackMd),
              child: Center(
                child: TextButton(
                  key: const ValueKey('files-more'),
                  onPressed: _loadingMore ? null : () => _more(next),
                  child: Text(l10n.filesMore),
                ),
              ),
            ),
        ],
        if (_query.place.node != null)
          GroupNote(
            l10n.filesWorkNote,
            padding: const EdgeInsets.fromLTRB(32, 12, 32, 12),
          ),
      ],
    );
  }

  List<Widget> _space(AppLocalizations l10n) {
    final space = ref.watch(fileSpaceProvider).value;
    if (space == null || space.maxBytes <= 0) return const [];
    final full = space.usedBytes >= space.maxBytes;
    final limits = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.filesPage.extra),
    );
    const gib = 1024 * 1024 * 1024;
    final least = (limits?['minBytes'] as num?)?.toInt() ?? gib;
    final most = (limits?['maxBytes'] as num?)?.toInt() ?? 1024 * gib;
    final sizes = {
      for (final size in const [1, 2, 5, 10, 20, 50, 100, 200, 500])
        if (size * gib >= least && size * gib <= most) size * gib,
      space.maxBytes,
    }.toList()..sort();
    final colors = PircColorTokens.of(context);
    return [
      GroupLabel(l10n.filesSpace),
      GroupedList(
        children: [
          GroupedRow(
            key: const ValueKey('files-space'),
            title: l10n.filesSpaceUsed(
              formatBytes(space.usedBytes),
              formatBytes(space.maxBytes),
            ),
            subtitleWidget: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: PircSpacing.stackSm),
                ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: (space.usedBytes / space.maxBytes).clamp(0, 1),
                    color: full
                        ? colors['status.danger']
                        : space.level > 0
                        ? colors['status.warning']
                        : null,
                  ),
                ),
                if (space.trashBytes > 0) ...[
                  const SizedBox(height: PircSpacing.stackSm),
                  Text(
                    l10n.filesSpaceTrash(formatBytes(space.trashBytes)),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors['text.muted'],
                    ),
                  ),
                ],
              ],
            ),
          ),
          SettingsControlRow(
            title: l10n.filesSpaceMax,
            control: PircSelectField<int>(
              key: const ValueKey('files-space-max'),
              variant: PircSelectFieldVariant.settings,
              semanticLabel: l10n.filesSpaceMax,
              title: l10n.filesSpaceMax,
              enabled: !_busy,
              value: space.maxBytes,
              options: [
                for (final size in sizes)
                  PircSelectOption(
                    value: size,
                    label: size % gib == 0
                        ? '${size ~/ gib} GB'
                        : formatBytes(size),
                  ),
              ],
              onChanged: (size) => _run((api) => api.setSpace(size)),
            ),
          ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: space.level == 0 && !full
            ? GroupNote(
                l10n.filesSpaceNothingRemoved,
                padding: const EdgeInsets.symmetric(horizontal: 16),
              )
            : PircInlineNotice(
                key: const ValueKey('files-space-notice'),
                tone: full
                    ? PircInlineNoticeTone.danger
                    : PircInlineNoticeTone.warning,
                text: full
                    ? l10n.filesSpaceFull
                    : '${l10n.filesSpaceLevel(space.level)}\n'
                          '${l10n.filesSpaceNothingRemoved}',
              ),
      ),
      const SizedBox(height: PircSpacing.stackLg),
    ];
  }

  Widget _filters(AppLocalizations l10n, Map<String, ChatEntry> chatOf) {
    const everywhere = (thread: null, node: null);
    final inChats =
        ref
            .watch(
              _filesProvider((
                place: everywhere,
                search: '',
                kind: null,
                order: FileOrder.newest,
              )),
            )
            .value
            ?.chats ??
        const <ChatFilesOf>[];
    final hosts = [
      for (final node in ref.watch(nodesProvider).value ?? const <NodeInfo>[])
        if (node.online) node.id,
    ];
    final places = [
      PircSelectOption<FilesPlace>(
        value: everywhere,
        label: l10n.filesAllChats,
        icon: LucideIcons.messagesSquare,
      ),
      for (final chat in inChats)
        if (chatOf[chat.threadId] case final entry?)
          PircSelectOption<FilesPlace>(
            value: (thread: chat.threadId, node: null),
            label: entry.name,
            subtitle: l10n.filesInChat(chat.files, formatBytes(chat.bytes)),
            icon: entry is GroupChat
                ? LucideIcons.users
                : LucideIcons.messageCircle,
          ),
      for (final (index, host) in hosts.indexed)
        PircSelectOption<FilesPlace>(
          value: (thread: null, node: host),
          label: l10n.filesWorkOn(host),
          icon: LucideIcons.briefcase,
          dividerBefore: index == 0,
        ),
    ];
    // A conversation or host that is gone meanwhile stays named.
    if (!places.any((place) => place.value == _query.place)) {
      places.add(
        PircSelectOption(
          value: _query.place,
          label: _query.place.node == null
              ? chatOf[_query.place.thread]?.name ?? l10n.filesOneChat
              : l10n.filesWorkOn(_query.place.node!),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          TextField(
            key: const ValueKey('files-search'),
            contextMenuBuilder: pircTextMenu,
            controller: _search,
            onChanged: _typed,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: l10n.filesSearch,
              fillColor: PircColorTokens.of(context)['surface.layer'],
              prefixIcon: const Icon(
                LucideIcons.search,
                size: PircSize.iconRow,
              ),
            ),
          ),
          Wrap(
            spacing: PircSpacing.stackSm,
            runSpacing: PircSpacing.stackSm,
            children: [
              PircSelectField<FilesPlace>(
                key: const ValueKey('files-place'),
                variant: PircSelectFieldVariant.pill,
                semanticLabel: l10n.filesPlace,
                title: l10n.filesPlace,
                value: _query.place,
                options: places,
                onChanged: (place) => _ask((
                  place: place,
                  search: _query.search,
                  kind: _query.kind,
                  order: _query.order,
                )),
              ),
              PircSelectField<FileKind?>(
                key: const ValueKey('files-kind'),
                variant: PircSelectFieldVariant.pill,
                semanticLabel: l10n.filesKind,
                title: l10n.filesKind,
                value: _query.kind,
                options: [
                  for (final kind in [null, ...FileKind.values])
                    PircSelectOption(
                      value: kind,
                      label: switch (kind) {
                        null => l10n.filesKindAll,
                        FileKind.image => l10n.filesKindImage,
                        FileKind.video => l10n.filesKindVideo,
                        FileKind.audio => l10n.filesKindAudio,
                        FileKind.other => l10n.filesKindOther,
                      },
                    ),
                ],
                onChanged: (kind) => _ask((
                  place: _query.place,
                  search: _query.search,
                  kind: kind,
                  order: _query.order,
                )),
              ),
              PircSelectField<FileOrder>(
                key: const ValueKey('files-order'),
                variant: PircSelectFieldVariant.pill,
                semanticLabel: l10n.filesOrder,
                title: l10n.filesOrder,
                value: _query.order,
                options: [
                  PircSelectOption(
                    value: FileOrder.newest,
                    label: l10n.filesOrderNewest,
                  ),
                  PircSelectOption(
                    value: FileOrder.largest,
                    label: l10n.filesOrderLargest,
                  ),
                ],
                onChanged: (order) => _ask((
                  place: _query.place,
                  search: _query.search,
                  kind: _query.kind,
                  order: order,
                )),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _row(
    AppLocalizations l10n,
    ListedFile listed,
    Map<String, ChatEntry> chatOf,
  ) {
    final file = listed.file;
    final session = listed.sessionId;
    final chat = chatOf[listed.threadId];
    final message = listed.messageId;
    final VoidCallback? show = session != null
        ? () => context.go(workLocation(session))
        : chat != null && message != null
        ? () {
            ref.read(wantedMessageProvider.notifier).show(chat.key, message);
            context.go(chatLocation(chat.key));
          }
        : null;
    final placed = session != null
        ? PlacedFile.work(session, file)
        : PlacedFile.chat(listed.threadId!, file);
    return SettingsControlRow(
      key: ValueKey('file-${file.id}'),
      leading: SettingsLeadingIcon(fileTypeIcon(file.mimeType)),
      titleWidget: MiddleEllipsis(
        file.name,
        maxLines: 1,
        style: Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
      ),
      subtitle: [
        if (file.byteSize case final size?) formatBytes(size),
        clockTime(context, listed.createdAt, now: ref.read(clockProvider)()),
        ?listed.sessionName ?? chat?.name,
      ].join(' · '),
      onTap: show,
      control: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SaveButton(item: placed.save),
          if (show != null || session == null)
            PircActionMenu<VoidCallback>(
              key: ValueKey('file-menu-${file.id}'),
              icon: LucideIcons.ellipsis,
              tooltip: l10n.fileMenu(file.name),
              enabled: !_busy,
              items: [
                if (show != null)
                  PircSelectOption(
                    value: show,
                    label: session != null
                        ? l10n.fileShowWork
                        : l10n.fileShowMessage,
                    icon: LucideIcons.messageSquare,
                  ),
                if (session == null)
                  PircSelectOption(
                    value: () => _delete(listed),
                    label: l10n.delete,
                    icon: LucideIcons.trash2,
                    danger: true,
                    dividerBefore: show != null,
                  ),
              ],
              onSelected: (act) => act(),
            ),
        ],
      ),
    );
  }
}

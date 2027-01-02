import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';

/// Whether the connected Gateway shows the folders of a host
/// (`features.hostFolders`, P90).
final _gatewayShowsFoldersProvider = Provider<bool>((ref) {
  final capabilities = ref.watch(
    connectionProvider.select((status) => status.connection?.capabilities),
  );
  return capabilities?.showsHostFolders ?? false;
});

/// Whether the folders of a host can be looked at. Without it a path is
/// typed, as before: the Gateway or the node is older. A host that fails in
/// another way still offers them, and says why when it is asked.
final hostShowsFoldersProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, nodeId) async {
      if (!ref.watch(_gatewayShowsFoldersProvider)) return false;
      try {
        await DirectoryApi(requireApi(ref)).folders(nodeId);
      } on ApiError catch (error) {
        return error.code != 'folders_unsupported';
      } on PircException {
        return true;
      }
      return true;
    });

/// Lets the user choose a folder of [nodeId], starting at [start] when it
/// names one there, else at the home folder. Null when nothing was chosen.
/// With [forProject] only a folder that a project can be in is taken.
Future<HostFolder?> chooseHostFolder(
  BuildContext context, {
  required String nodeId,
  String start = '',
  bool forProject = false,
}) => showPircDialog<HostFolder>(
  form: true,
  context: context,
  builder: (_) =>
      _FolderChooser(nodeId: nodeId, start: start, forProject: forProject),
);

/// A field for a path on [nodeId], with Browse where the host shows its
/// folders. Typing a path always works.
class HostPathField extends ConsumerWidget {
  const HostPathField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.nodeId,
    required this.label,
    required this.onChanged,
    this.hint,
    this.forProject = false,
  });

  final Key fieldKey;
  final TextEditingController controller;

  /// Null while no host is chosen.
  final String? nodeId;
  final String label;
  final String? hint;
  final bool forProject;
  final VoidCallback onChanged;

  Future<void> _browse(BuildContext context, String node) async {
    final chosen = await chooseHostFolder(
      context,
      nodeId: node,
      start: controller.text.trim(),
      forProject: forProject,
    );
    if (chosen == null) return;
    controller.text = forProject ? chosen.display : chosen.path;
    onChanged();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final node = nodeId;
    final browses =
        node != null &&
        (ref.watch(hostShowsFoldersProvider(node)).value ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PircSpacing.stackSm,
      children: [
        TextField(
          contextMenuBuilder: pircTextMenu,
          key: fieldKey,
          controller: controller,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) => onChanged(),
          decoration: InputDecoration(labelText: label, hintText: hint),
        ),
        if (browses)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('host-folder-browse'),
              onPressed: () => _browse(context, node),
              icon: const Icon(LucideIcons.folderSearch, size: 18),
              label: Text(l10n.hostFolderBrowse),
            ),
          ),
      ],
    );
  }
}

class _FolderChooser extends ConsumerStatefulWidget {
  const _FolderChooser({
    required this.nodeId,
    required this.start,
    required this.forProject,
  });

  final String nodeId;
  final String start;
  final bool forProject;

  @override
  ConsumerState<_FolderChooser> createState() => _FolderChooserState();
}

class _FolderChooserState extends ConsumerState<_FolderChooser> {
  static const _height = 640.0;
  static const _pause = Duration(milliseconds: 250);

  final _search = TextEditingController();
  final _name = TextEditingController();
  final _listTop = GlobalKey();
  Timer? _typing;
  HostFolder? _here;
  List<String> _names = const [];
  String? _next;
  bool _hidden = false;
  bool _loading = false;
  bool _naming = false;
  bool _creating = false;
  ShownError? _error;

  /// What "Try again" repeats.
  VoidCallback? _again;

  /// Only the newest listing counts.
  int _asked = 0;

  DirectoryApi get _api => DirectoryApi(ref.read(apiProvider)!);

  @override
  void initState() {
    super.initState();
    final start = widget.start;
    _open(start.isEmpty ? null : start, orHome: start.isNotEmpty);
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Lists [path], or what the search finds in it.
  Future<void> _open(
    String? path, {
    String search = '',
    bool orHome = false,
  }) async {
    final asked = ++_asked;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final folder = await _api.folders(
        widget.nodeId,
        path: path,
        search: search,
        hidden: _hidden,
      );
      if (!mounted || asked != _asked) return;
      setState(() {
        if (folder.path != _here?.path) {
          _search.clear();
          _naming = false;
          _name.clear();
        }
        _show(folder);
      });
    } on PircException catch (error) {
      if (!mounted || asked != _asked) return;
      // What was typed in the field is no folder there.
      if (orHome && error is ApiError) return _open(null);
      setState(() {
        _loading = false;
        _error = ShownError.of(error);
        _again = () => _open(path, search: search);
      });
    }
  }

  void _show(HostFolder folder) {
    _here = folder;
    _names = folder.folders;
    _next = folder.next;
    _loading = false;
    final list = _listTop.currentContext;
    if (list != null) Scrollable.maybeOf(list)?.position.jumpTo(0);
  }

  Future<void> _more() async {
    final here = _here;
    final after = _next;
    if (here == null || after == null || _loading) return;
    final asked = ++_asked;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _api.folders(
        widget.nodeId,
        path: here.path,
        search: _search.text.trim(),
        hidden: _hidden,
        after: after,
      );
      if (!mounted || asked != _asked) return;
      setState(() {
        _names = [..._names, ...page.folders];
        _next = page.next;
        _loading = false;
      });
    } on PircException catch (error) {
      if (!mounted || asked != _asked) return;
      setState(() {
        _loading = false;
        _error = ShownError.of(error);
        _again = _more;
      });
    }
  }

  void _searched() {
    _typing?.cancel();
    _typing = Timer(_pause, () {
      final here = _here;
      if (here != null) _open(here.path, search: _search.text.trim());
    });
    setState(() {});
  }

  void _toggleHidden() {
    setState(() => _hidden = !_hidden);
    _open(_here?.path, search: _search.text.trim());
  }

  Future<void> _create() async {
    final here = _here;
    final name = _name.text.trim();
    if (here == null || name.isEmpty || _creating) return;
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final made = await _api.createFolder(
        widget.nodeId,
        parent: here.path,
        name: name,
      );
      if (!mounted) return;
      PircHaptics.light(context);
      _asked++;
      setState(() {
        _search.clear();
        _name.clear();
        _naming = false;
        _show(made);
      });
    } on PircException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = ShownError.of(error);
        _again = null;
      });
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final here = _here;
    final takes = here != null && (!widget.forProject || here.takesProject);
    final more = _next != null && !_loading && _error == null;
    final quiet = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: PircColorTokens.of(context)['text.muted'],
    );
    Widget note(String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: PircSpacing.stackSm),
      child: Text(text, style: quiet),
    );
    return PircFormDialog.slivers(
      key: const ValueKey('host-folder-chooser'),
      title: l10n.hostFolderTitle,
      cancelLabel: l10n.cancel,
      saveLabel: l10n.hostFolderChoose,
      cancelKey: const ValueKey('host-folder-cancel'),
      saveKey: const ValueKey('host-folder-choose'),
      onCancel: () => Navigator.pop(context),
      onSave: takes && !_creating ? () => Navigator.pop(context, here) : null,
      dialogHeight: _height,
      header: _header(l10n),
      slivers: [
        SliverToBoxAdapter(
          key: _listTop,
          child: here != null && !takes ? note(l10n.hostFolderNoProject) : null,
        ),
        SliverList.builder(
          // The last one asks for the next page when it comes near.
          itemCount: _names.length + (more ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == _names.length) {
              return _WhenBuilt(key: ValueKey('after $_next'), onBuilt: _more);
            }
            final name = _names[index];
            return GroupedRow(
              key: ValueKey('host-folder-$name'),
              leading: const Icon(LucideIcons.folder, size: PircSize.iconRow),
              title: name,
              trailing: const Icon(
                LucideIcons.chevronRight,
                size: PircSize.iconRow,
              ),
              onTap: here == null ? null : () => _open(here.child(name)),
            );
          },
        ),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (here != null && _names.isEmpty && !_loading && _error == null)
                note(
                  _search.text.trim().isEmpty
                      ? l10n.hostFolderEmpty
                      : l10n.hostFolderNoMatch,
                ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(PircSpacing.stackMd),
                  child: Center(
                    child: PircProgress(size: PircProgressSize.block),
                  ),
                ),
              if (here?.cut ?? false) note(l10n.hostFolderCut),
            ],
          ),
        ),
      ],
    );
  }

  Widget _header(AppLocalizations l10n) {
    final here = _here;
    final parent = here?.parent;
    final error = _error;
    return Padding(
      padding: const EdgeInsets.only(bottom: PircSpacing.stackXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackSm,
        children: [
          Row(
            children: [
              IconButton(
                key: const ValueKey('host-folder-up'),
                tooltip: l10n.hostFolderUp,
                onPressed: parent == null ? null : () => _open(parent),
                icon: const Icon(LucideIcons.cornerLeftUp),
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    here?.display ?? '',
                    key: const ValueKey('host-folder-path'),
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('host-folder-hidden'),
                tooltip: l10n.hostFolderHidden,
                isSelected: _hidden,
                onPressed: here == null ? null : _toggleHidden,
                icon: Icon(_hidden ? LucideIcons.eye : LucideIcons.eyeOff),
              ),
              IconButton(
                key: const ValueKey('host-folder-new'),
                tooltip: l10n.hostFolderNew,
                onPressed: here == null
                    ? null
                    : () => setState(() => _naming = !_naming),
                icon: const Icon(LucideIcons.folderPlus),
              ),
            ],
          ),
          if (_naming)
            Row(
              spacing: PircSpacing.stackSm,
              children: [
                Expanded(
                  child: TextField(
                    contextMenuBuilder: pircTextMenu,
                    key: const ValueKey('host-folder-name'),
                    controller: _name,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _create(),
                    decoration: InputDecoration(
                      labelText: l10n.hostFolderNewName,
                    ),
                  ),
                ),
                OutlinedButton(
                  key: const ValueKey('host-folder-create'),
                  onPressed: _name.text.trim().isEmpty || _creating
                      ? null
                      : _create,
                  child: Text(l10n.hostFolderCreate),
                ),
              ],
            ),
          if (error != null)
            PircInlineNotice(
              key: const ValueKey('host-folder-error'),
              text: error.text,
              reference: requestReference(context, error.requestId),
              actionLabel: _again == null ? null : l10n.retry,
              onAction: _again,
            ),
          TextField(
            contextMenuBuilder: pircTextMenu,
            key: const ValueKey('host-folder-search'),
            controller: _search,
            enabled: here != null,
            onChanged: (_) => _searched(),
            textInputAction: TextInputAction.search,
            style: pircSearchTextStyle,
            decoration: pircCompactSearchDecoration(
              context,
              hint: l10n.hostFolderSearch,
            ),
          ),
        ],
      ),
    );
  }
}

/// Calls [onBuilt] once it is laid out: the end of the list is in reach.
class _WhenBuilt extends StatefulWidget {
  const _WhenBuilt({super.key, required this.onBuilt});

  final VoidCallback onBuilt;

  @override
  State<_WhenBuilt> createState() => _WhenBuiltState();
}

class _WhenBuiltState extends State<_WhenBuilt> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onBuilt();
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

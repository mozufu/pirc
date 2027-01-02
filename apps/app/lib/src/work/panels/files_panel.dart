import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../../l10n/app_localizations.dart';
import '../../back_resolver.dart';
import '../../cache/snapshot_reads.dart';
import '../../connection/connection.dart';
import '../../connection/data.dart';
import '../../files/save_button.dart';
import '../../files/saves.dart';
import '../../format.dart';
import '../../shell/app_drawer.dart';
import 'panel_common.dart';
import '../session_controller.dart';

/// 10a. Files (read only): `GET …/files?path=` with a path bar, and
/// `…/files/content?path=` for one file.
class FilesPanel extends ConsumerStatefulWidget {
  const FilesPanel({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<FilesPanel> createState() => _FilesPanelState();
}

class _FilesPanelState extends ConsumerState<FilesPanel> {
  String _dir = '';
  String? _file;
  int? _generation;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final generation = bindingGeneration(ref, widget.sessionId);
    // Another folder since the last build: start at its root.
    if (_generation != null && _generation != generation) {
      _dir = '';
      _file = null;
    }
    _generation = generation;
    final key = _file == null
        ? panelKey(
            widget.sessionId,
            'files',
            query: {if (_dir.isNotEmpty) 'path': _dir},
            sections: const [anyPanelChange],
            generation: generation,
          )
        : panelKey(
            widget.sessionId,
            'files/content',
            query: {'path': _file!},
            sections: const [anyPanelChange],
            generation: generation,
          );
    final value = ref.watch(panelReadProvider(key));
    final workspace = ref.watch(
      sessionControllerProvider(
        widget.sessionId,
      ).select((view) => view.state?.session.workspaceId),
    );
    final project = ref
        .watch(workspacesProvider)
        .value
        ?.where((w) => w.id == workspace)
        .firstOrNull;
    final saves = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.takesLargeFiles ?? false),
    );
    final parts = [
      for (final part in (_file ?? _dir).split('/'))
        if (part.isNotEmpty) part,
    ];
    // System Back leaves an open file for its folder, then goes up one
    // folder at a time; at the root it closes the panel (tab_screen.dart).
    // A hidden branch or a higher layer keeps Back for itself; the child
    // dispatcher below would otherwise take priority over the router.
    // Keep the listener and body stable across tab changes and routes above
    // the shell, so the listing keeps its scroll state; the callback decides
    // whether this visible branch may handle Back.
    return BackButtonListener(
      onBackButtonPressed: () async {
        if (!isBackRouteTopmost(context)) return false;
        if (ref.read(drawerOpenProvider)) return false;
        if (isBackInputBlocked(ref.read(connectionProvider))) return false;
        // The keyboard closes first (tab_screen.dart).
        if (hasEditableFocus() && softKeyboardShown(context)) {
          return false;
        }
        if (_file == null && _dir.isEmpty) return false;
        setState(() {
          if (_file != null) {
            _file = null;
          } else {
            final cut = _dir.lastIndexOf('/');
            _dir = cut < 0 ? '' : _dir.substring(0, cut);
          }
        });
        return true;
      },
      child: _body(
        context,
        l10n,
        key,
        value,
        parts,
        saves
            ? _file == null
                  ? SaveItem.folder(
                      widget.sessionId,
                      _dir,
                      name: _dir.isEmpty
                          ? project == null || project.standalone
                                ? 'files'
                                : project.displayName
                          : null,
                    )
                  : SaveItem.file(widget.sessionId, _file!)
            : null,
      ),
    );
  }

  Widget _body(
    BuildContext context,
    AppLocalizations l10n,
    PanelKey key,
    AsyncValue<Object?> value,
    List<String> parts,
    SaveItem? open,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The path bar: each part opens that folder.
        SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() {
                        _dir = '';
                        _file = null;
                      }),
                      icon: const Icon(LucideIcons.house, size: 16),
                      label: Text(l10n.filesRoot),
                    ),
                    for (final (i, part) in parts.indexed)
                      TextButton(
                        onPressed: i == parts.length - 1 && _file != null
                            ? null
                            : () => setState(() {
                                _dir = parts.take(i + 1).join('/');
                                _file = null;
                              }),
                        child: Text('/ $part'),
                      ),
                  ],
                ),
              ),
              // The open file, or the open folder whole.
              if (open != null)
                SaveButton(key: const ValueKey('files-save'), item: open),
              IconButton(
                tooltip: l10n.refresh,
                icon: const Icon(LucideIcons.refreshCw, size: 18),
                onPressed: () => ref.invalidate(panelReadProvider(key)),
              ),
            ],
          ),
        ),
        Expanded(
          child: PanelBody<Object?>(
            value: value,
            onRetry: () => ref.invalidate(panelReadProvider(key)),
            emptyText: l10n.filesEmpty,
            isEmpty: (data) =>
                _file == null &&
                ((data as Map?)?['entries'] as List?)?.isEmpty == true,
            builder: (data) => _file == null
                ? _Listing(
                    data: data! as Map,
                    itemOf: open == null
                        ? null
                        : (name, kind) {
                            final path = _dir.isEmpty ? name : '$_dir/$name';
                            return switch (kind) {
                              'dir' => SaveItem.folder(widget.sessionId, path),
                              'file' => SaveItem.file(widget.sessionId, path),
                              _ => null,
                            };
                          },
                    onOpen: (name, kind) => setState(() {
                      final path = _dir.isEmpty ? name : '$_dir/$name';
                      if (kind == 'dir') {
                        _dir = path;
                      } else {
                        _file = path;
                      }
                    }),
                  )
                : _FileView(key: ValueKey(_file), data: data! as Map),
          ),
        ),
      ],
    );
  }
}

class _Listing extends StatelessWidget {
  const _Listing({
    required this.data,
    required this.onOpen,
    required this.itemOf,
  });
  final Map data;

  /// What Save takes of an entry; null when nothing can be saved.
  final SaveItem? Function(String name, String kind)? itemOf;
  final void Function(String name, String kind) onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final entries = (data['entries'] as List? ?? const []).cast<Map>();
    return ListView(
      children: [
        for (final entry in entries)
          ListTile(
            dense: true,
            leading: Icon(switch (entry['kind']) {
              'dir' => LucideIcons.folder,
              'symlink' => LucideIcons.link,
              _ => LucideIcons.file,
            }, size: 18),
            title: Text('${entry['name']}'),
            contentPadding: const EdgeInsets.only(
              left: PircSpacing.stackLg,
              right: PircSpacing.stackXs,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (entry['size'] is num)
                  Text(formatBytes(entry['size'] as num)),
                if (itemOf?.call('${entry['name']}', '${entry['kind']}')
                    case final item?)
                  SaveButton(item: item)
                else
                  const SizedBox(width: PircSpacing.stackMd),
              ],
            ),
            onTap: entry['kind'] == 'dir' || entry['kind'] == 'file'
                ? () => onOpen('${entry['name']}', '${entry['kind']}')
                : null,
          ),
        if (data['truncated'] == true)
          ListTile(dense: true, title: Text(l10n.panelTruncated)),
      ],
    );
  }
}

class _FileView extends StatefulWidget {
  const _FileView({super.key, required this.data});
  final Map data;

  @override
  State<_FileView> createState() => _FileViewState();
}

class _FileViewState extends State<_FileView> {
  /// An SVG picture's text, shown in its place.
  bool _source = false;

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final image = data['image'] as Map?;
    final vector =
        image?['mimeType'] == 'image/svg+xml' && data['content'] != null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          '${data['path']} · ${formatBytes((data['size'] as num?) ?? 0)}',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        const SizedBox(height: 8),
        if (vector)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('files-svg-source'),
              onPressed: () => setState(() => _source = !_source),
              icon: Icon(
                _source ? LucideIcons.image : LucideIcons.code,
                size: 16,
              ),
              label: Text(
                _source ? l10n.filesShowPicture : l10n.filesShowSource,
              ),
            ),
          ),
        if (vector && !_source)
          SvgPicture.memory(
            base64Decode('${image!['dataBase64']}'),
            errorBuilder: (_, _, _) => Text(l10n.imageUnreadable),
          )
        else if (image != null && !vector)
          Image.memory(base64Decode('${image['dataBase64']}'))
        else if (data['binary'] == true)
          Text(
            data['imageTooLarge'] == true
                ? l10n.filesImageTooLarge
                : l10n.filesBinary,
          )
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: PircSelectableText(
              '${data['content'] ?? ''}',
              style: PircType.monoCode.style(color: colors['code.text']),
            ),
          ),
        if (data['truncated'] == true)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(l10n.filesTextTruncated),
          ),
      ],
    );
  }
}

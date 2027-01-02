import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../composer/composer_drafts.dart';
import '../platform/files.dart';
import '../updates/held_sends.dart';
import '../work/composer/attachment_input.dart';
import '../work/composer/attachments.dart';
import '../work/composer/uploading_line.dart';
import 'thread_view.dart';

/// The files in the message box of a chat.
@immutable
class ChatFiles {
  const ChatFiles({this.files = const [], this.upload});

  final List<PendingAttachment> files;

  /// The file on its way now, and how far it is.
  final ({String name, int percent})? upload;

  List<String> get ids => [for (final file in files) file.id];
}

/// The files of a chat's draft, by the draft's key. They go on their way to
/// the Gateway when the message is sent, also while its screen is closed.
final chatFilesProvider =
    NotifierProvider.family<ChatFilesController, ChatFiles, String>(
      ChatFilesController.new,
    );

class ChatFilesController extends Notifier<ChatFiles> {
  ChatFilesController(this.draftKey);

  final String draftKey;
  TransferCancel? _upload;

  @override
  ChatFiles build() {
    // Another account has drafts of its own.
    ref.watch(snapshotIdentityProvider);
    final drafts = ref.watch(composerDraftsProvider);
    ref.onDispose(() => _upload?.cancel());
    return ChatFiles(files: drafts.attachments(draftKey) ?? const []);
  }

  void _set(List<PendingAttachment> files) {
    ref.read(composerDraftsProvider).setAttachments(draftKey, files);
    state = ChatFiles(files: List.unmodifiable(files), upload: state.upload);
    ref.read(heldSendsProvider.notifier).check(draftKey);
  }

  /// Adds what was picked; returns what was refused, and what does not fit
  /// into one message.
  AttachmentPick add(AttachmentPick pick) {
    final most = ref.read(knownCapabilitiesProvider)?.maxChatFiles ?? 0;
    final room = (most - state.files.length).clamp(0, pick.files.length);
    if (room > 0) _set([...state.files, ...pick.files.take(room)]);
    return AttachmentPick(
      const [],
      refused: [
        ...pick.refused,
        for (final file in pick.files.skip(room))
          RefusedFile(file.name, RefusedFile.tooMany),
      ],
    );
  }

  /// The files of a message that was taken back. The Gateway still has them.
  void putBack(List<SharedFile> files) {
    final known = {...state.ids};
    _set([
      ...state.files,
      for (final file in files)
        if (!file.deleted && !known.contains(file.id))
          PendingAttachment(
            id: file.id,
            name: file.name,
            mimeType: file.mimeType,
            bytes: emptyBytes,
            uploadId: file.id,
          ),
    ]);
  }

  void remove(String id) => _set([
    for (final file in state.files)
      if (file.id != id) file,
  ]);

  void replace(String id, PendingAttachment next) =>
      _set(attachmentsWith(state.files, id, next));

  /// The message with [ids] was sent.
  void sent(Iterable<String> ids) {
    if (!ref.mounted || ids.isEmpty) return;
    final gone = ids.toSet();
    _set([
      for (final file in state.files)
        if (!gone.contains(file.id)) file,
    ]);
  }

  void cancelUpload() => _upload?.cancel();

  /// Brings [files] to the Gateway and returns their IDs for the message.
  /// What is there already, such as after a break, is not sent again. Throws
  /// [TransferCancelled] when the user ends it.
  Future<List<String>> send(
    ApiClient api,
    String threadId,
    List<PendingAttachment> files,
  ) async {
    final cancel = _upload = TransferCancel();
    try {
      for (final file in files) {
        if (file.uploadId != null) continue;
        final declared = file.declare();
        _show(file.name, 0);
        await TransfersApi(api).sendToThread(
          threadId,
          id: file.id,
          name: file.name,
          mimeType: file.mimeType,
          sha256: (await cancel.orCancelled(declared)).sha256,
          source: file.content,
          cancel: cancel,
          onProgress: (sent, total) =>
              _show(file.name, uploadPercent(sent, total)),
        );
      }
      return [for (final file in files) file.id];
    } finally {
      if (identical(_upload, cancel)) {
        _upload = null;
        if (ref.mounted) state = ChatFiles(files: state.files);
      }
    }
  }

  void _show(String name, int percent) {
    if (!ref.mounted || _upload?.cancelled != false) return;
    final shown = (name: name, percent: percent);
    if (state.upload == shown) return;
    state = ChatFiles(files: state.files, upload: shown);
  }
}

/// The message box of a chat with its files: the paper clip, dropped and
/// pasted pictures, and how far a file is on its way.
class ChatComposer extends ConsumerStatefulWidget {
  const ChatComposer({
    super.key,
    required this.draftKey,
    required this.hint,
    required this.controller,
    required this.onSend,
    this.enabled = true,
    this.above,
    this.tools = const [],
    this.onStop,
    this.stopping = false,
  });

  final String draftKey;
  final String hint;
  final TextEditingController controller;
  final Future<bool> Function(String body) onSend;
  final bool enabled;
  final Widget? above;
  final List<Widget> tools;
  final VoidCallback? onStop;
  final bool stopping;

  @override
  ConsumerState<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends ConsumerState<ChatComposer> {
  /// Files that were not added, until the next pick.
  String? _notice;

  ChatFilesController get _files =>
      ref.read(chatFilesProvider(widget.draftKey).notifier);

  void _add(AttachmentPick pick) {
    final refused = _files.add(pick);
    if (!mounted) return;
    setState(
      () => _notice = refusedAttachmentMessage(
        AppLocalizations.of(context),
        refused,
      ),
    );
  }

  Future<void> _attach() async {
    setState(() => _notice = null);
    final result = await pickAttachments(context, ref);
    if (!mounted) return;
    if (result.pick case final pick?) {
      _add(pick);
    } else {
      setState(() => _notice = result.failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final takesFiles = ref.watch(
      knownCapabilitiesProvider.select((c) => c?.takesChatFiles ?? false),
    );
    final ChatFiles(:files, :upload) = ref.watch(
      chatFilesProvider(widget.draftKey),
    );
    final platform = takesFiles ? ref.watch(filesPlatformProvider) : null;
    final composer = ThreadComposer(
      hint: widget.hint,
      controller: widget.controller,
      enabled: widget.enabled,
      above: widget.above,
      tools: widget.tools,
      onStop: widget.onStop,
      stopping: widget.stopping,
      onSend: widget.onSend,
      attachments: files,
      files: platform,
      onAttach: takesFiles ? _attach : null,
      onTake: (pick) => _add(AttachmentPick.from(pick)),
      onRemoveAttachment: _files.remove,
      onReplaceAttachment: _files.replace,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_notice case final notice?)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: PircInlineNotice(
              key: const ValueKey('composer-attachment-notice'),
              text: notice,
              actionLabel: l10n.retry,
              actionKey: const ValueKey('composer-attachment-retry'),
              onAction: _attach,
            ),
          ),
        if (upload != null)
          Padding(
            padding: const EdgeInsets.only(left: 20, right: 8),
            child: UploadingLine(
              name: upload.name,
              percent: upload.percent,
              onCancel: _files.cancelUpload,
            ),
          ),
        composer,
      ],
    );
  }
}

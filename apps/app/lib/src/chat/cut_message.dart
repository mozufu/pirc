import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/data.dart';
import '../list_ui.dart';
import 'pot_editor_route.dart';

/// Under an answer longer than a message holds: that it was cut, and the way
/// to the full text.
class CutMessageNote extends StatelessWidget {
  const CutMessageNote({super.key, required this.message});

  final ThreadMessage message;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: PircSpacing.stackXs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.messageCut,
            style: TextStyle(
              fontSize: PircType.caption.size,
              height: 18 / PircType.caption.size,
              color: PircColorTokens.of(context)['text.muted'],
            ),
          ),
          TextButton(
            key: ValueKey('open-full-${message.id}'),
            // In line with the note above it.
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => pushPotEditor<void>(
              context,
              'full-message',
              FullMessageScreen(message: message),
            ),
            child: Text(l10n.messageOpenFull),
          ),
        ],
      ),
    );
  }
}

/// The whole text of a cut answer, to read, select and copy.
class FullMessageScreen extends ConsumerStatefulWidget {
  const FullMessageScreen({super.key, required this.message});

  final ThreadMessage message;

  @override
  ConsumerState<FullMessageScreen> createState() => _FullMessageScreenState();
}

class _FullMessageScreenState extends ConsumerState<FullMessageScreen> {
  List<String>? _lines;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() => _error = null);
    try {
      final api = ref.read(apiProvider);
      if (api == null) throw const NotConnected();
      final text = await ThreadsApi(
        api,
      ).fullText(widget.message.threadId, widget.message.id);
      // One row for each line, so a very long text is laid out as it shows.
      if (mounted) setState(() => _lines = text.split('\n'));
    } on PircException catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final lines = _lines;
    return Scaffold(
      backgroundColor: colors['surface.page'],
      appBar: PircTopBar.appBar(
        leading: const BackButton(),
        centerTitle: true,
        title: l10n.messageFullTitle,
      ),
      body: _error != null
          ? PircListError(error: _error, onRetry: _read)
          : lines == null
          ? const Center(child: PircProgress(size: PircProgressSize.block))
          : SelectionArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView.builder(
                    key: const ValueKey('full-message-text'),
                    padding: const EdgeInsets.all(PircSpacing.stackLg),
                    itemCount: lines.length,
                    itemBuilder: (context, index) => Text(
                      lines[index],
                      style: TextStyle(
                        fontSize: PircType.row.size,
                        height: 22 / PircType.row.size,
                        color: colors['text.primary'],
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

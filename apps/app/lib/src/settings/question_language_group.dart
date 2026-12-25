import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import 'settings_widgets.dart';

/// Whether the Gateway keeps the language agents ask questions in.
final _supportedProvider = Provider<bool>(
  (ref) => ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.supportsAgentPreferences ?? false,
    ),
  ),
);

/// The saved language; null when a newer Gateway has one this app does not
/// know.
final questionLanguageProvider = FutureProvider.autoDispose<QuestionLanguage?>(
  (ref) => AgentPreferencesApi(requireApi(ref)).questionLanguage(),
);

/// Settings → General, below the app's language: the language agents ask the
/// owner questions in. One setting for every node and device, kept by the
/// Gateway; nothing is shown for a Gateway without it.
class QuestionLanguageGroup extends ConsumerStatefulWidget {
  const QuestionLanguageGroup({super.key});

  @override
  ConsumerState<QuestionLanguageGroup> createState() =>
      _QuestionLanguageGroupState();
}

class _QuestionLanguageGroupState extends ConsumerState<QuestionLanguageGroup> {
  /// The choice being saved.
  QuestionLanguage? _saving;
  ShownError? _failure;
  bool _failureUnknown = false;

  Future<void> _save(QuestionLanguage language) async {
    final api = ref.read(apiProvider);
    if (api == null || _saving != null) return;
    setState(() {
      _saving = language;
      _failure = null;
    });
    try {
      await AgentPreferencesApi(api).setQuestionLanguage(language);
    } on PircException catch (error) {
      if (!mounted) return;
      if (!ref.read(connectionProvider.notifier).report(error) && mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() {
          _failureUnknown = error is TransportException;
          _failure = ShownError.of(
            error,
            _failureUnknown
                ? l10n.questionLanguageUnknown
                : l10n.questionLanguageSaveFailed,
          );
        });
      }
    }
    if (!mounted) return;
    // What the Gateway has now, whatever happened to the request.
    ref.invalidate(questionLanguageProvider);
    try {
      await ref.read(questionLanguageProvider.future);
    } catch (_) {
      // The row shows that it could not be read.
    }
    if (mounted) setState(() => _saving = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(_supportedProvider)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final saved = ref.watch(questionLanguageProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final failed = saved.hasError && !saved.isLoading;
    final value = _saving ?? saved.value;
    final loading = !saved.hasValue && saved.isLoading;
    final Widget? control;
    if (failed) {
      control = TextButton(
        key: const ValueKey('question-language-retry'),
        onPressed: online
            ? () => ref.invalidate(questionLanguageProvider)
            : null,
        child: Text(l10n.retry),
      );
    } else if (loading) {
      control = PircProgress(
        size: PircProgressSize.inline,
        semanticLabel: l10n.questionLanguageLoading,
      );
    } else {
      final select = PircSelectField<QuestionLanguage>(
        key: const ValueKey('question-language'),
        variant: PircSelectFieldVariant.settings,
        enabled: online && _saving == null,
        value: value,
        semanticLabel: l10n.questionLanguage,
        title: l10n.questionLanguage,
        closeLabel: l10n.close,
        barrierLabel: l10n.close,
        options: [
          PircSelectOption(
            value: QuestionLanguage.conversation,
            label: l10n.questionLanguageConversation,
          ),
          PircSelectOption(
            value: QuestionLanguage.traditionalChinese,
            label: l10n.questionLanguageTraditionalChinese,
          ),
          PircSelectOption(
            value: QuestionLanguage.english,
            label: l10n.questionLanguageEnglish,
          ),
        ],
        onChanged: (next) {
          if (next != value) _save(next);
        },
      );
      control = _saving == null
          ? select
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: PircSpacing.stackSm,
              children: [
                PircProgress(
                  size: PircProgressSize.inline,
                  semanticLabel: l10n.questionLanguageSaving,
                ),
                Flexible(child: select),
              ],
            );
    }
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.questionLanguageGroup),
        GroupedList(
          children: [
            SettingsControlRow(
              key: const ValueKey('question-language-row'),
              title: l10n.questionLanguageRow,
              // The values are longer than the title, unlike most rows.
              controlFraction: scale >= 1.3 ? 0.55 : 0.64,
              control: control,
            ),
          ],
        ),
        GroupNote(
          failed
              ? l10n.questionLanguageLoadFailed
              : online
              ? l10n.questionLanguageNote
              : l10n.questionLanguageOffline,
        ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('question-language-error'),
              tone: _failureUnknown
                  ? PircInlineNoticeTone.warning
                  : PircInlineNoticeTone.danger,
              text: _failure!.text,
              reference: requestReference(context, _failure!.requestId),
            ),
          ),
      ],
    );
  }
}

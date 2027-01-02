import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import 'app_language_report.dart';
import 'settings_widgets.dart';

/// Settings → General, below the app's language: the language pots and agents
/// write to the user in. One setting for every node and device, kept by the
/// Gateway; nothing is shown for a Gateway without it.
class ReplyLanguageGroup extends ConsumerStatefulWidget {
  const ReplyLanguageGroup({super.key});

  @override
  ConsumerState<ReplyLanguageGroup> createState() => _ReplyLanguageGroupState();
}

class _ReplyLanguageGroupState extends ConsumerState<ReplyLanguageGroup> {
  /// The choice being saved.
  ReplyLanguage? _saving;
  ShownError? _failure;
  bool _failureUnknown = false;

  Future<void> _save(ReplyLanguage language) async {
    final api = ref.read(apiProvider);
    if (api == null || _saving != null) return;
    final here = shownLanguage(context);
    setState(() {
      _saving = language;
      _failure = null;
    });
    try {
      await AgentPreferencesApi(api).setReplyLanguage(
        language: language,
        // To follow the app is to follow it as it is here.
        appLanguage: language == ReplyLanguage.app ? here : null,
      );
    } on PircException catch (error) {
      if (!mounted) return;
      if (!ref.read(connectionProvider.notifier).report(error) && mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() {
          _failureUnknown = error is TransportException;
          _failure = ShownError.of(
            error,
            _failureUnknown
                ? l10n.replyLanguageUnknown
                : l10n.replyLanguageSaveFailed,
          );
        });
      }
    }
    if (!mounted) return;
    // What the Gateway has now, whatever happened to the request.
    ref.invalidate(replyLanguageProvider);
    try {
      await ref.read(replyLanguageProvider.future);
    } catch (_) {
      // The row shows that it could not be read.
    }
    if (mounted) setState(() => _saving = null);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(replyLanguageSupportedProvider)) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final saved = ref.watch(replyLanguageProvider);
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final failed = saved.hasError && !saved.isLoading;
    final value = _saving ?? saved.value?.language;
    final told = saved.value?.appLanguage;
    // The app was last shown in another language, on another device.
    final elsewhere =
        _saving == null &&
        value == ReplyLanguage.app &&
        told != null &&
        told != shownLanguage(context);
    final loading = !saved.hasValue && saved.isLoading;
    final Widget? control;
    if (failed) {
      control = TextButton(
        key: const ValueKey('reply-language-retry'),
        onPressed: online ? () => ref.invalidate(replyLanguageProvider) : null,
        child: Text(l10n.retry),
      );
    } else if (loading) {
      control = PircProgress(
        size: PircProgressSize.inline,
        semanticLabel: l10n.replyLanguageLoading,
      );
    } else {
      final select = PircSelectField<ReplyLanguage>(
        key: const ValueKey('reply-language'),
        variant: PircSelectFieldVariant.settings,
        enabled: online && _saving == null,
        value: value,
        semanticLabel: l10n.replyLanguage,
        title: l10n.replyLanguage,
        closeLabel: l10n.close,
        barrierLabel: l10n.close,
        options: [
          PircSelectOption(
            value: ReplyLanguage.app,
            label: l10n.replyLanguageApp,
          ),
          PircSelectOption(
            value: ReplyLanguage.traditionalChinese,
            label: l10n.replyLanguageTraditionalChinese,
          ),
          PircSelectOption(
            value: ReplyLanguage.english,
            label: l10n.replyLanguageEnglish,
          ),
        ],
        onChanged: (next) {
          if (next != value || elsewhere) _save(next);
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
                  semanticLabel: l10n.replyLanguageSaving,
                ),
                Flexible(child: select),
              ],
            );
    }
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(l10n.replyLanguageGroup),
        GroupedList(
          children: [
            SettingsControlRow(
              key: const ValueKey('reply-language-row'),
              title: l10n.replyLanguageRow,
              // The values are longer than the title, unlike most rows.
              controlFraction: scale >= 1.3 ? 0.55 : 0.64,
              control: control,
            ),
          ],
        ),
        GroupNote(
          failed
              ? l10n.replyLanguageLoadFailed
              : online
              ? elsewhere
                    ? l10n.replyLanguageElsewhere(
                        told == ReplyLanguage.english
                            ? l10n.replyLanguageEnglish
                            : l10n.replyLanguageTraditionalChinese,
                      )
                    : l10n.replyLanguageNote
              : l10n.replyLanguageOffline,
        ),
        if (_failure != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PircInlineNotice(
              key: const ValueKey('reply-language-error'),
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

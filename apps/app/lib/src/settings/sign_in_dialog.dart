import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import '../connection/storage.dart';

/// A provider account sign-in: open the address, answer the prompts, and
/// wait until it succeeds, fails or expires. Closing it while it waits cancels
/// the sign-in.
class SignInDialog extends ConsumerStatefulWidget {
  const SignInDialog({
    super.key,
    required this.providerId,
    required this.name,
    required this.consent,
    this.chatGpt = false,
    this.registered = false,
  });

  final String providerId;
  final String name;

  /// Whether the user has to accept the provider's terms first.
  final bool consent;

  /// "Sign in with ChatGPT", OpenAI's official sign-in.
  final bool chatGpt;

  /// Whether the Gateway keeps a ChatGPT account to sign in to again.
  final bool registered;

  @override
  ConsumerState<SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends ConsumerState<SignInDialog> {
  Map<String, Object?>? _session;
  Timer? _poll;
  ShownError? _error;

  /// What is typed to each prompt, by its ID.
  final _answers = <String, TextEditingController>{};
  bool _agreed = false;
  bool _otherAccount = false;
  bool _starting = false;

  // Held, so that the sign-in can be cancelled as the dialog is disposed.
  late final ProvidersApi _api = ProvidersApi(ref.read(apiProvider)!);
  bool get _pending => _session?['status'] == 'pending';

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    final api = _api;
    try {
      final session = await api.signIn(
        widget.providerId,
        policyConsent: _agreed,
        newAccount: _otherAccount,
      );
      if (!mounted) {
        // Closed before the Gateway answered: nothing is left waiting.
        api.cancelSignIn('${session['id']}').ignore();
        return;
      }
      setState(() {
        _starting = false;
        _session = session;
      });
      _poll = Timer.periodic(const Duration(seconds: 1), (_) async {
        try {
          final next = await api.signInStatus('${_session!['id']}');
          if (!mounted) return;
          _show(next);
        } on PircException {
          // Try again on the next tick.
        }
      });
    } on PircException catch (error) {
      if (!mounted) return;
      _starting = false;
      _fail(error);
    }
  }

  /// The first ChatGPT sign-in on this device closes the dialog with `true`:
  /// the page then explains the use of the plan, which says it worked.
  void _show(Map<String, Object?> session) {
    setState(() => _session = session);
    if (_pending) return;
    _poll?.cancel();
    if (widget.chatGpt &&
        session['status'] == 'succeeded' &&
        ref
                .read(sharedPreferencesProvider)
                .getBool(PrefKeys.chatGptPlanExplained) !=
            true) {
      Navigator.pop(context, true);
    }
  }

  void _fail(PircException error) {
    if (ref.read(connectionProvider.notifier).report(error)) {
      Navigator.pop(context);
      return;
    }
    setState(() => _error = ShownError.of(error));
  }

  Future<void> _answer(String promptId, TextEditingController field) async {
    try {
      final next = await _api.answerSignIn(
        '${_session!['id']}',
        promptId,
        field.text,
      );
      if (!mounted) return;
      field.clear();
      _error = null;
      _show(next);
    } on PircException catch (error) {
      if (mounted) _fail(error);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (_pending) _api.cancelSignIn('${_session!['id']}').ignore();
    for (final field in _answers.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _copy(String value) async {
    final l10n = AppLocalizations.of(context);
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) showPircToast(context, l10n.copied);
  }

  /// [value] to read, select or copy. Flutter Web gives a screen reader nothing
  /// of a selectable text until it is pressed, so it is named as [spoken].
  List<Widget> _copyable(
    String kind,
    String value, {
    required String spoken,
    required String copyLabel,
    TextStyle? style,
    int? maxLines,
  }) {
    final colors = PircColorTokens.of(context);
    return [
      Container(
        padding: const EdgeInsets.all(PircSpacing.stackMd),
        decoration: BoxDecoration(
          color: colors['surface.subtle'],
          borderRadius: BorderRadius.circular(PircRadius.md),
        ),
        child: Semantics(
          container: true,
          label: spoken,
          excludeSemantics: true,
          child: SelectableText(
            value,
            key: ValueKey('sign-in-$kind'),
            maxLines: maxLines,
            style: style ?? Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: OutlinedButton.icon(
          key: ValueKey('sign-in-copy-$kind'),
          onPressed: () => _copy(value),
          icon: const Icon(LucideIcons.copy, size: PircSize.iconInline),
          label: Text(copyLabel),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    final text = Theme.of(context).textTheme;
    final session = _session;
    final auth = session?['auth'] as Map?;
    final url = auth?['url'];
    final code = auth?['userCode'];
    final prompts = (session?['prompts'] as List? ?? const []).cast<Map>();
    final status = session?['status'];
    return PircFormDialog(
      key: const ValueKey('sign-in'),
      // Short, beside the wider "Continue with ChatGPT" on a phone.
      title: widget.chatGpt ? 'ChatGPT' : l10n.providersSignInTo(widget.name),
      cancelLabel: session == null || _pending ? l10n.cancel : l10n.done,
      saveLabel: session != null
          ? null
          : widget.chatGpt
          ? l10n.providersContinueChatGpt
          : l10n.providersSignIn,
      onCancel: () => Navigator.pop(context),
      onSave: _starting || (widget.consent && !_agreed) ? null : _start,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackSm,
        children: [
          if (_error != null)
            PircInlineNotice(
              key: const ValueKey('sign-in-error'),
              text: _error!.text,
              reference: requestReference(context, _error!.requestId),
            ),
          if (session == null) ...[
            if (widget.consent)
              PircOptionRow(
                key: const ValueKey('sign-in-consent'),
                label: l10n.providersConsent,
                checked: _agreed,
                enabled: !_starting,
                onTap: () => setState(() => _agreed = !_agreed),
              )
            else
              Text(
                widget.chatGpt
                    ? l10n.providersChatGptSignInNote
                    : l10n.providersSignInNote,
                style: text.bodySmall?.copyWith(color: colors['text.muted']),
              ),
            if (widget.chatGpt && widget.registered)
              PircOptionRow(
                key: const ValueKey('sign-in-other-account'),
                label: l10n.providersChatGptOtherAccount,
                checked: _otherAccount,
                enabled: !_starting,
                onTap: () => setState(() => _otherAccount = !_otherAccount),
              ),
          ],
          if (url != null) ...[
            Text(l10n.providersOpenAddress, style: text.bodySmall),
            ..._copyable(
              'address',
              '$url',
              spoken: '$url',
              copyLabel: l10n.providersCopyAddress,
              // It is long; copying takes all of it.
              maxLines: widget.chatGpt ? 4 : null,
            ),
          ],
          if (code != null)
            ..._copyable(
              'code',
              '$code',
              // Read out letter by letter, to be typed elsewhere.
              spoken: l10n.providersSignInCode('$code'.split('').join(' ')),
              copyLabel: l10n.providersCopyCode,
              style: text.headlineSmall,
            ),
          for (final prompt in prompts) ..._prompt(l10n, prompt),
          if (_starting || (_pending && prompts.isEmpty))
            Center(
              child: Padding(
                padding: const EdgeInsets.all(PircSpacing.stackSm),
                child: PircProgress(
                  size: PircProgressSize.block,
                  semanticLabel: l10n.providersSignInWaiting,
                ),
              ),
            ),
          if (session != null && !_pending)
            switch (status) {
              'succeeded' => PircInlineNotice(
                tone: PircInlineNoticeTone.info,
                text: l10n.providersSignedIn,
              ),
              'expired' => PircInlineNotice(text: l10n.providersSignInExpired),
              _ => PircInlineNotice(text: _failureText(l10n, session)),
            },
        ],
      ),
    );
  }

  /// Why the sign-in failed, in the app's language where the Gateway names
  /// the reason.
  static String _failureText(AppLocalizations l10n, Map session) =>
      switch (session['errorCode']) {
        'declined' => l10n.providersChatGptDeclined,
        'plan_not_granted' => l10n.providersChatGptPlanNotGranted,
        'account_mismatch' => l10n.providersChatGptAccountMismatch,
        'verification' => l10n.providersChatGptUnverified,
        _ => '${session['error'] ?? l10n.providersSignInFailed}',
      };

  List<Widget> _prompt(AppLocalizations l10n, Map prompt) {
    final id = '${prompt['id']}';
    final field = _answers.putIfAbsent(id, TextEditingController.new);
    final message = widget.chatGpt && prompt['kind'] == 'manual'
        ? l10n.providersChatGptPaste
        : '${prompt['message']}';
    return [
      Text(message, style: Theme.of(context).textTheme.bodySmall),
      Semantics(
        label: message,
        child: TextField(
          key: ValueKey('sign-in-answer-$id'),
          controller: field,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _answer(id, field),
          decoration: InputDecoration(
            hintText: '${prompt['placeholder'] ?? ''}',
          ),
        ),
      ),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: TextButton(
          onPressed: () => _answer(id, field),
          child: Text(l10n.send),
        ),
      ),
    ];
  }
}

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
import 'management_access.dart';

/// A provider account sign-in: open the address, answer the prompts, and
/// wait until it succeeds, fails or expires. Closing it while it waits cancels
/// the sign-in. It also ends when the Gateway no longer has the sign-in or
/// the access to it is gone.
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

/// Why the dialog gave up on a sign-in the Gateway never ended for it.
enum _Lost {
  /// The Gateway does not know it any more.
  gone,

  /// The management access it needs ended.
  access,
}

class _SignInDialogState extends ConsumerState<SignInDialog> {
  Map<String, Object?>? _session;
  Timer? _poll;
  ShownError? _error;

  /// The prompt [_error] is about; null for another failure.
  String? _errorPrompt;

  _Lost? _lost;

  /// The last read did not reach the Gateway.
  bool _unreachable = false;

  /// What is typed to each prompt, by its ID.
  final _answers = <String, TextEditingController>{};
  bool _agreed = false;
  bool _otherAccount = false;
  bool _starting = false;

  /// Numbers what was asked, in the order it was sent, and the newest one
  /// whose answer was taken: an older answer that arrives later is dropped.
  int _asked = 0;
  int _taken = 0;

  /// Held, so that the sign-in can be cancelled as the dialog is disposed.
  ProvidersApi? _held;

  /// The API of the current connection; a reconnection replaces it.
  ProvidersApi get _api {
    final current = ref.read(apiProvider);
    if (current != null) _held = ProvidersApi(current);
    return _held!;
  }

  bool get _pending => _lost == null && _session?['status'] == 'pending';

  Future<void> _start() async {
    _poll?.cancel();
    setState(() {
      _starting = true;
      _session = null;
      _lost = null;
      _unreachable = false;
      _error = null;
      for (final field in _answers.values) {
        field.clear();
      }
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
      setState(() => _starting = false);
      // The access may have ended while this was asked.
      if (_lost != null) return;
      setState(() => _session = session);
      _poll = Timer.periodic(const Duration(seconds: 1), (_) => _look());
      _afterAnswer();
    } on PircException catch (error) {
      if (!mounted) return;
      setState(() => _starting = false);
      _fail(error);
    }
  }

  Future<void> _look() async {
    if (!_pending) return;
    final id = '${_session!['id']}';
    final asked = ++_asked;
    try {
      _show(await _api.signInStatus(id), asked);
    } on PircException catch (error) {
      if (!mounted || !_pending || asked < _taken) return;
      if (_over(error)) return;
      setState(() => _unreachable = true);
    }
  }

  /// Ends the dialog's sign-in when [error] says that it is over.
  bool _over(PircException error) {
    if (ref.read(connectionProvider.notifier).report(error)) {
      _poll?.cancel();
      Navigator.pop(context);
      return true;
    }
    final lost = switch (error) {
      ApiError(status: 404) => _Lost.gone,
      ApiError(status: 403) when !ref.read(isWebProvider) => _Lost.access,
      _ => null,
    };
    if (lost == null) return false;
    _lose(lost);
    return true;
  }

  void _lose(_Lost lost) {
    _poll?.cancel();
    setState(() {
      _lost = lost;
      _error = null;
      _unreachable = false;
    });
  }

  /// Takes an answer to the question numbered [asked], unless a newer one was
  /// already taken or the sign-in ended.
  void _show(Map<String, Object?> session, int asked) {
    if (!mounted ||
        !_pending ||
        asked < _taken ||
        session['id'] != _session!['id']) {
      return;
    }
    _taken = asked;
    setState(() {
      _session = session;
      _unreachable = false;
      // A complaint about an answer goes with its question.
      final prompts = (session['prompts'] as List? ?? const []).cast<Map>();
      if (session['status'] != 'pending' ||
          (_errorPrompt != null &&
              !prompts.any((p) => '${p['id']}' == _errorPrompt))) {
        _error = null;
      }
    });
    _afterAnswer();
  }

  /// The first ChatGPT sign-in on this device closes the dialog with `true`:
  /// the page then explains the use of the plan, which says it worked.
  void _afterAnswer() {
    if (_pending) return;
    _poll?.cancel();
    if (widget.chatGpt &&
        _session?['status'] == 'succeeded' &&
        ref
                .read(sharedPreferencesProvider)
                .getBool(PrefKeys.chatGptPlanExplained) !=
            true) {
      Navigator.pop(context, true);
    }
  }

  void _fail(PircException error, {String? prompt}) {
    if (_over(error)) return;
    setState(() {
      _error = ShownError.of(error);
      _errorPrompt = prompt;
    });
  }

  Future<void> _answer(String promptId, TextEditingController field) async {
    if (!_pending) return;
    final id = '${_session!['id']}';
    final asked = ++_asked;
    try {
      final next = await _api.answerSignIn(id, promptId, field.text);
      if (!mounted) return;
      field.clear();
      setState(() => _error = null);
      _show(next, asked);
    } on PircException catch (error) {
      if (mounted && _pending) _fail(error, prompt: promptId);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (_pending) _held?.cancelSignIn('${_session!['id']}').ignore();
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
    // Unpaired or signed out: nothing is left to ask.
    ref.listen(connectionProvider.select((s) => s.phase), (_, phase) {
      if (phase == ConnectionPhase.unpaired ||
          phase == ConnectionPhase.signedOut ||
          phase == ConnectionPhase.upgradeRequired) {
        _poll?.cancel();
        Navigator.pop(context);
      }
    });
    ref.listen(managementAccessProvider, (_, access) {
      final done = _session != null && !_pending;
      if (!access.covers('providers') && !done) _lose(_Lost.access);
    });
    final lost = _lost;
    // A sign-in the dialog gave up on shows none of its address or prompts.
    final session = lost == null ? _session : null;
    final auth = _pending ? (session?['auth'] as Map?) : null;
    final url = auth?['url'];
    final code = auth?['userCode'];
    final prompts = (session?['prompts'] as List? ?? const []).cast<Map>();
    final status = session?['status'];
    final unsuccessful =
        lost == _Lost.gone ||
        (session != null && !_pending && status != 'succeeded');
    final fresh = session == null && lost == null;
    return PircFormDialog(
      key: const ValueKey('sign-in'),
      // Short, beside the wider "Continue with ChatGPT" on a phone.
      title: widget.chatGpt ? 'ChatGPT' : l10n.providersSignInTo(widget.name),
      // "Done" is only for a sign-in that finished.
      cancelLabel: fresh || _pending
          ? l10n.cancel
          : status == 'succeeded'
          ? l10n.done
          : l10n.close,
      saveLabel: lost == _Lost.access
          ? l10n.accessAsk
          : unsuccessful
          ? l10n.providersSignInStartAgain
          : session != null
          ? null
          : widget.chatGpt
          ? l10n.providersContinueChatGpt
          : l10n.providersSignIn,
      onCancel: () => Navigator.pop(context),
      onSave: lost == _Lost.access
          ? _askAccess
          : _starting || (widget.consent && !_agreed)
          ? null
          : _start,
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
          if (lost != null)
            PircInlineNotice(
              key: const ValueKey('sign-in-lost'),
              text: lost == _Lost.gone
                  ? l10n.providersSignInGone
                  : l10n.providersSignInAccessEnded,
            ),
          if (_unreachable && _pending)
            PircInlineNotice(
              key: const ValueKey('sign-in-unreachable'),
              tone: PircInlineNoticeTone.warning,
              text: l10n.providersSignInUnreachable,
            ),
          if (fresh) ...[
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
              'cancelled' => PircInlineNotice(
                text: l10n.providersSignInCancelled,
              ),
              _ => PircInlineNotice(text: _failureText(l10n, session)),
            },
        ],
      ),
    );
  }

  /// Closes the dialog and asks for the access again: the page behind shows
  /// the address to approve it at.
  void _askAccess() {
    ref.read(managementAccessProvider.notifier).request(const ['providers']);
    Navigator.pop(context);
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

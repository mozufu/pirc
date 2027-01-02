import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_client/pirc_client.dart';

import '../cache/snapshot_reads.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../connection/hints.dart';
import '../connection/storage.dart';

/// Whether the Gateway keeps the language of replies.
final replyLanguageSupportedProvider = Provider<bool>(
  (ref) => ref.watch(
    knownCapabilitiesProvider.select(
      (capabilities) => capabilities?.supportsReplyLanguage ?? false,
    ),
  ),
);

/// What the Gateway keeps of the language of replies.
final replyLanguageProvider = FutureProvider.autoDispose<ReplyPreference>(
  (ref) => AgentPreferencesApi(requireApi(ref)).replyLanguage(),
);

/// The language the app is shown in at [context], as the Gateway names it.
ReplyLanguage shownLanguage(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? ReplyLanguage.traditionalChinese
    : ReplyLanguage.english;

final _reachableProvider = Provider<bool>(
  (ref) =>
      ref.watch(replyLanguageSupportedProvider) &&
      ref.watch(appConnectionStateProvider) == AppConnectionState.online,
);

/// Tells the Gateway the language the app is shown in, which replies follow
/// unless the user chose one: the first time, and when it changes on this
/// device. Another device in another language does not change it by being
/// opened.
class AppLanguageReport extends ConsumerStatefulWidget {
  const AppLanguageReport({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLanguageReport> createState() => _AppLanguageReportState();
}

class _AppLanguageReportState extends ConsumerState<AppLanguageReport> {
  ReplyLanguage? _shown;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    ref.listenManual(_reachableProvider, (_, reachable) {
      if (reachable) unawaited(_tell());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shown = shownLanguage(context);
    if (shown == _shown) return;
    _shown = shown;
    unawaited(_tell());
  }

  Future<void> _tell() async {
    if (_running) return;
    _running = true;
    try {
      ReplyLanguage? told;
      while (mounted && told != _shown && ref.read(_reachableProvider)) {
        final shown = told = _shown!;
        final api = ref.read(apiProvider);
        if (api == null) return;
        final prefs = ref.read(sharedPreferencesProvider);
        final preferences = AgentPreferencesApi(api);
        final before = prefs.getString(PrefKeys.toldLanguage);
        final known = (await preferences.replyLanguage()).appLanguage;
        final changed = before != null && before != shown.wire;
        if (known == null || (changed && known != shown)) {
          await preferences.setReplyLanguage(appLanguage: shown);
          if (mounted) ref.invalidate(replyLanguageProvider);
        }
        await prefs.setString(PrefKeys.toldLanguage, shown.wire);
      }
    } on PircException {
      // Told when the Gateway is next reached.
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

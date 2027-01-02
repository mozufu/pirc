import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../l10n/app_localizations.dart';
import 'composer/ime_keys.dart';
import 'chat/thread_data.dart';
import 'connection/data.dart';

/// One occurrence of the search query in a message.
@immutable
class MessageSearchMatch {
  const MessageSearchMatch({
    required this.messageId,
    required this.start,
    required this.end,
  });

  /// The message's stable ID, as passed in the scope's `messages`.
  final String messageId;

  /// UTF-16 offsets in the message's text.
  final int start;
  final int end;

  @override
  bool operator ==(Object other) =>
      other is MessageSearchMatch &&
      other.messageId == messageId &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(messageId, start, end);

  @override
  String toString() => 'MessageSearchMatch($messageId, $start..$end)';
}

/// The state of the in-conversation search opened by a header button or
/// Ctrl/Cmd+F.
///
/// A provider owns the controller and disposes it; [MessageSearchScope]
/// renders the inline bar and moves the timeline to the current match.
class MessageSearchController extends ChangeNotifier {
  MessageSearchController();

  bool _isOpen = false;
  String _query = '';
  List<MessageSearchMatch> _matches = const [];
  int _currentIndex = -1;
  int _navigationSerial = 0;
  int _focusRevision = 0;
  int _retryRevision = 0;
  bool _historyLoading = false;
  bool _historyFailed = false;
  List<({String id, String text})> _messages = const [];

  /// Whether the inline search bar is shown.
  bool get isOpen => _isOpen;

  /// The raw field text. Matching ignores surrounding whitespace.
  String get query => _query;

  /// Every occurrence, in message order (oldest first) and text order.
  List<MessageSearchMatch> get matches => _matches;

  /// Index into [matches], or -1 when there is no match.
  int get currentIndex => _currentIndex;

  MessageSearchMatch? get current =>
      _currentIndex >= 0 && _currentIndex < _matches.length
      ? _matches[_currentIndex]
      : null;

  /// True while older pages are being fetched for full-history search.
  bool get historyLoading => _historyLoading;

  /// True when fetching older pages failed; loaded messages still search.
  bool get historyFailed => _historyFailed;

  /// Bumped whenever a new match should be navigated to.
  @visibleForTesting
  int get navigationSerial => _navigationSerial;

  /// Bumped on every [open]; the bar focuses and selects its text.
  @visibleForTesting
  int get focusRevision => _focusRevision;

  /// Bumped by [retryHistory].
  @visibleForTesting
  int get retryRevision => _retryRevision;

  /// Opens the search and asks the bar to focus its field. Calling it while
  /// already open focuses and selects the field again.
  void open() {
    _isOpen = true;
    _focusRevision++;
    notifyListeners();
  }

  /// Closes the search, clears the query/matches and leaves the history
  /// load to the scope (which cancels it).
  void close() {
    final changed =
        _isOpen ||
        _query.isNotEmpty ||
        _matches.isNotEmpty ||
        _currentIndex != -1 ||
        _historyLoading ||
        _historyFailed;
    _isOpen = false;
    _query = '';
    _matches = const [];
    _currentIndex = -1;
    _navigationSerial++;
    _historyLoading = false;
    _historyFailed = false;
    if (changed) notifyListeners();
  }

  /// Replaces the query and searches the currently known messages at once.
  void setQuery(String value) {
    if (value == _query) return;
    _query = value;
    final empty = value.trim().isEmpty;
    if (empty) {
      _matches = const [];
      _currentIndex = -1;
      _navigationSerial++;
      _historyLoading = false;
      _historyFailed = false;
    } else {
      // A new query may try the older pages again.
      _historyFailed = false;
      _recompute(resetSelection: true);
    }
    notifyListeners();
  }

  /// Selects the next occurrence, wrapping at the end.
  void nextMatch() {
    if (_matches.isEmpty) return;
    _currentIndex = (_currentIndex + 1) % _matches.length;
    _navigationSerial++;
    notifyListeners();
  }

  /// Selects the previous occurrence, wrapping at the start.
  void previousMatch() {
    if (_matches.isEmpty) return;
    _currentIndex = (_currentIndex - 1 + _matches.length) % _matches.length;
    _navigationSerial++;
    notifyListeners();
  }

  /// Asks the scope to try loading the remaining history again.
  void retryHistory() {
    if (!_isOpen || _query.trim().isEmpty || _historyLoading) return;
    _historyFailed = false;
    _retryRevision++;
    notifyListeners();
  }

  /// Replaces the searchable snapshot. Matches are recomputed only when the
  /// content changed; an unchanged current match keeps its selection.
  void updateMessages(List<({String id, String text})> messages) {
    if (_sameMessages(_messages, messages)) return;
    // History pages prepend older messages. Reuse matches in the unchanged
    // suffix instead of running the query over the whole history per page.
    var prefix = messages.length - _messages.length;
    if (prefix > 0 && _query.trim().isNotEmpty) {
      for (var i = 0; i < _messages.length; i++) {
        if (messages[prefix + i] != _messages[i]) {
          prefix = 0;
          break;
        }
      }
    }
    _messages = List.unmodifiable(messages);
    _recompute(resetSelection: false, prefix: prefix);
    notifyListeners();
  }

  /// Stores the outcome of fetching older pages. Internal to the scope.
  void _setHistory({required bool loading, required bool failed}) {
    if (_historyLoading == loading && _historyFailed == failed) return;
    _historyLoading = loading;
    _historyFailed = failed;
    notifyListeners();
  }

  static bool _sameMessages(
    List<({String id, String text})> a,
    List<({String id, String text})> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id || a[i].text != b[i].text) return false;
    }
    return true;
  }

  void _recompute({required bool resetSelection, int prefix = 0}) {
    final needle = _query.trim();
    final previous = current;
    final next = <MessageSearchMatch>[];
    if (needle.isNotEmpty) {
      final pattern = RegExp(RegExp.escape(needle), caseSensitive: false);
      final changed = prefix > 0 ? _messages.take(prefix) : _messages;
      for (final message in changed) {
        if (message.text.isEmpty) continue;
        for (final occurrence in pattern.allMatches(message.text)) {
          next.add(
            MessageSearchMatch(
              messageId: message.id,
              start: occurrence.start,
              end: occurrence.end,
            ),
          );
        }
      }
    }
    if (prefix > 0) next.addAll(_matches);
    _matches = List.unmodifiable(next);
    if (_matches.isEmpty) {
      if (_currentIndex != -1) {
        _currentIndex = -1;
        _navigationSerial++;
      }
      return;
    }
    var index = -1;
    if (!resetSelection && previous != null) {
      index = _matches.indexOf(previous);
      if (index < 0) {
        // The message text changed while streaming; stay in the same message
        // on its closest remaining occurrence.
        index = _matches.indexWhere((m) => m.messageId == previous.messageId);
      }
    }
    if (index < 0) index = 0;
    final changed =
        resetSelection || previous == null || _matches[index] != previous;
    _currentIndex = index;
    if (changed) _navigationSerial++;
  }
}

/// A message of a conversation of Chat to go to, until it is on screen. Set
/// before its conversation opens.
class WantedMessage extends Notifier<({String chatKey, String id})?> {
  @override
  ({String chatKey, String id})? build() => null;

  void show(String chatKey, String id) => state = (chatKey: chatKey, id: id);

  /// It was found, or nobody waits for it any more.
  void done(String id) {
    if (ref.mounted && state?.id == id) state = null;
  }
}

final wantedMessageProvider =
    NotifierProvider<WantedMessage, ({String chatKey, String id})?>(
      WantedMessage.new,
    );

/// Couples a timeline to one [MessageSearchController].
///
/// Pass the messages shown by the timeline oldest first. For a chat or group
/// pass [chatKey] (the same key as `threadControllerProvider`) and the scope
/// loads every older page through [ThreadController.loadAllHistory]; for a
/// work timeline leave [chatKey] null because its snapshot already holds all
/// messages.
///
/// Wrap every message row in [MessageSearchRow] and call
/// [MessageSearchScope.shouldExpand] when deciding whether a message is
/// expanded. [shouldExpand] is true while the message holds the current
/// match, so the matched part of a collapsed message is laid out before the
/// scope positions the exact match.
class MessageSearchScope extends ConsumerStatefulWidget {
  const MessageSearchScope({
    super.key,
    required this.controller,
    required this.messages,
    this.textOf = const {},
    this.chatKey,
    required this.child,
  });

  final MessageSearchController controller;

  /// Messages with their searchable text, oldest first.
  final List<({String id, String text})> messages;

  /// By message ID, what a reader sees of a message whose text is a source
  /// (Markdown). The search looks through that, so markers inside a phrase do
  /// not hide it.
  final Map<String, String Function(String source)> textOf;

  /// A chat's key (`pot:<id>` or a thread ID); null for a full snapshot.
  final String? chatKey;

  final Widget child;

  /// Whether [id]'s message should be expanded because it holds the current
  /// search match. Call from a build context below [MessageSearchScope];
  /// the caller rebuilds when the current match moves.
  static bool shouldExpand(BuildContext context, String id) {
    final info = context
        .dependOnInheritedWidgetOfExactType<_MessageSearchScopeInfo>();
    return info != null && info.expandedId == id;
  }

  @override
  ConsumerState<MessageSearchScope> createState() => _MessageSearchScopeState();
}

class _MessageSearchScopeState extends ConsumerState<MessageSearchScope> {
  final _expanded = ValueNotifier<String?>(null);
  final _rows = <String, Set<_MessageSearchRowState>>{};

  ProviderSubscription<ThreadView>? _threadSubscription;
  ProviderSubscription<ApiClient?>? _apiSubscription;
  ThreadController? _historyNotifier;
  bool _historyActive = false;
  int _historyRun = 0;

  bool _wasOpen = false;
  String _lastQuery = '';
  int _lastNavigationSerial = 0;
  int _lastRetryRevision = 0;

  int _navigationToken = 0;
  double? _lastAppliedPixels;

  // A message to go to that no search found.
  ProviderSubscription<({String chatKey, String id})?>? _wantedSubscription;
  WantedMessage? _wantedMessage;
  String? _wanted;
  bool _wantedLoading = false;
  final _shownId = ValueNotifier<String?>(null);
  Timer? _shownTimer;

  bool _tickerEnabled = true;
  Route<dynamic>? _route;
  Element? _conversationBoundary;
  bool _hasRouterBackDispatcher = false;

  @override
  void initState() {
    super.initState();
    _wasOpen = widget.controller.isOpen;
    _lastQuery = widget.controller.query;
    _lastNavigationSerial = widget.controller.navigationSerial;
    _lastRetryRevision = widget.controller.retryRevision;
    widget.controller.addListener(_onControllerChanged);
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    _listenApi();
    _listenThread();
    _listenWanted();
    _syncMessages();
    _expanded.value = _expandedId;
    if (widget.controller.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ensureHistoryRunning();
        final current = widget.controller.current;
        if (current != null) _startNavigation(current);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _route = ModalRoute.of(context);
    final self = context as Element;
    _conversationBoundary = _findScaffoldElement(self) ?? self;
    _hasRouterBackDispatcher =
        Router.maybeOf(context)?.backButtonDispatcher != null;
  }

  @override
  void didUpdateWidget(MessageSearchScope old) {
    super.didUpdateWidget(old);
    if (old.chatKey != widget.chatKey) {
      _cancelHistory();
      _listenApi();
      _listenThread();
      _listenWanted();
    }
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onControllerChanged);
      _cancelHistory();
      _cancelNavigation();
      widget.controller.addListener(_onControllerChanged);
      _wasOpen = widget.controller.isOpen;
      _lastQuery = widget.controller.query;
      _lastNavigationSerial = widget.controller.navigationSerial;
      _lastRetryRevision = widget.controller.retryRevision;
      _syncMessages();
      _syncExpanded();
      if (widget.controller.isOpen) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _ensureHistoryRunning();
          final current = widget.controller.current;
          if (current != null) _startNavigation(current);
        });
      }
      return;
    }
    _syncMessages();
    _ensureHistoryRunning();
    if (_wanted != null) _goToWanted();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    widget.controller.removeListener(_onControllerChanged);
    _threadSubscription?.close();
    _threadSubscription = null;
    _apiSubscription?.close();
    _apiSubscription = null;
    _wantedSubscription?.close();
    if (_wanted case final id?) {
      final message = _wantedMessage!;
      Future.microtask(() => message.done(id));
    }
    _shownTimer?.cancel();
    _cancelHistory();
    _cancelNavigation();
    _rows.clear();
    _expanded.dispose();
    _shownId.dispose();
    super.dispose();
  }

  /// A closed search compares nothing; opening it takes the messages of then.
  void _syncMessages() {
    if (!widget.controller.isOpen) {
      _shown.clear();
      return;
    }
    widget.controller.updateMessages([
      for (final message in widget.messages)
        (id: message.id, text: _shownText(message)),
    ]);
  }

  /// Read once for each source while the search is open.
  final _shown = <String, ({String source, String text})>{};

  String _shownText(({String id, String text}) message) {
    final read = widget.textOf[message.id];
    if (read == null) return message.text;
    final known = _shown[message.id];
    if (known != null && known.source == message.text) return known.text;
    final text = read(message.text);
    _shown[message.id] = (source: message.text, text: text);
    return text;
  }

  String? get _expandedId {
    final controller = widget.controller;
    if (!controller.isOpen) return null;
    return controller.current?.messageId;
  }

  void _syncExpanded() {
    final id = _expandedId;
    if (_expanded.value != id) _expanded.value = id;
  }

  Element? _findScaffoldElement(Element element) {
    Element? found;
    element.visitAncestorElements((ancestor) {
      if (ancestor.widget is Scaffold) {
        found = ancestor;
        return false;
      }
      return true;
    });
    return found;
  }

  /// Whether this conversation is the visible, topmost branch, not a hidden
  /// tab or a pane covered by another layer.
  bool _isActiveForShortcut() {
    if (!mounted || !_tickerEnabled) return false;
    final route = _route;
    if (route != null && (!route.isCurrent || !route.isActive)) return false;
    final local = Navigator.maybeOf(context);
    final root = Navigator.maybeOf(context, rootNavigator: true);
    if (root != null && root != local && root.canPop()) return false;
    return true;
  }

  Element? _focusedEditable() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext is! Element) return null;
    Element? editor;
    if (focusContext.widget is EditableText) editor = focusContext;
    if (editor == null) {
      focusContext.visitAncestorElements((ancestor) {
        if (ancestor.widget is EditableText) {
          editor = ancestor;
          return false;
        }
        return true;
      });
    }
    return editor;
  }

  bool _isDescendantOf(Element ancestor, Element child) {
    if (identical(ancestor, child)) return true;
    var found = false;
    child.visitAncestorElements((candidate) {
      if (identical(candidate, ancestor)) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  /// A focused editor in another pane or branch keeps its own Ctrl/Cmd+F and
  /// Escape handling; the conversation only claims keys focused in its own
  /// page (its timeline, composer, header or search field).
  bool _editorFocusIsOutsideConversation() {
    final editor = _focusedEditable();
    if (editor == null) return false;
    final boundary = _conversationBoundary;
    if (boundary == null) return false;
    return !_isDescendantOf(boundary, editor);
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (!_isActiveForShortcut()) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyF) {
      final keyboard = HardwareKeyboard.instance;
      final modifier = keyboard.isControlPressed || keyboard.isMetaPressed;
      if (!modifier || keyboard.isAltPressed) return false;
      if (_editorFocusIsOutsideConversation()) return false;
      widget.controller.open();
      return true;
    }
    if (key == LogicalKeyboardKey.escape) {
      if (!widget.controller.isOpen) return false;
      if (_editorFocusIsOutsideConversation()) return false;
      if (imeClaimsKey(event)) return false;
      widget.controller.close();
      return true;
    }
    return false;
  }

  Future<bool> _handleBackButton() async {
    if (!mounted) return false;
    if (!_isActiveForShortcut()) return false;
    if (_editorFocusIsOutsideConversation()) return false;
    if (!widget.controller.isOpen) return false;
    widget.controller.close();
    return true;
  }

  void _listenApi() {
    _apiSubscription?.close();
    _apiSubscription = null;
    if (widget.chatKey == null) return;
    _apiSubscription = ref.listenManual<ApiClient?>(apiProvider, (
      previous,
      next,
    ) {
      if (!mounted || identical(previous, next)) return;
      // Another account or Gateway invalidates the paging in flight. Stop
      // it, drop the late result and let the reader retry on the new
      // connection; a completed search is left alone.
      final wasActive = _historyActive;
      _cancelHistory();
      if (!wasActive) return;
      final controller = widget.controller;
      if (controller.isOpen && controller.query.trim().isNotEmpty) {
        controller._setHistory(loading: false, failed: true);
      }
    });
  }

  void _listenThread() {
    _threadSubscription?.close();
    _threadSubscription = null;
    final key = widget.chatKey;
    if (key == null) return;
    _threadSubscription = ref.listenManual<ThreadView>(
      threadControllerProvider(key),
      (previous, next) {
        if (!mounted) return;
        final changed =
            previous?.thread?.id != next.thread?.id ||
            !identical(previous?.messages, next.messages) ||
            previous?.hasOlder != next.hasOlder;
        if (!changed) return;
        if (_wanted != null) _goToWanted();
        if (widget.controller.isOpen &&
            widget.controller.query.trim().isNotEmpty) {
          _ensureHistoryRunning();
        }
      },
    );
  }

  // ---------------------------------------------------------------------
  // A message to go to from another page.

  void _listenWanted() {
    _wantedSubscription?.close();
    _wantedSubscription = null;
    _wanted = null;
    final key = widget.chatKey;
    if (key == null) return;
    _wantedMessage = ref.read(wantedMessageProvider.notifier);
    _wantedSubscription = ref.listenManual(wantedMessageProvider, (_, next) {
      if (next == null || next.chatKey != key) return;
      _wanted = next.id;
      if (widget.controller.isOpen) widget.controller.close();
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _goToWanted())
        ..scheduleFrame();
    }, fireImmediately: true);
  }

  /// Goes to [_wanted] once it is there, and reads the pages before the
  /// loaded ones until it is.
  void _goToWanted() {
    final id = _wanted;
    final key = widget.chatKey;
    if (!mounted || id == null || key == null) return;
    if (widget.messages.any((message) => message.id == id)) {
      _wanted = null;
      ref.read(threadControllerProvider(key).notifier).cancelHistoryLoad();
      final match = MessageSearchMatch(messageId: id, start: 0, end: 0);
      _shownId.value = id;
      _shownTimer?.cancel();
      _shownTimer = Timer(
        const Duration(seconds: 2),
        () => _shownId.value = null,
      );
      _navigationToken++;
      _lastAppliedPixels = null;
      unawaited(_navigateTo(match, _navigationToken));
      final message = _wantedMessage!;
      Future.microtask(() => message.done(id));
      return;
    }
    final view = ref.read(threadControllerProvider(key));
    if (view.thread == null || !view.loaded || _wantedLoading) return;
    // Read, and on screen with the next frame.
    if (view.messages.any((message) => message.id == id)) return;
    if (!view.hasOlder) {
      // A page saved earlier does not know the newest messages.
      if (!view.saved) _wantedMissing(id);
      return;
    }
    _wantedLoading = true;
    unawaited(
      ref
          .read(threadControllerProvider(key).notifier)
          .loadAllHistory()
          .then((_) {}, onError: (Object _) {})
          .whenComplete(() {
            _wantedLoading = false;
            WidgetsBinding.instance
              ..addPostFrameCallback((_) {
                if (!mounted || _wanted != id) return;
                // What could not be read is not asked for again.
                final view = ref.read(threadControllerProvider(key));
                view.messages.any((message) => message.id == id)
                    ? _goToWanted()
                    : _wantedMissing(id);
              })
              ..scheduleFrame();
          }),
    );
  }

  void _wantedMissing(String id) {
    _wanted = null;
    final message = _wantedMessage!;
    Future.microtask(() {
      message.done(id);
      if (!mounted) return;
      showPircToast(context, AppLocalizations.of(context).messageNotFound);
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final controller = widget.controller;
    _syncExpanded();
    final isOpen = controller.isOpen;
    if (!isOpen) {
      final wasOpen = _wasOpen;
      _wasOpen = false;
      _lastQuery = controller.query;
      _lastNavigationSerial = controller.navigationSerial;
      _lastRetryRevision = controller.retryRevision;
      if (wasOpen) {
        _cancelHistory();
        _cancelNavigation();
      }
      return;
    }
    if (!_wasOpen) {
      _wasOpen = true;
      _syncMessages();
    }
    final query = controller.query;
    final queryEmpty = query.trim().isEmpty;
    final queryChanged = query != _lastQuery;
    final retryRequested = controller.retryRevision != _lastRetryRevision;
    _lastQuery = query;
    _lastRetryRevision = controller.retryRevision;

    if (queryEmpty) {
      _cancelHistory();
    } else if (retryRequested) {
      _ensureHistoryRunning(force: true);
    } else if (queryChanged) {
      _ensureHistoryRunning(force: true);
    } else {
      _ensureHistoryRunning();
    }

    if (controller.navigationSerial != _lastNavigationSerial) {
      _lastNavigationSerial = controller.navigationSerial;
      final current = controller.current;
      if (!queryEmpty && current != null) {
        _startNavigation(current);
      } else {
        _cancelNavigation();
      }
    }
  }

  // ---------------------------------------------------------------------
  // Full-history paging for chat keys.

  void _ensureHistoryRunning({bool force = false}) {
    final key = widget.chatKey;
    if (key == null || !mounted) return;
    final controller = widget.controller;
    if (!controller.isOpen || controller.query.trim().isEmpty) return;
    if (_historyActive) return;
    if (!force && controller.historyFailed) return;

    final ThreadView view;
    try {
      view = ref.read(threadControllerProvider(key));
    } on Object {
      return;
    }
    if (view.thread == null) return;
    if (!view.hasOlder) {
      if (controller.historyLoading || controller.historyFailed) {
        controller._setHistory(loading: false, failed: false);
      }
      return;
    }

    final run = ++_historyRun;
    final notifier = ref.read(threadControllerProvider(key).notifier);
    _historyActive = true;
    _historyNotifier = notifier;
    controller._setHistory(loading: true, failed: false);
    unawaited(_runHistory(notifier, run));
  }

  Future<void> _runHistory(ThreadController notifier, int run) async {
    var complete = false;
    Object? error;
    try {
      complete = await notifier.loadAllHistory();
    } catch (caught) {
      error = caught;
    }
    if (!mounted || run != _historyRun) return;
    _historyActive = false;
    _historyNotifier = null;
    final controller = widget.controller;
    if (!controller.isOpen || controller.query.trim().isEmpty) return;
    if (error != null) {
      controller._setHistory(loading: false, failed: true);
    } else if (complete) {
      controller._setHistory(loading: false, failed: false);
    } else {
      // Cancelled by an account or connection change, or superseded by a
      // refresh. The pages loaded so far stay; the reader can retry.
      controller._setHistory(loading: false, failed: true);
    }
  }

  void _cancelHistory() {
    _historyRun++;
    _historyActive = false;
    _historyNotifier?.cancelHistoryLoad();
    _historyNotifier = null;
  }

  // ---------------------------------------------------------------------
  // Row registry.

  void _registerRow(String id, _MessageSearchRowState row) {
    (_rows[id] ??= <_MessageSearchRowState>{}).add(row);
  }

  void _unregisterRow(String id, _MessageSearchRowState row) {
    final rows = _rows[id];
    if (rows == null) return;
    rows.remove(row);
    if (rows.isEmpty) _rows.remove(id);
  }

  _MessageSearchRowState? _rowFor(String id) {
    final rows = _rows[id];
    if (rows == null) return null;
    for (final row in rows) {
      if (row.mounted) return row;
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Moving the lazy reversed timeline to a match.

  void _cancelNavigation() {
    _navigationToken++;
    _lastAppliedPixels = null;
  }

  void _startNavigation(MessageSearchMatch match) {
    _navigationToken++;
    _lastAppliedPixels = null;
    final token = _navigationToken;
    unawaited(_navigateTo(match, token));
  }

  bool _isCurrentNavigation(MessageSearchMatch match, int token) {
    if (!mounted || token != _navigationToken) return false;
    final controller = widget.controller;
    if (!controller.isOpen) return _shownId.value == match.messageId;
    return controller.current == match;
  }

  Future<void> _navigateTo(MessageSearchMatch match, int token) async {
    await WidgetsBinding.instance.endOfFrame;
    if (!_isCurrentNavigation(match, token)) return;

    var lower = 0.0;
    var upper = 1.0;
    var haveBounds = false;
    var lastMin = 0.0;
    var lastMax = 0.0;
    for (var attempt = 0; attempt < 32; attempt++) {
      if (!_isCurrentNavigation(match, token)) return;
      final row = _rowFor(match.messageId);
      if (row != null) {
        if (!mounted || !row.mounted) {
          await WidgetsBinding.instance.endOfFrame;
          continue;
        }
        final rowObject = row.context.findRenderObject();
        if (rowObject is! RenderBox ||
            !rowObject.attached ||
            !rowObject.hasSize) {
          await WidgetsBinding.instance.endOfFrame;
          continue;
        }
        _revealRowMatch(row, match, token);
        return;
      }

      final messages = widget.messages;
      final ordinals = <String, int>{};
      for (var i = 0; i < messages.length; i++) {
        ordinals.putIfAbsent(messages[i].id, () => i);
      }
      final targetIndex = ordinals[match.messageId];
      if (targetIndex == null) return;

      final scrollable = _mountedScrollable();
      if (scrollable == null) return;
      final position = scrollable.position;
      if (!position.hasViewportDimension || !position.hasContentDimensions) {
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }
      final min = position.minScrollExtent;
      final max = position.maxScrollExtent;
      if (!min.isFinite || !max.isFinite || max <= min) return;
      if (!haveBounds || min != lastMin || max != lastMax) {
        lower = min;
        upper = max;
        haveBounds = true;
        lastMin = min;
        lastMax = max;
      } else {
        lower = lower.clamp(min, max).toDouble();
        upper = upper.clamp(min, max).toDouble();
      }

      final builtRows = <({int index, _MessageSearchRowState row})>[];
      for (final entry in _rows.entries) {
        final index = ordinals[entry.key];
        if (index == null) continue;
        for (final row in entry.value) {
          if (!row.mounted) continue;
          final object = row.context.findRenderObject();
          if (object is RenderBox && object.attached && object.hasSize) {
            builtRows.add((index: index, row: row));
            break;
          }
        }
      }
      builtRows.sort((a, b) => a.index.compareTo(b.index));

      final axis = scrollable.axisDirection;
      final vertical = axis == AxisDirection.up || axis == AxisDirection.down;
      final towardOlder = switch (axis) {
        AxisDirection.up || AxisDirection.left => 1.0,
        AxisDirection.down || AxisDirection.right => -1.0,
      };
      final pixels = position.pixels;

      if (builtRows.isEmpty) {
        // No row to measure: use the ordinal share of the scroll range.
        final lastIndex = messages.length - 1;
        if (lastIndex <= 0) return;
        final fraction = towardOlder > 0
            ? (lastIndex - targetIndex) / lastIndex
            : targetIndex / lastIndex;
        final candidate = (min + fraction * (max - min))
            .clamp(lower + 0.5, upper - 0.5)
            .toDouble();
        if ((candidate - pixels).abs() < 0.5) return;
        position.jumpTo(candidate);
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }

      final minIndex = builtRows.first.index;
      final maxIndex = builtRows.last.index;
      if (targetIndex >= minIndex && targetIndex <= maxIndex) {
        // The message lies between built neighbors but its row is not
        // registered: the row is not wrapped in MessageSearchRow.
        return;
      }

      final double? extentBetween = () {
        if (builtRows.length < 2) return null;
        final first = _rowStart(builtRows.first.row, vertical);
        final last = _rowStart(builtRows.last.row, vertical);
        if (first == null || last == null) return null;
        final indexGap = builtRows.last.index - builtRows.first.index;
        if (indexGap <= 0) return null;
        final distance = vertical
            ? (last.dy - first.dy).abs()
            : (last.dx - first.dx).abs();
        if (distance <= 0) return null;
        return distance / indexGap;
      }();
      double? pixelsPerRow = extentBetween;
      if (pixelsPerRow == null) {
        final firstRow = builtRows.first.row;
        if (!firstRow.mounted) return;
        final object = firstRow.context.findRenderObject();
        if (object is RenderBox && object.hasSize) {
          final extent = vertical ? object.size.height : object.size.width;
          if (extent > 0) pixelsPerRow = extent;
        }
      }

      final targetOlder = targetIndex < minIndex;
      // Record which side of the probe the target is on.
      if (targetOlder) {
        if (towardOlder > 0) {
          lower = math.max(lower, pixels);
        } else {
          upper = math.min(upper, pixels);
        }
      } else {
        if (towardOlder > 0) {
          upper = math.min(upper, pixels);
        } else {
          lower = math.max(lower, pixels);
        }
      }
      if (upper - lower <= 1) return;

      double? estimate;
      if (pixelsPerRow != null) {
        final gap = targetOlder
            ? minIndex - targetIndex
            : targetIndex - maxIndex;
        final sign = targetOlder ? towardOlder : -towardOlder;
        estimate = pixels + sign * gap * pixelsPerRow;
      }
      double candidate;
      if (estimate != null &&
          estimate > lower + 0.5 &&
          estimate < upper - 0.5 &&
          (estimate - pixels).abs() >= 1) {
        candidate = estimate;
      } else {
        candidate = (lower + upper) / 2;
      }
      candidate = candidate.clamp(lower + 0.5, upper - 0.5).toDouble();
      if ((candidate - pixels).abs() < 0.5) {
        candidate = (lower + upper) / 2;
      }
      if ((candidate - pixels).abs() < 0.5) return;
      position.jumpTo(candidate);
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  Offset? _rowStart(_MessageSearchRowState row, bool vertical) {
    final object = row.context.findRenderObject();
    if (object is! RenderBox || !object.attached || !object.hasSize) {
      return null;
    }
    final origin = object.localToGlobal(Offset.zero);
    return vertical ? Offset(0, origin.dy) : Offset(origin.dx, 0);
  }

  ScrollableState? _mountedScrollable() {
    for (final entry in _rows.entries) {
      for (final row in entry.value) {
        if (!row.mounted) continue;
        final scrollable = _ancestorScrollable(row.context);
        if (scrollable != null) return scrollable;
      }
    }
    return null;
  }

  ScrollableState? _ancestorScrollable(BuildContext context) {
    final element = context as Element?;
    ScrollableState? found;
    element?.visitAncestorElements((ancestor) {
      if (ancestor.widget is Scrollable) {
        final state = (ancestor as StatefulElement).state;
        if (state is ScrollableState) {
          found = state;
          return false;
        }
      }
      return true;
    });
    return found;
  }

  /// Scrolls [row]'s paragraph so [match] is visible, then follows any
  /// layout animation (for example an expanding bubble) for a few frames.
  void _revealRowMatch(
    _MessageSearchRowState row,
    MessageSearchMatch match,
    int token,
  ) {
    final jumped = _positionMatch(row, match);
    if (jumped) {
      if (WidgetsBinding.instance.hasScheduledFrame) {
        _settleMatch(row, match, token, 60);
      }
      return;
    }
    if (WidgetsBinding.instance.hasScheduledFrame) {
      _settleMatch(row, match, token, 60);
    }
  }

  void _settleMatch(
    _MessageSearchRowState row,
    MessageSearchMatch match,
    int token,
    int remaining,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          remaining <= 0 ||
          !_isCurrentNavigation(match, token) ||
          !row.mounted) {
        return;
      }
      final scrollable = _ancestorScrollable(row.context);
      if (scrollable == null) return;
      final position = scrollable.position;
      if (!position.hasPixels) return;
      final applied = _lastAppliedPixels;
      if (applied != null && (position.pixels - applied).abs() > 0.5) {
        // The reader or another handler scrolled; stop following.
        _lastAppliedPixels = null;
        return;
      }
      _lastAppliedPixels = null;
      final object = row.context.findRenderObject();
      if (object is! RenderBox || !object.attached || !object.hasSize) {
        return;
      }
      final jumped = _positionMatch(row, match);
      if (jumped || WidgetsBinding.instance.hasScheduledFrame) {
        _settleMatch(row, match, token, remaining - 1);
      }
    });
  }

  /// Returns true when the scroll position changed.
  bool _positionMatch(_MessageSearchRowState row, MessageSearchMatch match) {
    final scrollable = _ancestorScrollable(row.context);
    if (scrollable == null) return false;
    final position = scrollable.position;
    if (!position.hasPixels ||
        !position.hasViewportDimension ||
        !position.hasContentDimensions) {
      return false;
    }
    final rowObject = row.context.findRenderObject();
    if (rowObject is! RenderBox || !rowObject.attached || !rowObject.hasSize) {
      return false;
    }
    final viewportBox = scrollable.context.findRenderObject();
    if (viewportBox is! RenderBox ||
        !viewportBox.attached ||
        !viewportBox.hasSize) {
      return false;
    }
    final viewport = viewportBox.localToGlobal(Offset.zero) & viewportBox.size;
    final Rect target =
        _matchGlobalRect(rowObject, match) ?? _renderBounds(rowObject);
    final axis = scrollable.axisDirection;
    final vertical = axis == AxisDirection.up || axis == AxisDirection.down;
    final axisLength = vertical ? viewport.height : viewport.width;
    final inset = math.min(24.0, axisLength * 0.08);
    final start = vertical ? target.top : target.left;
    final end = vertical ? target.bottom : target.right;
    final viewStart = vertical ? viewport.top : viewport.left;
    final viewEnd = vertical ? viewport.bottom : viewport.right;
    if (start >= viewStart + inset && end <= viewEnd - inset) {
      return false;
    }
    final double delta;
    if (vertical) {
      final anchor = viewport.top + viewport.height * 0.42;
      final center = target.center.dy;
      delta = switch (axis) {
        AxisDirection.down => center - anchor,
        AxisDirection.up => anchor - center,
        _ => 0,
      };
    } else {
      final anchor = viewport.left + viewport.width * 0.42;
      final center = target.center.dx;
      delta = switch (axis) {
        AxisDirection.right => center - anchor,
        AxisDirection.left => anchor - center,
        _ => 0,
      };
    }
    final targetPixels = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((targetPixels - position.pixels).abs() < 0.5) return false;
    position.jumpTo(targetPixels);
    _lastAppliedPixels = targetPixels;
    return true;
  }

  Rect _renderBounds(RenderObject object) {
    if (object is RenderBox && object.hasSize) {
      return MatrixUtils.transformRect(
        object.getTransformTo(null),
        Offset.zero & object.size,
      );
    }
    return Rect.zero;
  }

  Rect? _matchGlobalRect(RenderObject rowObject, MessageSearchMatch match) {
    final boxes = _matchBoxesGlobal(rowObject, match);
    if (boxes.isEmpty) return null;
    var bounds = boxes.first;
    for (final box in boxes.skip(1)) {
      bounds = bounds.expandToInclude(box);
    }
    return bounds;
  }

  /// The global rectangles of the line boxes the match covers.
  List<Rect> _matchBoxesGlobal(
    RenderObject rowObject,
    MessageSearchMatch match,
  ) {
    String? text;
    for (final message in widget.messages) {
      if (message.id == match.messageId) {
        text = _shownText(message);
        break;
      }
    }
    if (text == null || text.isEmpty) return const [];
    final start = match.start.clamp(0, text.length).toInt();
    final end = match.end.clamp(start, text.length).toInt();
    if (end <= start) return const [];
    final needle = widget.controller.query.trim();
    if (needle.isEmpty) return const [];

    final paragraphs = <RenderParagraph>[];
    _collectParagraphs(rowObject, paragraphs);
    if (paragraphs.isEmpty) return const [];

    for (final paragraph in paragraphs) {
      if (!paragraph.attached || !paragraph.hasSize) continue;
      final base = paragraph.text.toPlainText().indexOf(text);
      if (base < 0) continue;
      final rects = _paragraphBoxesGlobal(paragraph, base + start, base + end);
      if (rects.isNotEmpty) return rects;
    }

    // A document has many paragraphs, and code inside a sentence is one of
    // its own: look through all of them as one text. Only the spaces between
    // them are not known, so none count.
    final pattern = RegExp(
      RegExp.escape(needle.replaceAll(_space, '')),
      caseSensitive: false,
    );
    final before = text.substring(0, start).replaceAll(_space, '').length;
    final ordinal = pattern
        .allMatches(text.replaceAll(_space, ''))
        .takeWhile((occurrence) => occurrence.start < before)
        .length;
    final drawn = _DrawnText()..add(rowObject);
    final found = pattern.allMatches(drawn.text).toList();
    if (found.isEmpty) return const [];
    final chosen = found[math.min(ordinal, found.length - 1)];
    return [
      for (final part in drawn.partsOf(chosen.start, chosen.end))
        ..._paragraphBoxesGlobal(part.paragraph, part.start, part.end),
    ];
  }

  void _collectParagraphs(RenderObject root, List<RenderParagraph> out) {
    if (root is RenderParagraph) {
      out.add(root);
      return;
    }
    root.visitChildren((child) {
      _collectParagraphs(child, out);
    });
  }

  List<Rect> _paragraphBoxesGlobal(
    RenderParagraph paragraph,
    int start,
    int end,
  ) {
    if (!paragraph.attached || !paragraph.hasSize) return const [];
    final length = paragraph.text.toPlainText().length;
    final s = start.clamp(0, length).toInt();
    final e = end.clamp(s, length).toInt();
    if (e <= s) return const [];
    final fallbackHeight = math.max(
      1.0,
      paragraph.getFullHeightForCaret(TextPosition(offset: s)),
    );
    try {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: s, extentOffset: e),
      );
      if (boxes.isNotEmpty) {
        final rects = <Rect>[];
        for (final box in boxes) {
          var local = box.toRect();
          if (local.width <= 0) {
            local = Rect.fromLTWH(local.left, local.top, 1, local.height);
          }
          if (local.height <= 0) {
            local = Rect.fromLTWH(
              local.left,
              local.top,
              local.width,
              fallbackHeight,
            );
          }
          final rect = MatrixUtils.transformRect(
            paragraph.getTransformTo(null),
            local,
          );
          if (rect.isFinite && rect.height >= 0) rects.add(rect);
        }
        if (rects.isNotEmpty) return rects;
      }
    } on Object {
      // Fall through to the caret box.
    }
    try {
      final position = TextPosition(offset: s);
      final offset = paragraph.getOffsetForCaret(position, Rect.zero);
      final height = paragraph.getFullHeightForCaret(position);
      final local = Rect.fromLTWH(
        offset.dx,
        offset.dy,
        1,
        height > 0 ? height : 1,
      );
      final rect = MatrixUtils.transformRect(
        paragraph.getTransformTo(null),
        local,
      );
      if (rect.isFinite) return [rect];
    } on Object {
      return const [];
    }
    return const [];
  }

  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            if (!controller.isOpen) return const SizedBox.shrink();
            return _MessageSearchBar(controller: controller);
          },
        ),
        Expanded(child: widget.child),
      ],
    );
    return _MessageSearchScopeAccess(
      state: this,
      child: _MessageSearchScopeInfo(
        expanded: _expanded,
        child: _hasRouterBackDispatcher
            ? BackButtonListener(
                onBackButtonPressed: _handleBackButton,
                child: content,
              )
            : content,
      ),
    );
  }
}

final _space = RegExp(r'\s+');
final _word = RegExp(r'\S+');

/// The text drawn in a row, in reading order and without its spaces, and where
/// each part of it is.
class _DrawnText {
  final _out = StringBuffer();
  final _parts = <({int at, RenderParagraph paragraph, int start, int end})>[];

  String get text => _out.toString();

  void add(RenderObject object) {
    if (object is! RenderParagraph) {
      object.visitChildren(add);
      return;
    }
    if (object.attached && object.hasSize) _addParagraph(object);
  }

  void _addParagraph(RenderParagraph paragraph) {
    final plain = paragraph.text.toPlainText();
    final inside = <RenderObject>[];
    paragraph.visitChildren(inside.add);
    var start = 0;
    void take(int end) {
      if (end <= start) return;
      for (final word in _word.allMatches(plain.substring(start, end))) {
        _parts.add((
          at: _out.length,
          paragraph: paragraph,
          start: start + word.start,
          end: start + word.end,
        ));
        _out.write(word[0]);
      }
    }

    for (final child in inside) {
      final hole = plain.indexOf('\ufffc', start);
      if (hole < 0) break;
      take(hole);
      _addInline(child);
      start = hole + 1;
    }
    take(plain.length);
  }

  void _addInline(RenderObject object) {
    if (object is RenderParagraph) {
      _addParagraph(object);
    } else {
      object.visitChildren(_addInline);
    }
  }

  /// Words that follow each other in one paragraph are one part, with the
  /// spaces between them.
  List<({RenderParagraph paragraph, int start, int end})> partsOf(
    int start,
    int end,
  ) {
    final parts = <({RenderParagraph paragraph, int start, int end})>[];
    for (final part in _parts) {
      final from = math.max(start, part.at) - part.at;
      final to = math.min(end - part.at, part.end - part.start);
      if (to <= from) continue;
      final joins =
          parts.isNotEmpty && identical(parts.last.paragraph, part.paragraph);
      final first = joins ? parts.removeLast().start : part.start + from;
      parts.add((
        paragraph: part.paragraph,
        start: first,
        end: part.start + to,
      ));
    }
    return parts;
  }
}

class _MessageSearchScopeAccess extends InheritedWidget {
  const _MessageSearchScopeAccess({required this.state, required super.child});

  final _MessageSearchScopeState state;

  @override
  bool updateShouldNotify(_MessageSearchScopeAccess oldWidget) =>
      oldWidget.state != state;
}

class _MessageSearchScopeInfo
    extends InheritedNotifier<ValueNotifier<String?>> {
  const _MessageSearchScopeInfo({
    required ValueNotifier<String?> expanded,
    required super.child,
  }) : super(notifier: expanded);

  String? get expandedId => notifier?.value;
}

/// Wraps one message row so the enclosing [MessageSearchScope] can find it,
/// including rows that are still outside the lazy list's built range.
class MessageSearchRow extends StatefulWidget {
  const MessageSearchRow({super.key, required this.id, required this.child});

  /// The message ID from the scope's `messages`.
  final String id;
  final Widget child;

  @override
  State<MessageSearchRow> createState() => _MessageSearchRowState();
}

class _MessageSearchRowState extends State<MessageSearchRow> {
  _MessageSearchScopeState? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final access = context
        .dependOnInheritedWidgetOfExactType<_MessageSearchScopeAccess>();
    final next = access?.state;
    if (!identical(next, _scope)) {
      _scope?._unregisterRow(widget.id, this);
      _scope = next;
      _scope?._registerRow(widget.id, this);
    }
  }

  @override
  void didUpdateWidget(MessageSearchRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _scope?._unregisterRow(oldWidget.id, this);
      _scope?._registerRow(widget.id, this);
    }
  }

  @override
  void dispose() {
    _scope?._unregisterRow(widget.id, this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    if (scope == null) return widget.child;
    final theme = Theme.of(context);
    final tokens = theme.extension<PircColorTokens>();
    final base = tokens?['status.warning'] ?? theme.colorScheme.tertiary;
    final dark = theme.brightness == Brightness.dark;
    final duration = PircMotionPolicy.of(context).moves
        ? PircMotion.standard
        : Duration.zero;
    return CustomPaint(
      foregroundPainter: _MatchHighlightPainter(
        scope: scope,
        row: this,
        rowId: widget.id,
        controller: scope.widget.controller,
        fill: base.withValues(alpha: dark ? 0.28 : 0.22),
        border: base.withValues(alpha: dark ? 0.5 : 0.42),
      ),
      child: ValueListenableBuilder(
        valueListenable: scope._shownId,
        child: widget.child,
        builder: (_, shown, child) => AnimatedContainer(
          key: const ValueKey('shown-message'),
          duration: duration,
          decoration: BoxDecoration(
            color: base.withValues(
              alpha: shown == widget.id ? (dark ? 0.28 : 0.22) : 0,
            ),
            borderRadius: BorderRadius.circular(PircRadius.bubble),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Paints the current match over [MessageSearchRow]'s own child only.
///
/// It reads the laid-out paragraphs at paint time, so the range follows
/// scrolling, text reflow, selection and an expanding or collapsing bubble
/// without a second overlay or a layout change.
class _MatchHighlightPainter extends CustomPainter {
  _MatchHighlightPainter({
    required this.scope,
    required this.row,
    required this.rowId,
    required this.controller,
    required this.fill,
    required this.border,
  }) : super(repaint: controller);

  final _MessageSearchScopeState scope;
  final _MessageSearchRowState row;
  final String rowId;
  final MessageSearchController controller;
  final Color fill;
  final Color border;

  @override
  void paint(Canvas canvas, Size size) {
    if (!scope.mounted || !row.mounted || !controller.isOpen) return;
    final match = controller.current;
    if (match == null || match.messageId != rowId) return;
    final rowObject = row.context.findRenderObject();
    if (rowObject is! RenderBox || !rowObject.attached || !rowObject.hasSize) {
      return;
    }
    final boxes = scope._matchBoxesGlobal(rowObject, match);
    if (boxes.isEmpty) return;
    final bounds = Offset.zero & size;
    final fillPaint = Paint()
      ..color = fill
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final global in boxes) {
      final topLeft = rowObject.globalToLocal(global.topLeft);
      final bottomRight = rowObject.globalToLocal(global.bottomRight);
      final rect = Rect.fromLTRB(
        topLeft.dx - 2,
        topLeft.dy - 1,
        bottomRight.dx + 2,
        bottomRight.dy + 1,
      ).intersect(bounds);
      if (rect.width <= 0 || rect.height <= 0) continue;
      final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(3));
      canvas.drawRRect(rrect, fillPaint);
      canvas.drawRRect(rrect, borderPaint);
    }
  }

  @override
  bool shouldRepaint(_MatchHighlightPainter oldDelegate) =>
      oldDelegate.scope != scope ||
      oldDelegate.row != row ||
      oldDelegate.rowId != rowId ||
      oldDelegate.controller != controller ||
      oldDelegate.fill != fill ||
      oldDelegate.border != border;

  @override
  bool shouldRebuildSemantics(_MatchHighlightPainter oldDelegate) => false;
}

class _MessageSearchBar extends StatefulWidget {
  const _MessageSearchBar({required this.controller});

  final MessageSearchController controller;

  @override
  State<_MessageSearchBar> createState() => _MessageSearchBarState();
}

class _MessageSearchBarState extends State<_MessageSearchBar> {
  late final TextEditingController _text;
  late final FocusNode _focus;
  late int _focusRevision;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.controller.query);
    _focus = FocusNode(debugLabel: 'message-search');
    _focusRevision = widget.controller.focusRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusAndSelect());
  }

  @override
  void didUpdateWidget(_MessageSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controller = widget.controller;
    if (controller.focusRevision != _focusRevision) {
      _focusRevision = controller.focusRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusAndSelect());
    }
    if (controller.query != _text.text) {
      _text.value = TextEditingValue(
        text: controller.query,
        selection: TextSelection.collapsed(offset: controller.query.length),
      );
    }
  }

  void _focusAndSelect() {
    if (!mounted) return;
    _focus.requestFocus();
    _text.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _text.text.length,
    );
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final controller = widget.controller;
    final hasMatches = controller.matches.isNotEmpty;
    final enabled = hasMatches;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): controller.close,
      },
      child: Container(
        key: const ValueKey('message-search-bar'),
        color: PircColorTokens.of(context)['surface.page'],
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: ImeKeyGuard(
                    child: TextField(
                      contextMenuBuilder: pircTextMenu,
                      key: const ValueKey('message-search-field'),
                      controller: _text,
                      focusNode: _focus,
                      onChanged: controller.setQuery,
                      onSubmitted: (_) {
                        if (controller.matches.isNotEmpty) {
                          controller.nextMatch();
                        }
                      },
                      textInputAction: TextInputAction.search,
                      style: pircSearchTextStyle,
                      decoration: pircCompactSearchDecoration(
                        context,
                        hint: l10n.searchMessages,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('message-search-previous'),
                  tooltip: l10n.previousMatch,
                  onPressed: enabled ? controller.previousMatch : null,
                  icon: const Icon(LucideIcons.chevronUp, size: 18),
                ),
                IconButton(
                  key: const ValueKey('message-search-next'),
                  tooltip: l10n.nextMatch,
                  onPressed: enabled ? controller.nextMatch : null,
                  icon: const Icon(LucideIcons.chevronDown, size: 18),
                ),
                IconButton(
                  key: const ValueKey('message-search-close'),
                  tooltip: l10n.close,
                  onPressed: controller.close,
                  icon: const Icon(LucideIcons.x, size: 18),
                ),
              ],
            ),
            _status(context, l10n),
          ],
        ),
      ),
    );
  }

  Widget _status(BuildContext context, AppLocalizations l10n) {
    final controller = widget.controller;
    if (controller.query.trim().isEmpty) return const SizedBox.shrink();
    final colors = PircColorTokens.of(context);
    final style = TextStyle(
      fontSize: PircType.caption.size,
      height: 18 / PircType.caption.size,
      color: colors['text.muted'],
    );
    final status = <Widget>[];
    if (controller.matches.isNotEmpty) {
      final current = controller.currentIndex < 0
          ? 1
          : controller.currentIndex + 1;
      status.add(
        Text(
          l10n.searchMatchCount(current, controller.matches.length),
          style: style,
        ),
      );
    }
    if (controller.historyLoading) {
      status.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const PircProgress(size: PircProgressSize.compact),
            const SizedBox(width: 6),
            Flexible(child: Text(l10n.searchHistoryLoading, style: style)),
          ],
        ),
      );
    } else if (controller.historyFailed) {
      status.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                l10n.searchHistoryFailed,
                style: style.copyWith(color: colors['status.danger']),
              ),
            ),
            TextButton(
              key: const ValueKey('message-search-retry'),
              onPressed: controller.retryHistory,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: PircSpacing.stackSm,
                ),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(l10n.retry),
            ),
          ],
        ),
      );
    } else if (controller.matches.isEmpty) {
      status.add(Text(l10n.searchNoMatches, style: style));
    }
    if (status.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 8, 0),
      child: Semantics(
        liveRegion: true,
        child: Wrap(
          spacing: PircSpacing.stackSm,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: status,
        ),
      ),
    );
  }
}

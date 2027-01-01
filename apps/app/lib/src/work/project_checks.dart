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
import '../connection/hints.dart';
import '../diagnostics/shown_error.dart';
import '../leave_guard.dart';
import '../router.dart' show AppTab;
import '../settings/settings_widgets.dart';
import 'project_screen.dart' show projectOpen;

/// The editor dialog's inputs and available ordering actions.
@immutable
class ProjectCheckEditorRequest {
  const ProjectCheckEditorRequest({
    required this.limits,
    required this.initial,
    required this.canMoveUp,
    required this.canMoveDown,
  });

  final CheckLimits limits;
  final CheckSpec? initial;
  final bool canMoveUp;
  final bool canMoveDown;
}

/// What the check editor returns when the user saves, reorders or removes.
sealed class ProjectCheckEditResult {
  const ProjectCheckEditResult();
}

class ProjectCheckSave extends ProjectCheckEditResult {
  const ProjectCheckSave(this.check);
  final CheckSpec check;
}

class ProjectCheckRemove extends ProjectCheckEditResult {
  const ProjectCheckRemove();
}

class ProjectCheckMove extends ProjectCheckEditResult {
  const ProjectCheckMove(this.by);
  final int by;
}

enum _LoadFailure { failed, denied }

enum _NoticeAction { none, checkStatus, retryRead }

/// The widget key identity of a project's checks tab. Workspace, Gateway and
/// account each belong to the declaration and its revision, so changing one
/// starts a fresh tab instead of reusing the old draft or pending request.
String projectChecksTabKey({
  required String workspaceId,
  Uri? gateway,
  String? account,
}) => 'project-checks|$workspaceId|${gateway ?? ''}|${account ?? ''}';

@immutable
class _RequestStamp {
  const _RequestStamp({
    required this.api,
    required this.gateway,
    required this.account,
    required this.epoch,
  });

  final ApiClient api;
  final Uri? gateway;
  final String? account;
  final int epoch;
}

@immutable
class _Notice {
  const _Notice(
    this.text, {
    this.unknown = false,
    this.info = false,
    this.action = _NoticeAction.none,
    this.requestId,
  });

  final String text;
  final String? requestId;
  final bool unknown;
  final bool info;
  final _NoticeAction action;
}

/// A project's verification checks (P79): the owner's commands in run order,
/// the project's timeout per check, and an explicit save with the revision
/// that was read. Clearing is an edit that is saved like any other.
class ProjectChecksTab extends ConsumerStatefulWidget {
  const ProjectChecksTab({
    super.key,
    required this.workspaceId,
    required this.editCheck,
  });

  final String workspaceId;

  /// Opens the shared form dialog for one check and returns its action.
  final Future<ProjectCheckEditResult?> Function(
    BuildContext context,
    ProjectCheckEditorRequest request,
  )
  editCheck;

  @override
  ConsumerState<ProjectChecksTab> createState() => _ProjectChecksTabState();
}

class _ProjectChecksTabState extends ConsumerState<ProjectChecksTab>
    with AutomaticKeepAliveClientMixin {
  ChecksSettings? _settings;
  List<CheckSpec> _checks = const [];
  int _revision = 0;
  CheckLimits _limits = const CheckLimits();
  final _timeout = TextEditingController();

  bool _loaded = false;
  bool _reading = false;
  bool _saving = false;
  bool _checking = false;
  bool _saved = false;
  bool _unknown = false;
  bool _permissionDenied = false;
  bool _needsRead = false;
  bool _writeDenied = false;
  bool _editing = false;
  int _connectionEpoch = 0;

  /// The revision the save with an unknown outcome was sent with.
  int _sentRevision = 0;
  _LoadFailure? _loadFailure;

  /// The ID of the read that [_LoadFailure.failed] names, when it helps.
  String? _loadRequestId;
  _Notice? _notice;
  String? _timeoutError;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _timeout.text = '${_limits.defaultTimeoutSeconds}';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _onConnectionChanged(
        AppConnectionState.connecting,
        ref.read(appConnectionStateProvider),
      );
    });
  }

  @override
  void dispose() {
    _timeout.dispose();
    super.dispose();
  }

  bool get _isOnline =>
      ref.read(appConnectionStateProvider) == AppConnectionState.online;

  _RequestStamp? _stamp(ApiClient? api) {
    final connection = ref.read(connectionProvider).connection;
    if (api == null || connection == null) return null;
    return _RequestStamp(
      api: api,
      gateway: connection.gateway,
      account: connection.account,
      epoch: _connectionEpoch,
    );
  }

  bool _identityMatches(_RequestStamp stamp) {
    final connection = ref.read(connectionProvider).connection;
    return connection?.gateway == stamp.gateway &&
        connection?.account == stamp.account;
  }

  /// Whether the connection that sent a request is still the current one.
  bool _stillCurrent(_RequestStamp stamp) =>
      mounted &&
      _connectionEpoch == stamp.epoch &&
      _identityMatches(stamp) &&
      ref.read(apiProvider) == stamp.api &&
      _isOnline;

  bool _sameChecks(List<CheckSpec> a, List<CheckSpec> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _denyAndClear() {
    _reading = false;
    _saving = false;
    _checking = false;
    _loaded = false;
    _settings = null;
    _checks = const [];
    _revision = 0;
    _limits = const CheckLimits();
    _loadFailure = _LoadFailure.denied;
    _permissionDenied = true;
    _unknown = false;
    _needsRead = false;
    _writeDenied = false;
    _saved = false;
    _notice = null;
    _timeoutError = null;
  }

  void _scheduleRefreshIfNeeded() {
    if (!mounted ||
        !_isOnline ||
        _reading ||
        _saving ||
        _checking ||
        _unknown ||
        _needsRead ||
        _writeDenied ||
        _editing) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isOnline || _reading) return;
      if (!_loaded) {
        if (!_permissionDenied && !_editing) unawaited(_load());
      } else if (!_dirty &&
          !_saving &&
          !_checking &&
          !_unknown &&
          !_needsRead &&
          !_writeDenied &&
          !_editing) {
        unawaited(_load(silent: true));
      }
    });
  }

  bool get _editable =>
      _isOnline &&
      _loaded &&
      !_reading &&
      !_saving &&
      !_checking &&
      !_unknown &&
      !_needsRead &&
      !_writeDenied;

  int? get _parsedTimeout => int.tryParse(_timeout.text.trim());

  bool get _validTimeout {
    final value = _parsedTimeout;
    return value != null &&
        value >= _limits.minTimeoutSeconds &&
        value <= _limits.maxTimeoutSeconds;
  }

  bool get _dirty {
    final base = _settings;
    if (base == null) return false;
    if (_checks.length != base.checks.length) return true;
    for (var i = 0; i < _checks.length; i++) {
      if (_checks[i] != base.checks[i]) return true;
    }
    final value = _parsedTimeout;
    return value == null || value != base.timeoutSeconds;
  }

  /// Takes [result] as the server's copy without touching the draft.
  void _applyBase(ChecksSettings result) {
    _settings = result;
    _revision = result.revision;
    _limits = result.limits;
  }

  /// Takes [result] as the server's copy and replaces the draft with it.
  void _applyServer(ChecksSettings result) {
    _applyBase(result);
    _checks = [...result.checks];
    final next = '${result.timeoutSeconds}';
    if (_timeout.text != next) _timeout.text = next;
    _loaded = true;
    _timeoutError = null;
  }

  void _onConnectionChanged(
    AppConnectionState? previous,
    AppConnectionState next,
  ) {
    if (next != AppConnectionState.online) return;
    if (_loaded) {
      if (!_dirty &&
          !_saving &&
          !_checking &&
          !_unknown &&
          !_needsRead &&
          !_reading &&
          !_editing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !_dirty &&
              !_saving &&
              !_checking &&
              !_unknown &&
              !_needsRead &&
              !_reading &&
              !_editing &&
              _isOnline) {
            unawaited(_load(silent: true));
          }
        });
      }
    } else if (!_reading && !_permissionDenied) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_loaded &&
            !_reading &&
            !_editing &&
            _isOnline &&
            !_permissionDenied) {
          unawaited(_load());
        }
      });
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!mounted || _reading || _saving || _checking || !_isOnline) return;
    if (silent && _editing) return;
    final api = ref.read(apiProvider);
    final stamp = _stamp(api);
    if (stamp == null) return;
    setState(() {
      _reading = true;
      if (!silent) {
        _loadFailure = null;
        _permissionDenied = false;
      }
    });
    try {
      final result = await RunChecksApi(api!).settings(widget.workspaceId);
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _reading = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        setState(() => _reading = false);
        _scheduleRefreshIfNeeded();
        return;
      }
      if (silent && _editing) {
        setState(() => _reading = false);
        return;
      }
      setState(() {
        _reading = false;
        _applyServer(result);
        _loadFailure = null;
        _permissionDenied = false;
        if (!silent) {
          _notice = null;
          _unknown = false;
          _needsRead = false;
          _writeDenied = false;
          _saved = false;
        }
      });
    } on PircException catch (error) {
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _reading = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        setState(() => _reading = false);
        _scheduleRefreshIfNeeded();
        return;
      }
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) {
        setState(() => _reading = false);
        return;
      }
      if (error is ApiError && (error.status == 403 || error.status == 404)) {
        setState(_denyAndClear);
        return;
      }
      if (silent && _loaded) {
        setState(() => _reading = false);
        return;
      }
      setState(() {
        _reading = false;
        _loadFailure = _LoadFailure.failed;
        _loadRequestId = shownRequestId(error);
      });
    } catch (_) {
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _reading = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        setState(() => _reading = false);
        _scheduleRefreshIfNeeded();
        return;
      }
      if (silent && _loaded) {
        setState(() => _reading = false);
        return;
      }
      setState(() {
        _reading = false;
        _loadFailure = _LoadFailure.failed;
        _loadRequestId = null;
      });
    }
  }

  Future<void> _edit(int? index) async {
    if (!_editable) return;
    final snapshot = List<CheckSpec>.of(_checks);
    final initial = index == null ? null : _checks[index];
    _editing = true;
    ProjectCheckEditResult? result;
    try {
      result = await widget.editCheck(
        context,
        ProjectCheckEditorRequest(
          limits: _limits,
          initial: initial,
          canMoveUp: index != null && index > 0,
          canMoveDown: index != null && index < _checks.length - 1,
        ),
      );
    } finally {
      _editing = false;
    }
    if (!mounted || result == null || !_editable) return;
    // A reconnect or another read may have replaced the list while the modal
    // was open. Index-based actions must only touch the command they opened.
    if (!_sameChecks(_checks, snapshot)) return;
    if (index != null &&
        (index >= _checks.length || _checks[index] != initial)) {
      return;
    }
    final action = result;
    setState(() {
      final next = [..._checks];
      switch (action) {
        case ProjectCheckSave(:final check):
          if (index == null) {
            if (next.length < _limits.maxChecks) next.add(check);
          } else if (index < next.length) {
            next[index] = check;
          }
        case ProjectCheckRemove():
          if (index != null && index < next.length) next.removeAt(index);
        case ProjectCheckMove(:final by):
          if (index != null && index < next.length) {
            final target = index + by;
            if (target >= 0 && target < next.length) {
              final item = next.removeAt(index);
              next.insert(target, item);
            }
          }
      }
      _checks = next;
      _saved = false;
      _timeoutError = null;
    });
  }

  void _clearAll() {
    if (!_editable || _checks.isEmpty) return;
    setState(() {
      _checks = const [];
      _saved = false;
    });
  }

  Future<void> _save() async {
    if (!mounted || !_editable || !_dirty || _saving) return;
    final l10n = AppLocalizations.of(context);
    if (!_validTimeout) {
      setState(() {
        _timeoutError = l10n.projectChecksTimeoutInvalid(
          _limits.minTimeoutSeconds,
          _limits.maxTimeoutSeconds,
        );
      });
      PircHaptics.light(context);
      return;
    }
    final timeout = _parsedTimeout!;
    final revision = _revision;
    final api = ref.read(apiProvider);
    final stamp = _stamp(api);
    if (api == null || stamp == null) return;
    final sentChecks = [..._checks];
    setState(() {
      _saving = true;
      _saved = false;
      _timeoutError = null;
      _notice = null;
    });
    void lockUnknown([Object? error]) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _unknown = true;
        _sentRevision = revision;
        _needsRead = false;
        _writeDenied = false;
        _notice = _Notice(
          l10n.projectChecksSaveUnknown,
          unknown: true,
          action: _NoticeAction.checkStatus,
          requestId: shownRequestId(error),
        );
      });
      if (_isOnline) unawaited(_readAfterUnknown());
    }

    try {
      final result = await RunChecksApi(api).updateSettings(
        widget.workspaceId,
        checks: sentChecks,
        timeoutSeconds: timeout,
        revision: revision,
      );
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _saving = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        // The connection changed while the PUT was in flight. Its answer is
        // stale; keep the unknown lock until an explicit read verifies state.
        lockUnknown();
        return;
      }
      setState(() {
        _saving = false;
        _applyServer(result);
        _saved = true;
        _unknown = false;
        _needsRead = false;
        _writeDenied = false;
        _notice = null;
      });
      PircHaptics.light(context);
      showPircToast(context, l10n.projectChecksSavedToast);
    } on PircException catch (error) {
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _saving = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        lockUnknown();
        return;
      }
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) {
        setState(() => _saving = false);
        return;
      }
      if (error is TransportException) {
        lockUnknown(error);
      } else if (error is ApiError && error.status == 409) {
        setState(() {
          _saving = false;
          _needsRead = true;
          _notice = null;
        });
        unawaited(_resolveConflict());
      } else if (error is ApiError &&
          (error.status == 403 || error.status == 404)) {
        setState(() {
          _saving = false;
          _writeDenied = true;
          _notice = _Notice(l10n.projectChecksSaveNoAccess);
        });
        PircHaptics.light(context);
      } else {
        setState(() {
          _saving = false;
          _notice = _Notice(
            l10n.projectChecksSaveFailed,
            requestId: shownRequestId(error),
          );
        });
        PircHaptics.light(context);
      }
    } catch (_) {
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _saving = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        lockUnknown();
        return;
      }
      setState(() {
        _saving = false;
        _notice = _Notice(l10n.projectChecksSaveFailed);
      });
      PircHaptics.light(context);
    }
  }

  /// After a lost save answer, read the server's copy behind the locked draft,
  /// without clearing the unknown notice and without repeating the write.
  Future<void> _readAfterUnknown() async {
    if (!mounted || !_isOnline) return;
    final api = ref.read(apiProvider);
    final stamp = _stamp(api);
    if (api == null || stamp == null) return;
    try {
      final result = await RunChecksApi(api).settings(widget.workspaceId);
      if (!mounted || !_identityMatches(stamp) || !_stillCurrent(stamp)) {
        return;
      }
      setState(() {
        if (_unknown) _applyBase(result);
      });
    } on PircException catch (error) {
      if (!mounted || !_identityMatches(stamp) || !_stillCurrent(stamp)) return;
      ref.read(connectionProvider.notifier).report(error);
      // Keep the unknown notice read-only until Check status succeeds.
    }
  }

  /// Explicitly checks the current declaration after an unknown save. This is
  /// a read only; it never repeats the save, and a draft the server does not
  /// hold stays on screen.
  Future<void> _checkStatus() async {
    if (!mounted || _checking || _saving || !_isOnline) return;
    final api = ref.read(apiProvider);
    final stamp = _stamp(api);
    if (api == null || stamp == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _checking = true);
    try {
      final result = await RunChecksApi(api).settings(widget.workspaceId);
      if (!mounted) return;
      if (!_identityMatches(stamp)) {
        setState(() => _checking = false);
        return;
      }
      if (!_stillCurrent(stamp)) {
        setState(() => _checking = false);
        return;
      }
      setState(() {
        _checking = false;
        _applyBase(result);
        _unknown = false;
        _needsRead = false;
        _writeDenied = false;
        _notice = null;
        _saved = false;
        if (!_dirty) {
          // The server holds the draft: the save landed.
          _applyServer(result);
        } else if (result.revision != _sentRevision) {
          // Saving the draft would overwrite newer content.
          _notice = _Notice(l10n.projectChecksConflict, info: true);
        }
      });
    } on PircException catch (error) {
      if (!mounted) return;
      if (!_identityMatches(stamp) || !_stillCurrent(stamp)) {
        setState(() => _checking = false);
        return;
      }
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) {
        setState(() => _checking = false);
        return;
      }
      setState(() => _checking = false);
    } catch (_) {
      if (mounted) setState(() => _checking = false);
    }
  }

  /// After a 409, reads the fresh revision and limits while keeping the
  /// user's draft, so saving again applies their edit to the latest copy.
  Future<void> _resolveConflict() async {
    if (!mounted || _reading || _saving || !_isOnline) return;
    final api = ref.read(apiProvider);
    final stamp = _stamp(api);
    if (api == null || stamp == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _reading = true);
    void keepRetryNotice() {
      if (!mounted) return;
      setState(() {
        _reading = false;
        _needsRead = true;
        _notice = _Notice(
          l10n.projectChecksConflictReadFailed,
          action: _NoticeAction.retryRead,
        );
      });
    }

    try {
      final result = await RunChecksApi(api).settings(widget.workspaceId);
      if (!mounted) return;
      if (!_identityMatches(stamp) || !_stillCurrent(stamp)) {
        keepRetryNotice();
        return;
      }
      setState(() {
        _reading = false;
        _needsRead = false;
        _applyBase(result);
        _notice = _Notice(l10n.projectChecksConflict, info: true);
      });
    } on PircException catch (error) {
      if (!mounted) return;
      if (!_identityMatches(stamp) || !_stillCurrent(stamp)) {
        keepRetryNotice();
        return;
      }
      final routed = ref.read(connectionProvider.notifier).report(error);
      if (!mounted) return;
      if (routed) {
        setState(() => _reading = false);
        return;
      }
      keepRetryNotice();
      PircHaptics.light(context);
    } catch (_) {
      if (!mounted) return;
      if (!_identityMatches(stamp) || !_stillCurrent(stamp)) {
        keepRetryNotice();
        return;
      }
      keepRetryNotice();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return LeaveGuard.pane(
      tab: AppTab.work,
      open: projectOpen(widget.workspaceId),
      unsaved: _dirty,
      onSave: () async {
        await _save();
        return mounted && !_dirty;
      },
      onDiscard: () => setState(() {
        _applyServer(_settings!);
        if (!_unknown) _notice = null;
      }),
      child: _page(context),
    );
  }

  Widget _page(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = PircColorTokens.of(context);
    ref.listen<ConnectionStatus>(connectionProvider, (prev, next) {
      if (prev?.phase != next.phase ||
          prev?.connection?.api != next.connection?.api ||
          prev?.connection?.gateway != next.connection?.gateway ||
          prev?.connection?.account != next.connection?.account) {
        _connectionEpoch++;
      }
    });
    ref.listen<AppConnectionState>(appConnectionStateProvider, (prev, next) {
      if (prev != next) _connectionEpoch++;
      _onConnectionChanged(prev, next);
    });
    final online =
        ref.watch(appConnectionStateProvider) == AppConnectionState.online;
    final editable = _editable;

    final Widget body;
    if (!online && !_loaded) {
      body = ListView(
        key: const ValueKey('project-checks-scroll'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          PircInlineNotice(
            key: const ValueKey('project-checks-offline'),
            tone: PircInlineNoticeTone.info,
            text: l10n.projectChecksOffline,
          ),
        ],
      );
    } else if (!_loaded && _loadFailure == _LoadFailure.denied) {
      body = ListView(
        key: const ValueKey('project-checks-scroll'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          PircInlineNotice(
            key: const ValueKey('project-checks-denied'),
            text: l10n.projectChecksNoAccess,
          ),
        ],
      );
    } else if (!_loaded && _loadFailure == _LoadFailure.failed) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            Text(l10n.projectChecksLoadFailed),
            ...requestIdLines(_loadRequestId),
            OutlinedButton(
              key: const ValueKey('project-checks-retry-load'),
              style: ghostButtonStyle(context),
              onPressed: online && !_reading ? () => _load() : null,
              child: Text(l10n.retry),
            ),
          ],
        ),
      );
    } else if (!_loaded) {
      body = const Center(child: PircProgress(size: PircProgressSize.block));
    } else {
      final notice = _notice;
      body = LayoutBuilder(
        builder: (context, constraints) {
          final horizontal = constraints.maxWidth > 720
              ? (constraints.maxWidth - 720) / 2
              : 0.0;
          return ListView(
            key: const ValueKey('project-checks-scroll'),
            padding: EdgeInsets.fromLTRB(horizontal, 0, horizontal, 24),
            children: [
              if (!online)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: PircInlineNotice(
                    key: const ValueKey('project-checks-offline'),
                    tone: PircInlineNoticeTone.info,
                    text: l10n.projectChecksOffline,
                  ),
                ),
              if (notice != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: PircInlineNotice(
                    key: const ValueKey('project-checks-notice'),
                    tone: notice.unknown
                        ? PircInlineNoticeTone.warning
                        : notice.info
                        ? PircInlineNoticeTone.info
                        : PircInlineNoticeTone.danger,
                    text: notice.text,
                    reference: requestReference(context, notice.requestId),
                    actionLabel: switch (notice.action) {
                      _NoticeAction.checkStatus => l10n.checkStatus,
                      _NoticeAction.retryRead => l10n.retry,
                      _NoticeAction.none => null,
                    },
                    actionKey: switch (notice.action) {
                      _NoticeAction.checkStatus => const ValueKey(
                        'project-checks-check-status',
                      ),
                      _NoticeAction.retryRead => const ValueKey(
                        'project-checks-retry-read',
                      ),
                      _NoticeAction.none => null,
                    },
                    onAction: switch (notice.action) {
                      _NoticeAction.checkStatus =>
                        !_checking && !_saving ? _checkStatus : null,
                      _NoticeAction.retryRead =>
                        !_reading && !_saving ? _resolveConflict : null,
                      _NoticeAction.none => null,
                    },
                  ),
                ),
              GroupLabel(l10n.projectChecksListGroup),
              GroupedList(
                children: [
                  if (_checks.isEmpty)
                    GroupedRow(
                      key: const ValueKey('project-checks-empty'),
                      title: l10n.projectChecksEmpty,
                      wrapTitle: true,
                    )
                  else
                    for (final (i, check) in _checks.indexed)
                      GroupedRow(
                        key: ValueKey('project-check-$i'),
                        title: check.name,
                        subtitle: check.command,
                        wrapSubtitle: true,
                        trailing: const SettingsChevron(),
                        enabled: editable,
                        semanticHint: l10n.projectChecksEditTitle,
                        onTap: editable ? () => _edit(i) : null,
                      ),
                  GroupedRow(
                    key: const ValueKey('project-checks-add'),
                    leading: SettingsLeadingIcon(
                      LucideIcons.plus,
                      color: editable && _checks.length < _limits.maxChecks
                          ? colors['accent.pressed']
                          : colors['text.muted'],
                    ),
                    title: l10n.projectChecksAdd,
                    titleColor: colors['accent.pressed'],
                    enabled: editable && _checks.length < _limits.maxChecks,
                    onTap: editable && _checks.length < _limits.maxChecks
                        ? () => _edit(null)
                        : null,
                  ),
                  if (_checks.isNotEmpty)
                    GroupedRow(
                      key: const ValueKey('project-checks-clear'),
                      leading: SettingsLeadingIcon(
                        LucideIcons.trash2,
                        color: colors['status.danger'],
                      ),
                      title: l10n.projectChecksClear,
                      titleColor: colors['status.danger'],
                      enabled: editable,
                      onTap: editable ? _clearAll : null,
                    ),
                ],
              ),
              GroupNote(l10n.projectChecksListNote),
              GroupNote(l10n.projectChecksMaxNote(_limits.maxChecks)),
              GroupLabel(l10n.projectChecksTimeoutGroup),
              GroupedList(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: PircSpacing.gutterPhone,
                      vertical: PircSpacing.stackSm,
                    ),
                    child: TextField(
                      contextMenuBuilder: pircTextMenu,
                      key: const ValueKey('project-checks-timeout'),
                      controller: _timeout,
                      enabled: editable,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      maxLength: _limits.maxTimeoutSeconds.toString().length < 4
                          ? 4
                          : _limits.maxTimeoutSeconds.toString().length,
                      onChanged: (_) {
                        setState(() {
                          _timeoutError = null;
                          _saved = false;
                        });
                      },
                      decoration: InputDecoration(
                        labelText: l10n.projectChecksTimeoutLabel,
                        suffixText: l10n.projectChecksSeconds,
                        counterText: '',
                        helperText: l10n.projectChecksTimeoutHint(
                          _limits.minTimeoutSeconds,
                          _limits.maxTimeoutSeconds,
                          _limits.defaultTimeoutSeconds,
                        ),
                        errorText: _timeoutError,
                      ),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: PircSpacing.stackMd,
                  runSpacing: PircSpacing.stackSm,
                  children: [
                    if (_saved && !_dirty)
                      Text(
                        l10n.projectChecksSaved,
                        key: const ValueKey('project-checks-saved'),
                        style: TextStyle(
                          fontSize: PircType.meta.size,
                          height: 20 / PircType.meta.size,
                          color: colors['text.muted'],
                        ),
                      ),
                    FilledButton(
                      key: const ValueKey('project-checks-save'),
                      style: inkButtonStyle(context),
                      onPressed: editable && _dirty && !_saving ? _save : null,
                      child: _saving
                          ? PircProgress(
                              size: PircProgressSize.inline,
                              color: colors['action.onPrimary'],
                              semanticLabel: l10n.projectChecksSave,
                            )
                          : Text(l10n.projectChecksSave),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      );
    }
    return body;
  }
}

/// The add/edit dialog for one check: name and command with the Gateway's
/// limits, the test-count note, and Move up / Move down / Remove while
/// editing.
class ProjectCheckEditorDialog extends StatefulWidget {
  const ProjectCheckEditorDialog({super.key, required this.request});

  final ProjectCheckEditorRequest request;

  @override
  State<ProjectCheckEditorDialog> createState() =>
      _ProjectCheckEditorDialogState();
}

class _ProjectCheckEditorDialogState extends State<ProjectCheckEditorDialog> {
  late final TextEditingController _name;
  late final TextEditingController _command;
  bool _nameTouched = false;
  bool _commandTouched = false;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.request.initial?.name ?? '');
    _command = TextEditingController(
      text: widget.request.initial?.command ?? '',
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    super.dispose();
  }

  bool _validName(CheckLimits limits) {
    final value = _name.text.trim();
    final count = value.runes.length;
    return count >= 1 &&
        count <= limits.nameMaxChars &&
        !RegExp(r'[\x00-\x1F\x7F-\x9F]').hasMatch(value);
  }

  bool _validCommand(CheckLimits limits) {
    final value = _command.text.trim();
    final count = value.runes.length;
    return count >= 1 &&
        count <= limits.commandMaxChars &&
        !value.contains('\x00');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final request = widget.request;
    final limits = request.limits;
    final editing = request.initial != null;
    final nameValid = _validName(limits);
    final commandValid = _validCommand(limits);
    final valid = nameValid && commandValid;
    return PircFormDialog(
      key: const ValueKey('project-check-form'),
      title: editing ? l10n.projectChecksEditTitle : l10n.projectChecksAddTitle,
      cancelLabel: l10n.cancel,
      saveLabel: l10n.save,
      cancelKey: const ValueKey('project-check-cancel'),
      saveKey: const ValueKey('project-check-save'),
      onCancel: () => Navigator.pop(context),
      onSave: valid
          ? () => Navigator.pop(
              context,
              ProjectCheckSave(
                CheckSpec(
                  name: _name.text.trim(),
                  command: _command.text.trim(),
                ),
              ),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PircSpacing.stackMd,
        children: [
          TextField(
            contextMenuBuilder: pircTextMenu,
            key: const ValueKey('project-check-name'),
            controller: _name,
            autofocus: !editing,
            maxLines: 1,
            maxLength: limits.nameMaxChars,
            maxLengthEnforcement: MaxLengthEnforcement.none,
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() => _nameTouched = true),
            decoration: InputDecoration(
              labelText: l10n.projectChecksName,
              errorText: _nameTouched && !nameValid
                  ? l10n.projectChecksNameInvalid(limits.nameMaxChars)
                  : null,
            ),
          ),
          TextField(
            contextMenuBuilder: pircTextMenu,
            key: const ValueKey('project-check-command'),
            controller: _command,
            minLines: 2,
            maxLines: 5,
            maxLength: limits.commandMaxChars,
            maxLengthEnforcement: MaxLengthEnforcement.none,
            onChanged: (_) => setState(() => _commandTouched = true),
            decoration: InputDecoration(
              labelText: l10n.projectChecksCommand,
              helperText: l10n.projectChecksCommandHint,
              errorText: _commandTouched && !commandValid
                  ? l10n.projectChecksCommandInvalid(limits.commandMaxChars)
                  : null,
            ),
          ),
          GroupNote(
            l10n.projectChecksTestNote,
            padding: const EdgeInsets.only(top: 4),
          ),
          if (editing)
            Wrap(
              spacing: PircSpacing.stackSm,
              runSpacing: PircSpacing.stackSm,
              children: [
                OutlinedButton(
                  key: const ValueKey('project-check-move-up'),
                  style: ghostButtonStyle(context),
                  onPressed: request.canMoveUp
                      ? () => Navigator.pop(context, const ProjectCheckMove(-1))
                      : null,
                  child: Text(l10n.projectChecksMoveUp),
                ),
                OutlinedButton(
                  key: const ValueKey('project-check-move-down'),
                  style: ghostButtonStyle(context),
                  onPressed: request.canMoveDown
                      ? () => Navigator.pop(context, const ProjectCheckMove(1))
                      : null,
                  child: Text(l10n.projectChecksMoveDown),
                ),
                OutlinedButton(
                  key: const ValueKey('project-check-remove'),
                  style: ghostButtonStyle(context),
                  onPressed: () =>
                      Navigator.pop(context, const ProjectCheckRemove()),
                  child: Text(l10n.projectChecksRemove),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

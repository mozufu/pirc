import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../../l10n/app_localizations.dart';
import '../connection/connection.dart';
import '../connection/data.dart';
import '../diagnostics/shown_error.dart';
import 'calendar_edit.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String dateText(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
String timeText(DateTime d) => '${_two(d.hour)}:${_two(d.minute)}';

/// The repeat scope of an edit or delete of a repeating event: this one,
/// this and later, or the whole series.
Future<String?> askRepeatScope(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showPircSheet<String>(
    context,
    showCloseButton: false,
    contentPadding: const EdgeInsets.all(PircSpacing.stackSm),
    builder: (sheet) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (scope, label) in [
          ('occurrence', l10n.scopeOccurrence),
          ('following', l10n.scopeFollowing),
          ('series', l10n.scopeSeries),
        ])
          PircOptionRow(
            label: label,
            selectionGroup: true,
            onTap: () => Navigator.pop(sheet, scope),
          ),
      ],
    ),
  );
}

/// What the event form held when it opened and when Save was pressed.
typedef EventChange = ({
  Map<String, Object?> before,
  Map<String, Object?> after,
});

/// How a form's Save ended: written, left as it was (no scope chosen) when
/// both are absent, or failed.
typedef FormResult = ({bool saved, CalendarActionFailure? failure});

/// Writes what the event form holds. [form] is where to ask further questions.
typedef EventSubmit =
    Future<FormResult> Function(BuildContext form, EventChange change);

/// A personal event form (D25). Only Save changes the event; [initial] is
/// the event (edit) or a draft from a long press (new). The form closes once
/// the write is confirmed and stays with its content otherwise.
class EventForm extends StatefulWidget {
  const EventForm({
    super.key,
    required this.initial,
    required this.timezone,
    required this.onSubmit,
    this.zoneNote,
    this.zoneOffer,
  });

  /// The IANA zone offered for an event saved with a fixed offset.
  final String? zoneOffer;

  /// Which time zone the fields are in, where it is not the calendar's.
  final String? zoneNote;

  /// A spec as the Gateway takes it; an all-day `end` is exclusive.
  final Map<String, Object?> initial;
  final EventSubmit onSubmit;
  final String timezone;

  @override
  State<EventForm> createState() => _EventFormState();
}

class _EventFormState extends State<EventForm> with _SubmitsForm {
  late final _title = TextEditingController(
    text: '${widget.initial['title'] ?? ''}',
  );
  late final _location = TextEditingController(
    text: '${widget.initial['location'] ?? ''}',
  );
  late final _description = TextEditingController(
    text: '${widget.initial['description'] ?? ''}',
  );
  late bool _allDay = widget.initial['allDay'] == true;
  var _useOffer = false;
  late final _startDate = TextEditingController(
    text: _part(widget.initial['start'], 0),
  );
  late final _startTime = TextEditingController(
    text: _allDay ? '09:00' : _part(widget.initial['start'], 1),
  );
  // The form shows the last day of an all-day event, the Gateway keeps the
  // day after it.
  late final _endDate = TextEditingController(
    text: _allDay
        ? shiftDays(_part(widget.initial['end'], 0), -1)
        : _part(widget.initial['end'], 0),
  );
  late final _endTime = TextEditingController(
    text: _allDay ? '10:00' : _part(widget.initial['end'], 1),
  );
  late String _repeat =
      ((widget.initial['recurrence'] as Map?)?['frequency'] as String?) ??
      'none';

  /// The form as it opened, to tell what the user changed.
  late final Map<String, Object?> _before;

  @override
  void initState() {
    super.initState();
    if (_reminders.isEmpty) _reminders.add(_Reminder(_Reminder.none));
    _before = _spec;
  }

  late final List<_Reminder> _reminders = [
    for (final minutes in (widget.initial['reminderMinutes'] as List?) ?? [])
      _Reminder.of((minutes as num).toInt()),
  ];
  var _reminderInvalid = false;

  static String _part(Object? value, int index) {
    final parts = '${value ?? ''}'.split('T');
    return index < parts.length ? parts[index] : '';
  }

  @override
  void dispose() {
    for (final c in [
      _title,
      _location,
      _description,
      _startDate,
      _startTime,
      _endDate,
      _endTime,
      for (final reminder in _reminders) reminder.custom,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, Object?> get _spec => {
    'title': _title.text.trim(),
    'start': _allDay
        ? _startDate.text
        : '${_startDate.text}T${_startTime.text}',
    'end': _allDay
        ? shiftDays(_endDate.text, 1)
        : '${_endDate.text}T${_endTime.text}',
    'timezone': _useOffer ? widget.zoneOffer! : widget.timezone,
    'allDay': _allDay,
    'recurrence': _repeat == 'none'
        ? null
        : {
            'frequency': _repeat,
            ...?((widget.initial['recurrence'] as Map?)?['frequency'] == _repeat
                ? (widget.initial['recurrence'] as Map).cast<String, Object?>()
                : null),
          },
    'location': _location.text,
    'description': _description.text,
    'reminderMinutes': [for (final reminder in _reminders) ?reminder.minutes],
  };

  List<Widget> _reminderRows(AppLocalizations l10n) => [
    for (final (index, reminder) in _reminders.indexed) ...[
      PircSelectFormField<int>(
        key: ObjectKey(reminder),
        initialValue: reminder.choice,
        label: l10n.eventReminder,
        options: [
          for (final (value, label) in [
            (_Reminder.none, l10n.reminderNone),
            (0, l10n.reminderAtStart),
            (10, l10n.reminder10Minutes),
            (60, l10n.reminder1Hour),
            (1440, l10n.reminder1Day),
            (_Reminder.other, l10n.reminderCustom),
          ])
            PircSelectOption(value: value, label: label),
        ],
        onChanged: (value) => setState(() {
          reminder.choice = value;
          // "None" takes a further reminder away again.
          if (value == _Reminder.none && _reminders.length > 1) {
            _reminders.remove(reminder);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => reminder.custom.dispose(),
            );
          }
        }),
      ),
      if (reminder.choice == _Reminder.other)
        TextField(
          contextMenuBuilder: pircTextMenu,
          key: Key('event-reminder-minutes-$index'),
          controller: reminder.custom,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: l10n.reminderMinutesLabel,
            errorText: _reminderInvalid && !reminder.valid
                ? l10n.reminderInvalid
                : null,
            errorMaxLines: 3,
          ),
        ),
    ],
    // The Gateway takes five reminders.
    if (_reminders.length < 5 && _reminders.last.choice != _Reminder.none)
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const ValueKey('event-reminder-add'),
          onPressed: () =>
              setState(() => _reminders.add(_Reminder(_Reminder.none))),
          icon: const Icon(LucideIcons.plus),
          label: Text(l10n.reminderAdd),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    Widget whenRow({
      required String dateKey,
      required TextEditingController dateController,
      required String dateLabel,
      required String timeKey,
      required TextEditingController timeController,
    }) => _EventWhenRow(
      dateKey: Key(dateKey),
      dateController: dateController,
      dateLabel: dateLabel,
      timeKey: Key(timeKey),
      timeController: timeController,
      timeLabel: l10n.eventTime,
      allDay: _allDay,
    );
    return PopScope(
      canPop: !_saving,
      child: PircFormDialog(
        key: const ValueKey('event-form'),
        title: widget.initial['title'] == null ? l10n.eventNew : l10n.eventEdit,
        cancelLabel: l10n.cancel,
        saveLabel: l10n.save,
        cancelKey: const ValueKey('event-cancel'),
        saveKey: const ValueKey('event-save'),
        onCancel: _saving ? null : () => Navigator.pop(context, false),
        onSave: _saving
            ? null
            : () {
                if (_title.text.trim().isEmpty) return;
                final invalid = _reminders.any((r) => !r.valid);
                setState(() => _reminderInvalid = invalid);
                if (invalid) return;
                _submit(
                  () =>
                      widget.onSubmit(context, (before: _before, after: _spec)),
                );
              },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: PircSpacing.stackMd,
          children: [
            ...failureNotice(context),
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const Key('event-title'),
              controller: _title,
              decoration: InputDecoration(labelText: l10n.eventTitle),
            ),
            if (widget.zoneNote case final note? when !_allDay)
              Text(
                note,
                key: const ValueKey('event-zone'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (widget.zoneOffer case final offer? when !_allDay)
              _ZoneOfferRow(
                offset: widget.timezone,
                zone: offer,
                value: _useOffer,
                onChanged: (v) => setState(() => _useOffer = v),
              ),
            GroupedSwitchRow(
              key: const ValueKey('event-all-day'),
              title: l10n.eventAllDay,
              value: _allDay,
              onChanged: (v) => setState(() => _allDay = v),
            ),
            whenRow(
              dateKey: 'event-start-date',
              dateController: _startDate,
              dateLabel: l10n.eventStart,
              timeKey: 'event-start-time',
              timeController: _startTime,
            ),
            whenRow(
              dateKey: 'event-end-date',
              dateController: _endDate,
              dateLabel: l10n.eventEnd,
              timeKey: 'event-end-time',
              timeController: _endTime,
            ),
            PircSelectFormField<String>(
              key: const Key('event-repeat'),
              initialValue: _repeat,
              label: l10n.eventRepeat,
              options: [
                for (final (value, label) in [
                  ('none', l10n.repeatNone),
                  ('daily', l10n.repeatDaily),
                  ('weekly', l10n.repeatWeekly),
                  ('monthly', l10n.repeatMonthly),
                  ('yearly', l10n.repeatYearly),
                ])
                  PircSelectOption(value: value, label: label),
              ],
              onChanged: (v) => setState(() => _repeat = v),
            ),
            ..._reminderRows(l10n),
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const ValueKey('event-location'),
              controller: _location,
              decoration: InputDecoration(labelText: l10n.eventLocation),
            ),
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const ValueKey('event-notes'),
              controller: _description,
              maxLines: 3,
              decoration: InputDecoration(labelText: l10n.eventNotes),
            ),
          ],
        ),
      ),
    );
  }
}

/// A form that writes while it stays open, and closes once that is confirmed.
mixin _SubmitsForm<T extends StatefulWidget> on State<T> {
  final _noticeKey = GlobalKey();
  CalendarActionFailure? _failure;
  var _saving = false;

  Future<void> _submit(Future<FormResult> Function() write) async {
    setState(() {
      _saving = true;
      _failure = null;
    });
    final result = await write();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failure = result.failure;
    });
    if (result.saved) {
      // The route refuses to pop while it saves; let it rebuild first.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, true);
      });
    } else if (result.failure != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final notice = _noticeKey.currentContext;
        if (notice != null) Scrollable.ensureVisible(notice);
      });
    }
  }

  List<Widget> failureNotice(BuildContext context) => [
    if (_failure case final failure?)
      PircInlineNotice(
        key: _noticeKey,
        tone: failure.unknown
            ? PircInlineNoticeTone.warning
            : PircInlineNoticeTone.danger,
        text: failure.message,
        reference: requestReference(context, failure.requestId),
      ),
  ];
}

/// One reminder row: a choice, and the minutes of an own value.
class _Reminder {
  _Reminder(this.choice, [String minutes = ''])
    : custom = TextEditingController(text: minutes);

  factory _Reminder.of(int minutes) => const [0, 10, 60, 1440].contains(minutes)
      ? _Reminder(minutes)
      : _Reminder(other, '$minutes');

  static const none = -1;
  static const other = -2;

  /// A number of minutes before the start, [none] or [other].
  int choice;
  final TextEditingController custom;

  int? get minutes => switch (choice) {
    none => null,
    other => int.tryParse(custom.text.trim()),
    _ => choice,
  };

  bool get valid =>
      choice == none || (minutes != null && minutes! >= 0 && minutes! <= 43200);
}

/// Offers the device's named zone instead of a saved fixed offset.
class _ZoneOfferRow extends StatelessWidget {
  const _ZoneOfferRow({
    required this.offset,
    required this.zone,
    required this.value,
    required this.onChanged,
  });

  final String offset;
  final String zone;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return GroupedSwitchRow(
      key: const ValueKey('zone-offer'),
      title: l10n.timeZoneUse(zone),
      subtitle: l10n.timeZoneUseNote('UTC$offset'),
      wrapSubtitle: true,
      value: value,
      onChanged: onChanged,
    );
  }
}

/// A date (and optional time) row. Stacks under large text or a narrow
/// width so labels and fields never collide.
class _EventWhenRow extends StatelessWidget {
  const _EventWhenRow({
    required this.dateKey,
    required this.dateController,
    required this.dateLabel,
    required this.timeKey,
    required this.timeController,
    required this.timeLabel,
    required this.allDay,
  });

  final Key dateKey;
  final TextEditingController dateController;
  final String dateLabel;
  final Key timeKey;
  final TextEditingController timeController;
  final String timeLabel;
  final bool allDay;

  @override
  Widget build(BuildContext context) {
    final date = TextField(
      contextMenuBuilder: pircTextMenu,
      key: dateKey,
      controller: dateController,
      decoration: InputDecoration(labelText: dateLabel),
    );
    if (allDay) return date;
    final time = TextField(
      contextMenuBuilder: pircTextMenu,
      key: timeKey,
      controller: timeController,
      decoration: InputDecoration(labelText: timeLabel),
    );
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (largeText || constraints.maxWidth < 340) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PircSpacing.stackMd,
            children: [date, time],
          );
        }
        return Row(
          children: [
            Expanded(child: date),
            const SizedBox(width: PircSpacing.stackSm),
            Expanded(child: time),
          ],
        );
      },
    );
  }
}

/// An agent task form (D27): what to do, where, and when. A task whose
/// target is gone keeps Save disabled until a new target is picked.
class TaskForm extends ConsumerStatefulWidget {
  const TaskForm({
    super.key,
    this.schedule,
    required this.timezone,
    required this.onSubmit,
    this.zoneOffer,
  });

  /// The IANA zone offered for a task saved with a fixed offset.
  final String? zoneOffer;

  /// The task to edit (a `/api/schedules` view), or null for a new one.
  final Map<String, Object?>? schedule;
  final String timezone;

  /// Writes the body of a new task or of an edit.
  final Future<FormResult> Function(Map<String, Object?> body) onSubmit;

  @override
  ConsumerState<TaskForm> createState() => _TaskFormState();
}

class _TaskFormState extends ConsumerState<TaskForm> with _SubmitsForm {
  late final _title = TextEditingController(
    text: '${widget.schedule?['title'] ?? ''}',
  );
  late final _prompt = TextEditingController(
    text: '${widget.schedule?['prompt'] ?? ''}',
  );
  late final _cron = TextEditingController(
    text: '${widget.schedule?['cron'] ?? '0 9 * * *'}',
  );
  late final _at = TextEditingController();
  late bool _repeat =
      widget.schedule == null || widget.schedule?['cron'] != null;
  late String? _workspace = _initialWorkspace();
  var _useOffer = false;

  String? _initialWorkspace() {
    final workspace = widget.schedule?['workspace'];
    // A gone target is not offered: the user must pick a new one.
    if (workspace is Map && workspace['available'] == true) {
      return '${workspace['id']}';
    }
    return null;
  }

  @override
  void dispose() {
    _title.dispose();
    _prompt.dispose();
    _cron.dispose();
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final workspaces =
        ref.watch(workspacesProvider).value ?? const <WorkspaceInfo>[];
    // A new task whose answer was lost may exist: sending it again could make
    // a second one.
    final sent = widget.schedule == null && (_failure?.unknown ?? false);
    final canSave =
        !_saving &&
        !sent &&
        _workspace != null &&
        _prompt.text.trim().isNotEmpty &&
        (_repeat ? _cron.text.trim().isNotEmpty : _at.text.trim().isNotEmpty);
    return PopScope(
      canPop: !_saving,
      child: PircFormDialog(
        key: const ValueKey('task-form'),
        title: widget.schedule == null ? l10n.taskNew : l10n.taskEdit,
        cancelLabel: l10n.cancel,
        saveLabel: l10n.save,
        cancelKey: const ValueKey('task-cancel'),
        saveKey: const Key('task-save'),
        onCancel: _saving ? null : () => Navigator.pop(context, false),
        onSave: canSave
            ? () => _submit(
                () => widget.onSubmit({
                  'workspaceId': _workspace,
                  'prompt': _prompt.text.trim(),
                  if (_title.text.trim().isNotEmpty)
                    'title': _title.text.trim(),
                  // An edit keeps the task's own zone.
                  'timezone': _useOffer
                      ? widget.zoneOffer
                      : widget.schedule?['timezone'] ?? widget.timezone,
                  if (_repeat)
                    'cron': _cron.text.trim()
                  else
                    'at': _at.text.trim(),
                }),
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: PircSpacing.stackMd,
          children: [
            ...failureNotice(context),
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const Key('task-title'),
              controller: _title,
              decoration: InputDecoration(labelText: l10n.eventTitle),
            ),
            TextField(
              contextMenuBuilder: pircTextMenu,
              key: const Key('task-prompt'),
              controller: _prompt,
              maxLines: 4,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: l10n.taskPrompt),
            ),
            PircSelectFormField<String>(
              key: const Key('task-target'),
              initialValue: _workspace,
              hint: l10n.taskPickTarget,
              semanticLabel: l10n.taskPickTarget,
              options: [
                for (final w in workspaces)
                  if (!w.standalone || w.id == _workspace)
                    PircSelectOption(
                      value: w.id,
                      label: '${w.displayName} · ${w.nodeId}',
                    ),
              ],
              onChanged: (v) => setState(() => _workspace = v),
            ),
            if (widget.zoneOffer case final offer?)
              _ZoneOfferRow(
                offset: '${widget.schedule?['timezone']}',
                zone: offer,
                value: _useOffer,
                onChanged: (v) => setState(() => _useOffer = v),
              ),
            GroupedSwitchRow(
              key: const ValueKey('task-repeats'),
              title: l10n.taskRepeats,
              value: _repeat,
              onChanged: (v) => setState(() => _repeat = v),
            ),
            if (_repeat)
              TextField(
                contextMenuBuilder: pircTextMenu,
                key: const Key('task-cron'),
                controller: _cron,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.taskCron,
                  helperText: l10n.taskCronHelp,
                ),
              )
            else
              TextField(
                contextMenuBuilder: pircTextMenu,
                key: const Key('task-at'),
                controller: _at,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.taskAt,
                  hintText: 'YYYY-MM-DDTHH:mm',
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A calendar write that did not finish, with its localized explanation.
/// [unknown] is a sent write whose result is not known yet; [conflict] is a
/// known revision conflict that the caller's reread shows.
@immutable
class CalendarActionFailure {
  const CalendarActionFailure({
    required this.message,
    required this.unknown,
    this.conflict = false,
    this.code,
    this.requestId,
  });

  final String message;
  final String? code;
  final String? requestId;
  final bool unknown;
  final bool conflict;
}

/// Reports a calendar action's failure to the still-mounted page. Null when
/// the action succeeded or fatal routing took over.
typedef CalendarFailureCallback = void Function(CalendarActionFailure? failure);

/// Creates or edits through [run]. Returns the failure for the caller to
/// show in place; the caller reads the calendar again afterwards.
Future<CalendarActionFailure?> calendarAction(
  BuildContext context,
  Future<Object?> Function(CalendarApi api) run,
  WidgetRef ref,
) async {
  final l10n = AppLocalizations.of(context);
  try {
    await run(CalendarApi(ref.read(apiProvider)!));
    if (context.mounted) PircHaptics.light(context);
    return null;
  } on PircException catch (error) {
    if (!context.mounted) return null;
    final unknown = error is TransportException;
    if (ref.read(connectionProvider.notifier).report(error)) return null;
    if (!unknown && context.mounted) PircHaptics.light(context);
    final conflict = error is ApiError && error.status == 409;
    return CalendarActionFailure(
      message: unknown
          ? l10n.calendarActionUnknown
          : conflict
          ? l10n.calendarChanged
          : l10n.actionFailed(error.message),
      unknown: unknown,
      conflict: conflict,
      code: error is ApiError ? error.code : null,
      requestId: shownRequestId(error),
    );
  }
}

/// [calendarAction] for a form, which keeps its content and says why when
/// there is no Gateway to send it to.
Future<CalendarActionFailure?> formAction(
  BuildContext context,
  Future<Object?> Function(CalendarApi api) run,
  WidgetRef ref,
) async {
  if (ref.read(connectionProvider).phase != ConnectionPhase.online) {
    return CalendarActionFailure(
      message: AppLocalizations.of(context).needsGateway,
      unknown: false,
    );
  }
  return calendarAction(context, run, ref);
}

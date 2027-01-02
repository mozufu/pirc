import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../format.dart';

/// Something a reply tells the user that its pot shows for a moment: a
/// question that waits, or a failure.
typedef PotSign = ({
  String threadId,
  String potId,
  String replyId,
  PotExpressionTrigger trigger,
});

/// Plays [sign] once on the pot that [builder] draws. A question plays when
/// the page opens as well, since it still waits; a failure only where the
/// reply ([open]) was seen going on.
class PotSigns extends ConsumerStatefulWidget {
  const PotSigns({
    super.key,
    required this.sign,
    required this.open,
    required this.builder,
  });

  final PotSign? sign;

  /// The reply that goes on now.
  final String? open;
  final Widget Function(BuildContext context, PotExpressionEvent? event)
  builder;

  @override
  ConsumerState<PotSigns> createState() => _PotSignsState();
}

class _PotSignsState extends ConsumerState<PotSigns> {
  static const _length = Duration(milliseconds: 1600);

  final _seenOpen = <String>{};
  PotExpressionEvent? _event;
  Timer? _end;

  @override
  void initState() {
    super.initState();
    _look(null);
  }

  @override
  void didUpdateWidget(PotSigns oldWidget) {
    super.didUpdateWidget(oldWidget);
    _look(oldWidget.sign);
  }

  void _look(PotSign? before) {
    final sign = widget.sign;
    if (sign != before) {
      _end?.cancel();
      _event = null;
      if (sign != null &&
          (sign.trigger == PotExpressionTrigger.asksYou ||
              _seenOpen.contains(sign.replyId))) {
        _play(sign);
      }
    }
    if (widget.open case final open?) _seenOpen.add(open);
  }

  void _play(PotSign sign) {
    _event = PotExpressionEvent(
      eventId: '${sign.replyId}:${sign.trigger.wireId}',
      at: ref.read(clockProvider)(),
      potId: sign.potId,
      threadId: sign.threadId,
      replyId: sign.replyId,
      expression: potExpressionFor(sign.trigger)!,
      trigger: sign.trigger,
    );
    _end = Timer(_length, () {
      if (mounted) setState(() => _event = null);
    });
  }

  @override
  void dispose() {
    _end?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _event);
}

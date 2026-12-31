import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Shows a message that has already arrived a few characters at a time, in
/// about thirty steps however long it is. A text is played once; what is
/// added to it later, or takes its place, shows at once.
class MessageReveal {
  MessageReveal(this._onChanged);

  final VoidCallback _onChanged;

  static final _tick = Duration(
    milliseconds: PircMotion.streamTail.inMilliseconds ~/ 3,
  );

  Timer? _timer;
  String? _source;
  List<int> _cuts = const [];
  int _step = 0;

  /// While the reader has the menu open.
  bool paused = false;

  bool get active => _timer != null;

  /// The part of the text to draw now.
  String get visible => _source!.substring(0, _cuts[_step]);

  /// Called while building: starts for the first text when [allowed].
  void sync(String source, {required bool allowed}) {
    final first = _source == null;
    final changed = _source != source;
    _source = source;
    if (!allowed || (changed && !first)) return _stop();
    if (!first || source.isEmpty) return;
    _cuts = _cutsOf(source);
    if (_cuts.length < 2) return;
    _timer = Timer.periodic(_tick, (_) {
      if (paused) return;
      _step++;
      if (_step >= _cuts.length - 1) _stop();
      _onChanged();
    });
  }

  /// Shows the whole text now.
  void finish() {
    if (!active) return;
    _stop();
    _onChanged();
  }

  void dispose() => _stop();

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  static List<int> _cutsOf(String source) {
    final ends = <int>[];
    var end = 0;
    for (final cluster in source.characters) {
      ends.add(end += cluster.length);
    }
    final batch = math.max(2, (ends.length / 30).ceil());
    return [
      for (var i = batch - 1; i < ends.length - 1; i += batch) ends[i],
      source.length,
    ];
  }
}

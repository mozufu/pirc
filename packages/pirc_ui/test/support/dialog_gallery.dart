import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The content of [showDialogSample], whose place and size tests measure.
const dialogSample = SizedBox(key: Key('it'), width: 200, height: 100);

/// Gallery fixture for the shared [showPircDialog] wrapper.
Future<void> showDialogSample(BuildContext context) => showPircDialog<void>(
  context: context,
  builder: (_) => const Dialog(child: dialogSample),
);

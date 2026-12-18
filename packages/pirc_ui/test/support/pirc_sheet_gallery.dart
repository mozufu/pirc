import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Gallery fixture for the shared [PircSheet] / `showPircSheet` wrapper.
///
/// It is intentionally a standalone fixture instead of a `Samples.sections`
/// entry so the existing component golden baseline is unchanged in the
/// no-golden first-run batch.
Widget pircSheetGallerySample() => PircSheet(
  title: 'Sheet title',
  onClose: () {},
  grouped: true,
  child: Padding(
    padding: const EdgeInsets.all(PircSpacing.stackLg),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Grouped content', style: const TextStyle(fontSize: 15)),
        const SizedBox(height: PircSpacing.stackMd),
        const PircOptionRow(label: 'Option', selected: true),
      ],
    ),
  ),
);

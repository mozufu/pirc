import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Gallery examples for the shared time picker. The core gallery merges this
/// under the section name `PircTimePicker`.
List<(String, Widget)> timePickerGallerySections(BuildContext context) => [
  (
    'PircTimePicker',
    Padding(
      padding: const EdgeInsets.all(PircSpacing.stackLg),
      child: SizedBox(
        width: 343,
        child: PircTimePickerDialog(
          initialTime: const TimeOfDay(hour: 18, minute: 30),
          alwaysUse24HourFormat: true,
        ),
      ),
    ),
  ),
];

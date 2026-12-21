import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// The app version; `test/version_test.dart` keeps it equal to pubspec.yaml.
const appVersion = '0.11.0-dev.2';

/// A settings page: at most 720 wide, grouped rows on `surface.grouped`.
class SettingsPage extends StatelessWidget {
  const SettingsPage({
    super.key,
    required this.title,
    required this.children,
    this.actions,
  });

  final String title;
  final List<Widget> children;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final colors = PircColorTokens.of(context);
    final grouped = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      if (child is GroupLabel &&
          i + 1 < children.length &&
          children[i + 1] is GroupedList) {
        grouped.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [child, children[i + 1]],
          ),
        );
        i++;
      } else {
        grouped.add(child);
      }
    }
    return Scaffold(
      backgroundColor: colors['surface.grouped'],
      appBar: PircTopBar.appBar(
        title: title,
        backgroundColor: colors['surface.grouped'],
        actions: actions ?? const [],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.only(bottom: PircSpacing.stackXl),
            children: grouped,
          ),
        ),
      ),
    );
  }
}

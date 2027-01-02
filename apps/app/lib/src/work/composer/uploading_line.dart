import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';

/// How far the file of a message is, with Cancel.
class UploadingLine extends StatelessWidget {
  const UploadingLine({
    super.key,
    required this.name,
    required this.percent,
    required this.onCancel,
    this.centered = false,
  });

  final String name;
  final int percent;
  final VoidCallback onCancel;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Text(
      l10n.uploadingProgress(name, percent),
      style: Theme.of(context).textTheme.bodySmall,
    );
    return Row(
      mainAxisSize: centered ? MainAxisSize.min : MainAxisSize.max,
      children: [
        if (centered) Flexible(child: text) else Expanded(child: text),
        TextButton(
          key: const ValueKey('upload-cancel'),
          onPressed: onCancel,
          child: Text(l10n.cancel),
        ),
      ],
    );
  }
}

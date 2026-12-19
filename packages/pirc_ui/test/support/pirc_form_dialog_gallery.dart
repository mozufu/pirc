import 'package:flutter/material.dart';
import 'package:pirc_ui/pirc_ui.dart';

/// Gallery fixture for the shared responsive [PircFormDialog] form surface.
///
/// It is a standalone fixture so no existing component golden baseline
/// changes while the newer form shell is introduced.
Widget pircFormDialogGallerySample() => PircFormDialog(
  key: const ValueKey<String>('gallery-form'),
  title: 'New project',
  cancelLabel: 'Cancel',
  saveLabel: 'Add',
  cancelKey: const ValueKey<String>('gallery-form-cancel'),
  saveKey: const ValueKey<String>('gallery-form-save'),
  onCancel: () {},
  onSave: () {},
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: PircSpacing.stackMd,
    children: [
      TextField(
        key: const ValueKey<String>('gallery-form-name'),
        decoration: const InputDecoration(labelText: 'Name'),
      ),
      TextField(
        key: const ValueKey<String>('gallery-form-path'),
        decoration: const InputDecoration(labelText: 'Folder on the host'),
      ),
    ],
  ),
);

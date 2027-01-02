import 'package:flutter/material.dart';
import 'package:pirc_client/pirc_client.dart';
import 'package:pirc_ui/pirc_ui.dart';

import '../files/shared_files.dart';
import '../message_pictures.dart';

/// What a pot's message is made of: what it wrote, and below it its files.
List<BubblePart> messageParts(ThreadMessage message) => [
  if (message.words.isNotEmpty || message.files.isEmpty)
    ...potMessageParts(messageId: message.id, body: message.body),
  for (final part in messageFileParts(message)) BubblePart.bare(part),
];

/// What stands for the files of [message], outside its bubble: the pictures as one
/// album, then a card for each other file.
List<Widget> messageFileParts(ThreadMessage message) {
  final placed = [
    for (final file in message.files) PlacedFile.chat(message.threadId, file),
  ];
  final pictures = [
    for (final file in placed)
      if (file.file.isPicture) file,
  ];
  return [
    if (pictures.isNotEmpty)
      Builder(
        builder: (context) => SharedPictures(
          files: pictures,
          borderRadius: BubbleCorners.of(context),
        ),
      ),
    for (final file in placed)
      if (!file.file.isPicture)
        Builder(
          builder: (context) => FileCard(
            file: file.file,
            placed: file,
            borderRadius: BubbleCorners.of(context),
          ),
        ),
  ];
}

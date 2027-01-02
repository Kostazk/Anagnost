import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'library_store.dart';
import 'quote_export.dart' show exportFileName;
import 'speech_service.dart';
import 'ui.dart';

/// The most that is copied, in characters. What is copied goes to Android in
/// one piece of at most a megabyte, two bytes to a character, and one too
/// large would close the app. An article of thirty thousand words is within it.
const copiedAtMost = 200000;

/// Copies the article [entry] as it is read now ([book]: a translation, when
/// that is shown), to paste somewhere else. One too long for that is offered
/// to the phone's other apps as a text file.
Future<void> copyArticle(BuildContext context, LibraryEntry entry, Book book) async {
  final text = articleAsText(
    book,
    title: entry.title,
    alsoCalled: [if (entry.ownTitle case final own?) own],
    from: entry.from ?? sourceLineOf(book, site: entry.site),
    address: addressOf(book) ?? entry.page,
  );
  if (text.length <= copiedAtMost) {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showSnack(context, 'The text is copied.');
    return;
  }
  try {
    const svc = SpeechService();
    final dir = await svc.shareDir();
    if (dir == null) throw const FileSystemException('there is nowhere to put the file');
    final file = File('$dir/${exportFileName(entry.title, what: 'article', plain: true)}');
    await file.writeAsString(text, flush: true);
    await svc.shareFile(file.path, mime: 'text/plain', text: entry.title);
  } on Object catch (e) {
    if (context.mounted) showSnack(context, 'The text is too long to copy, and could not be shared as a file: $e', long: true);
  }
}

// Whether a book is literature by the labels in its own file.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

Uint8List _epub(String subjects) => ZipEncoder().encodeBytes(Archive()
  ..add(ArchiveFile.string(
      'META-INF/container.xml',
      '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>'
          '<rootfile full-path="OEBPS/book.opf"/></rootfiles></container>'))
  ..add(ArchiveFile.string(
      'OEBPS/book.opf',
      '<package xmlns="http://www.idpf.org/2007/opf"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
          '<dc:title>Low Water</dc:title>$subjects</metadata></package>')));

/// The header of a Kindle book with [records] said about it, and no text.
Uint8List _mobi(List<(int, String)> records) {
  final exth = BytesBuilder();
  for (final (type, value) in records) {
    final v = utf8.encode(value);
    exth
      ..add((ByteData(8)..setUint32(0, type)..setUint32(4, v.length + 8)).buffer.asUint8List())
      ..add(v);
  }
  final said = exth.takeBytes();
  final r0 = ByteData(16 + 232 + 12 + said.length)
    ..setUint32(20, 232)
    ..setUint32(28, 65001)
    ..setUint32(128, 0x40)
    ..setUint32(16 + 232 + 8, records.length);
  final header = r0.buffer.asUint8List()
    ..setAll(16, ascii.encode('MOBI'))
    ..setAll(16 + 232, ascii.encode('EXTH'))
    ..setAll(16 + 232 + 12, said);
  final db = ByteData(86)
    ..setUint16(76, 1)
    ..setUint32(78, 86);
  return Uint8List.fromList([...db.buffer.asUint8List()..setAll(60, ascii.encode('BOOKMOBI')), ...header]);
}

void main() {
  test('a novel, stories, poems and plays are literature by any of the usual labels', () {
    for (final said in [
      ['Fiction'],
      ['FICTION / Literary', 'FICTION / Classics'],
      ['Whales -- Fiction', 'Sea stories', 'Ship captains'],
      ['Literature & Fiction'],
      ['Science fiction'],
      ['Historical fiction; Napoleonic Wars, 1800-1815 -- Campaigns -- Russia -- Fiction'],
      ['JUVENILE FICTION / Animals'],
      ['FIC019000'],
      ['American poetry'],
      ['Drama'],
      ['Short Stories', 'Harbours'],
      ['Fantasy'],
      ['Μυθιστόρημα'],
      ['ΛΟΓΟΤΕΧΝΙΑ'],
      ['Νεοελληνική ποίηση', 'Λιμάνια'],
      ['Διηγηματα'],
    ]) {
      expect(literatureBySubjects(said), isTrue, reason: '$said');
    }
  });

  test('other books are not, nor what is written about literature', () {
    for (final said in [
      ['Philosophy'],
      ['PHILOSOPHY / Movements / Critical Theory'],
      ['Nonfiction'],
      ['Non-Fiction', 'Economics'],
      ['History'],
      ['Fiction -- History and criticism'],
      ['LITERARY CRITICISM / Poetry'],
      ['Women in fiction'],
      ['Creative writing'],
      ['Fiction -- Technique'],
      ['POL005000'],
      ['Φιλοσοφία'],
      ['Λογοτεχνία - Ιστορία και κριτική'],
      ['Ιστορία της λογοτεχνίας'],
    ]) {
      expect(literatureBySubjects(said), isFalse, reason: '$said');
    }
  });

  test('a book that says nothing clear, or both, is left to its reader', () {
    for (final said in [
      <String>[],
      [''],
      ['Harbours', 'Lamps'],
      ['English literature'],
      ['Poetry', 'Philosophy'],
      ['Fiction', 'Literary Criticism'],
      ['Αξιοποίηση νερού'],
    ]) {
      expect(literatureBySubjects(said), isNull, reason: '$said');
    }
  });

  test('read from an EPUB, a Kindle book and an FB2', () {
    final epub = _epub('<dc:subject>Harbours</dc:subject><dc:subject>\n Sea   stories </dc:subject>');
    expect(subjectsOf(epub, SourceKind.epub), ['Harbours', 'Sea stories']);
    expect(literatureOf(epub, SourceKind.epub), isTrue);
    expect(literatureOf(_epub(''), SourceKind.epub), isNull);

    final mobi = _mobi([(100, 'A. Clerk'), (105, 'Philosophy'), (105, 'Ηθική')]);
    expect(subjectsOf(mobi, SourceKind.mobi), ['Philosophy', 'Ηθική']);
    expect(literatureOf(mobi, SourceKind.mobi), isFalse);

    Uint8List fb2(String genres) => utf8.encode('<?xml version="1.0"?><FictionBook><description><title-info>$genres'
        '<book-title>Low Water</book-title></title-info><src-title-info><genre>sci_history</genre></src-title-info>'
        '</description></FictionBook>');
    expect(subjectsOf(fb2('<genre>prose_classic</genre><genre match="50">antique</genre>'), SourceKind.fb2), ['Fiction', 'antique']);
    expect(literatureOf(fb2('<genre>sci_philosophy</genre>'), SourceKind.fb2), isFalse);
    final zipped = ZipEncoder().encodeBytes(Archive()..add(ArchiveFile.bytes('low.fb2', fb2('<genre>poetry</genre>'))));
    expect(literatureOf(zipped, SourceKind.fb2), isTrue);
  });

  test('a damaged file, or one of a kind with no labels, says nothing', () {
    for (final kind in SourceKind.values) {
      expect(literatureOf(Uint8List.fromList(utf8.encode('PK not a book')), kind), isNull, reason: kind.name);
      expect(literatureOf(Uint8List(0), kind), isNull, reason: kind.name);
    }
    expect(literatureOf(_epub('<dc:subject>Fiction</dc:subject>'), SourceKind.text), isNull);
  });
}

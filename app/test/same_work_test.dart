// One work saved from another address, or as a file: a list's piece is known by it, and a finished copy counts.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show SourceKind;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/reading_list.dart';
import 'package:tomevoice_spike/same_work.dart';
import 'package:tomevoice_spike/shared_text.dart' show articleIdOf;

LibraryEntry _entry(String id, String title, {List<String> by = const [], double progress = 0}) => LibraryEntry(
      id: id,
      title: title,
      authors: by,
      source: SourceKind.pdf,
      wordCount: 9000,
      sourcePath: '',
      addedAt: DateTime(2027),
      progress: progress,
    );

ReadingPiece _piece(String url, String title, {String? by}) =>
    ReadingPiece(id: url, url: Uri.parse(url), title: title, byline: by);

void main() {
  test("a paper's addresses: its publisher's, and the one that leads there", () {
    final all = addressesOf(Uri.parse('https://press.example/doi/10.1145/34421.88')).map((u) => '$u').toList();
    expect(all.first, 'https://press.example/doi/10.1145/34421.88');
    expect(all, contains('https://doi.org/10.1145/34421.88'));
    expect(all, contains('https://press.example/doi/epdf/10.1145/34421.88'));
    expect(addressesOf(Uri.parse('https://press.example/doi/pdf/10.1145/34421.88')).map((u) => '$u'),
        contains('https://press.example/doi/10.1145/34421.88'));
    expect(addressesOf(Uri.parse('https://arxiv.org/abs/2601.01234')).map((u) => '$u'),
        containsAll(['https://arxiv.org/pdf/2601.01234', 'https://doi.org/10.48550/arXiv.2601.01234']));
    final page = Uri.parse('https://news.example/a');
    expect(addressesOf(page), [page]);
  });

  test('the names in a byline, however they are put', () {
    expect(writersIn(['Ada Reed and Tom Vane']), {'reed', 'vane'});
    expect(writersIn(['Ada Reed, Tom Vane and Ines Marr']), {'reed', 'vane', 'marr'});
    expect(writersIn(['Ada Reed; Tom Vane']), {'reed', 'vane'});
    expect(writersIn(['Reed, Ada']), {'reed'});
  });

  test('a piece is known by another address of it, by its file, and not by another work of the same name', () {
    const at = 'https://press.example/doi/10.1145/34421.88';
    final piece = _piece(at, 'On the Dangers of Tall Harbours', by: 'Ada Reed and Tom Vane');
    final page = _entry(articleIdOf(Uri.parse('https://press.example/doi/epdf/10.1145/34421.88')), 'Harbours');
    expect(Shelf([page]).copyOf(piece), same(page));

    final file = _entry('f', 'On the Dangers of Tall Harbours: How Tall Is Too Tall?', by: ['Ada Reed; Tom Vane']);
    expect(Shelf([file]).copyOf(piece), same(file));
    expect(Shelf([_entry('g', 'On the Dangers of Tall Harbours', by: ['Ben Hill'])]).copyOf(piece), isNull);
    // Too little of a title to go by.
    expect(Shelf([_entry('n', 'Harbours')]).copyOf(_piece('https://a.example/x', 'Harbours')), isNull);
  });

  test("a title with its writer's name before it, on either of them", () {
    final piece = _piece('https://news.example/opinion/harbour', 'The False Calm of Tall Harbours', by: 'Ada Reed, Tom Vane');
    final page = _entry('p', 'Ada Reed: The False Calm of Tall Harbours', progress: 1);
    expect(Shelf([page]).copyOf(piece), same(page));
    final greek = _entry('g', 'Άννα Ρήγα: Η ψεύτικη γαλήνη των λιμανιών');
    expect(
        Shelf([greek]).copyOf(_piece('https://nea.example/x', 'Η ψεύτικη γαλήνη των λιμανιών', by: 'Άννα Ρήγα')), same(greek));
    final named = _piece('https://news.example/y', 'Ada Reed: The False Calm of Tall Harbours');
    final plain = _entry('q', 'The False Calm of Tall Harbours', by: ['Ada Reed']);
    expect(Shelf([plain]).copyOf(named), same(plain));
    // Another's, a part of something, or nobody to tell by.
    expect(Shelf([_entry('b', 'Ben Hill: The False Calm of Tall Harbours')]).copyOf(piece), isNull);
    expect(Shelf([_entry('c', 'Part Two: The False Calm of Tall Harbours')]).copyOf(piece), isNull);
    expect(Shelf([page]).copyOf(_piece('https://news.example/z', 'The False Calm of Tall Harbours')), isNull);
  });

  test('of several copies it is the finished one', () {
    const at = 'https://press.example/doi/10.1145/34421.88';
    final piece = _piece(at, 'On the Dangers of Tall Harbours');
    final summary = _entry(articleIdOf(Uri.parse(at)), 'On the Dangers of Tall Harbours');
    final read = _entry('f', 'On the Dangers of Tall Harbours', progress: 1);
    final shelf = Shelf([summary, read]);
    expect(shelf.copyOf(piece, id: summary.id), same(read));
    expect(Shelf([summary]).copyOf(piece, id: summary.id), same(summary));
  });
}

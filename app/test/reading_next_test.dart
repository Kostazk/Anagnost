// What comes next on a list, and what a card says of it.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/reading_list.dart';
import 'package:tomevoice_spike/reading_next.dart';

Map<String, Object?> _item(String id, String section, [Map<String, Object?> more = const {}, String why = '']) => {
      'id': id,
      'url': 'https://a.example/$id',
      'title': 'Piece $id',
      'content_text': why,
      '_anagnost': {'section': section, ...more},
    };

ReadingList _list(Map<String, String> sections, List<Map<String, Object?>> items, {Map<String, Object?> more = const {}}) =>
    readingFile(
      jsonEncode({
        'title': 'A list',
        '_anagnost': {
          'sections': [
            for (final MapEntry(:key, :value) in sections.entries) {'id': key, 'title': value, 'note': 'About $key.'},
          ],
          ...more,
        },
        'items': items,
      }),
      Uri.parse('https://lists.example/a.json'),
    ) as ReadingList;

/// A reader who takes what is next, until [stop]; or, first, what [picks].
class _Reader {
  _Reader(this.list);
  final ReadingList list;
  final taken = <String>{};
  final places = <String, String>{};

  NextPiece? get next => nextOn(list, taken: (p) => taken.contains(p.id), places: places);
  bool get week => weekToRead(list, taken: (p) => taken.contains(p.id), places: places);

  void take([String? id]) {
    final piece = id ?? next!.piece.id;
    final section = list.sections.firstWhere((s) => s.pieces.any((p) => p.id == piece)).id;
    taken.add(piece);
    places
      ..remove(section)
      ..[section] = piece;
  }

  String all() {
    final out = <String>[];
    while (next != null) {
      out.add(next!.piece.id);
      take();
    }
    return out.join(' ');
  }
}

void main() {
  final weekly = _list({
    'w2': 'Week of 26 December 2026',
    'w1': 'Catch-up: week of 5 September 2026',
  }, [
    _item('a', 'w2', {'minutes': 45, 'endorsed': true}),
    _item('b', 'w2', {'minutes': 20}),
    _item('c', 'w2', {'minutes': 12, 'paywalled': true, 'venue': 'The Post'}),
    _item('d', 'w2', {'minutes': 5, 'optional': true}),
    _item('e', 'w1'),
    _item('f', 'w1'),
  ]);
  final course = _list({
    'u1': 'Unit 1: Opening salvos, 2021–2023',
    'u2': 'Unit 2: Mind, language, meaning',
    'i': 'Interlude: a wave',
    'u3': 'Unit 3',
  }, [
    for (final (id, s) in [('a', 'u1'), ('b', 'u1'), ('c', 'u1'), ('d', 'u2'), ('e', 'i'), ('f', 'u3')]) _item(id, s),
  ]);
  final map = _list({
    'm': 'Money and what it is',
    'n': 'Nature'
  }, [
    _item('a', 'm', {'label': 'Must'}),
    _item('b', 'm', {'label': 'Should'}),
    _item('c', 'n', {'label': 'Must'}),
    _item('d', 'n', {'label': 'Should'}),
  ]);

  test('how a list is laid out is told by the names of its parts', () {
    expect([for (final l in [weekly, course, map]) shapeOf(l)], [ListShape.weeks, ListShape.units, ListShape.themes]);
    expect(shapeOf(_list({'x': 'All of it'}, [_item('a', 'x')])), ListShape.plain);
    expect(shapeOf(_list({}, [_item('a', '')])), ListShape.plain);
  });

  test('a week begins with a short one, a course is in its order, and what must be read is before the rest', () {
    expect(_Reader(weekly).all(), 'c a b d e f');
    expect(_Reader(course).all(), 'a b c d e f');
    expect(_Reader(map).all(), 'a c b d');
  });

  test('it goes on from the last one taken, and what was passed over comes round again', () {
    final r = _Reader(course)..take('b');
    expect(r.next!.piece.id, 'c');
    r.take('d');
    expect(r.all(), 'e f a c');
  });

  test('a new week is before an old one, until it has been gone through', () {
    final r = _Reader(weekly)..take('e');
    expect((r.next!.piece.id, r.week), ('c', true), reason: 'an older week was only looked into');
    r.take('b');
    expect((r.next!.piece.id, r.week), ('d', false), reason: 'what is left can be left out');
    r.take();
    expect(r.next!.piece.id, 'f', reason: 'the older week has one left');
    expect(r.all(), 'f c a', reason: 'those passed over come last');
    expect(_Reader(course).week, isFalse);
  });

  test('where it is, in few words', () {
    List<String> at(ReadingList l, String id) => placeOf(l, (_Reader(l)..take(id)).nextIs(id));
    expect(at(weekly, 'c'), ['Week of 26 Dec', 'Piece 1 of 4']);
    expect(at(weekly, 'e'), ['Week of 5 Sep', 'Piece 1 of 2']);
    expect(at(course, 'b'), ['Unit 1 of 3:', 'Opening salvos', 'Piece 2 of 3']);
    expect(at(course, 'e'), ['Interlude: a wave', 'Piece 1 of 1']);
    expect(at(course, 'f'), ['Unit 3 of 3', 'Piece 1 of 1']);
    expect(at(map, 'd'), ['Nature', 'Work 2 of 2']);
  });

  test('what is known of it, less and less for less room, and nothing of what is not known', () {
    List<String> facts(ListShape shape, Map<String, Object?> more) =>
        factsOf(shape, _list({}, [_item('a', '', more)]).pieces.single);
    expect(facts(ListShape.weeks, {'venue': 'The Post (online)', 'minutes': 12, 'paywalled': true, 'published': '21 Dec 2026'}),
        ['The Post · 12 min · paywalled', '12 min · paywalled']);
    expect(facts(ListShape.units, {'label': 'Academic', 'venue': 'FAccT', 'published': '2021', 'paywalled': false}),
        ['Academic · FAccT, 2021 · free to read', 'FAccT, 2021 · free to read', 'FAccT, 2021', 'FAccT']);
    expect(
        facts(ListShape.themes, {'label': 'Must', 'kind': 'book', 'byline': 'Ada Reed', 'published': '2018; German 2016', 'venue': 'Press'})
            .first,
        'Ada Reed · book, 2018 · must-read');
    expect(facts(ListShape.themes, {'label': 'Should', 'byline': 'A, B, C and D', 'published': '2014'}).first, 'A and others, 2014');
    expect(facts(ListShape.units, {}), isEmpty);
  });

  test('under the reason: what the week, the unit or the work is about', () {
    ({String why, String? about, String fits}) words(Map<String, Object?> more, String why,
        {String section = 'Money', String? note, int at = 0}) {
      final l = ReadingList(title: 'L', sections: [
        for (final (i, s) in [section, 'Another'].indexed)
          ReadingSection(id: '$i', title: s, note: note ?? '', pieces: _list({}, [_item('$i', '', more, why)]).pieces.toList()),
      ]);
      return wordsOf(l, (section: l.sections[at], piece: l.sections[at].pieces.single, number: 1, count: 1));
    }

    expect(words({}, 'Short.', section: 'Week of 5 May 2026', note: 'The conversation this week: with the story told, all turned.'),
        (why: 'Short.', about: 'This week', fits: 'With the story told, all turned.'));
    expect(words({}, 'Short.', section: 'Unit 1: Wind', note: 'What it is for.'),
        (why: 'Short.', about: 'The unit', fits: 'What it is for.'));
    expect(wordsOf(course, (_Reader(course)..take('d')).next!).about, 'The interlude');
    // By itself, or in a paragraph that says its name.
    const said = (why: 'It argues.', about: 'Why it matters', fits: 'It won a prize.');
    expect(words({'whyItMatters': 'It won a prize.'}, 'It argues.'), said);
    expect(words({}, 'It argues.\n\nWhy it matters: It won a prize.\n\nWay in: A review'), said);
    // Twice, the second time under another name and in small letters: once.
    final twice = _list({}, [
      _item('a', '', {'whyItMatters': 'It won a prize.', 'wayIn': 'A review'}, 'It argues.\n\nSignals: it won a prize.\n\nWay in: A review'),
    ]).pieces.single;
    expect(twice.why, 'It argues.\n\nSignals: it won a prize.\n\nWay in: A review');
    expect(twice.reasons, ['It argues.']);
    // The next paragraph has no name, and is given none.
    expect(words({}, 'It argues.\n\nIt won a prize.\n\nWay in: A review'), (why: 'It argues.', about: null, fits: 'It won a prize.'));
    expect(words({}, 'It argues.'), (why: 'It argues.', about: null, fits: ''));
    expect(words({}, 'It argues.', note: 'On money.'), (why: 'It argues.', about: 'The theme', fits: 'On money.'));
    final some = _list({'m': 'Money', 'n': 'Nature'}, [
      _item('a', 'm', {'whyItMatters': 'It won a prize.'}, 'It argues.'),
      _item('b', 'n', const {}, 'It counts.'),
    ]);
    final without = nextOn(some, taken: (p) => p.id == 'a')!;
    expect(wordsOf(some, without), (why: 'It counts.', about: null, fits: ''), reason: 'the others say why they matter');
  });

  test('a way in is what is added, and a book with one can be', () {
    ReadingPiece piece(Map<String, Object?> more, [String why = 'It argues.']) =>
        _list({}, [_item('a', '', more, why)]).pieces.single;
    final book = piece({'kind': 'book', 'wayIn': 'The prize citation'});
    expect((wayInOf(book), book.readable), ('The prize citation', true));
    expect(book.why, 'It argues.\n\nWay in: The prize citation', reason: 'the page of the lists says so too');
    expect(piece({'kind': 'book'}).readable, isFalse);
    final told = piece({}, 'It argues.\n\nWay in: The prize citation');
    expect((wayInOf(told), told.why), ('The prize citation', 'It argues.\n\nWay in: The prize citation'));
    expect(wayInOf(piece({}, 'It argues.\n\nWay in: The article (open access)')), isNull, reason: 'that is the work itself');
  });

  test('a short name is taken where a list gives one, and a long title is cut at its end', () {
    final l = readingFile(
      jsonEncode({
        'title': 'Thinking about things: weekly digest',
        '_anagnost': {
          'shortTitle': 'Digest',
          'sections': [
            {'id': 'a', 'title': 'Unit 1: A very long name for it', 'shortTitle': 'Long'},
          ],
        },
        'items': [_item('x', 'a')],
      }),
      Uri.parse('https://lists.example/a.json'),
    ) as ReadingList;
    expect(l.shortTitle, 'Digest');
    expect(placeOf(l, nextOn(l, taken: (_) => false)!), ['Unit 1 of 1:', 'Long', 'Piece 1 of 1']);
    expect(shortTitleOf('Climbing the hill: on wind, stones and all else'), 'Climbing the hill');
    expect(shortTitleOf('The mill (2023); also The miller (2017)'), 'The mill');
    expect(shortTitleOf('Re: wind'), 'Re: wind');
    expect(shortTitleOf('Wind'), 'Wind');
  });
}

extension on _Reader {
  NextPiece nextIs(String id) {
    for (final s in list.sections) {
      for (final (i, p) in inOrder(shapeOf(list), s).indexed) {
        if (p.id == id) return (section: s, piece: p, number: i + 1, count: s.pieces.length);
      }
    }
    throw StateError(id);
  }
}

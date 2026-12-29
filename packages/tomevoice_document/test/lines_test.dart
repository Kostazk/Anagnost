import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

const _first = ['The harbour keeps its lamps alight,', 'and nobody comes home tonight;', 'the nets are dry,'];
const _second = ['the gulls are few', 'and what the water said was true.'];
final _stanzas = [_first.join('\n'), _second.join('\n')];

List<Block> _html(String body) => blocksFromHtml('<html><body>$body</body></html>');

/// What is on the page, line by line.
List<String> _set(Iterable<Block> blocks) => [for (final b in blocks) linedText(b)];

List<String> _text(String raw) =>
    _set([for (final s in sectionsFromPlainText(raw, fallbackTitle: 'Book')) ...s.blocks]);

String _wrap(String text, int width) {
  final lines = <String>[];
  var line = '';
  for (final word in text.split(' ')) {
    if (line.isNotEmpty && line.length + 1 + word.length > width) {
      lines.add(line);
      line = word;
    } else {
      line = line.isEmpty ? word : '$line $word';
    }
  }
  return [...lines, line].join('\n');
}

const _prose = 'When the committee met again in the spring, nobody could remember who had asked for the report, '
    'and the clerk who had written most of it was no longer with them. It was read out all the same, slowly, by a '
    'man who had not seen it before, and by the end of the afternoon it had been agreed that something ought to be '
    'done, that it ought to be done soon, and that somebody else had better do it.';

void main() {
  group('a page', () {
    test('a poem keeps its lines, and its words are as they always were', () {
      final got = _html('<p>${_first.join('<br/>\n')}<br/>\n<br/>\n${_second.join('<br/>')}</p>');
      expect(_set(got), _stanzas);
      expect(got.first.text, _first.join(' '));
      expect(got.first.look.lines, [_first[0].length, _first[0].length + 1 + _first[1].length]);
      // Said as one sentence, as it is written.
      expect(got.first.sentences, hasLength(1));
    });

    test('an address, and a line under a bold one', () {
      expect(_set(_html('<p>The Reading Room<br>12 Quay Street<br>Hull</p>')), ['The Reading Room\n12 Quay Street\nHull']);
      expect(_set(_html('<p><strong>Who asked?</strong><br/>Nobody did.</p>')), ['Who asked?\nNobody did.']);
    });

    test('a line break at the end of a paragraph, or before it, is nothing', () {
      final got = _html('<p><br/>One line only.<br/></p>');
      expect(_set(got), ['One line only.']);
      expect(got.single.look.isPlain, isTrue);
    });

    test('a heading is one line', () {
      final got = _html('<h2>Part One<br/>The Harbour</h2><p>Text.</p>');
      expect(got.first.text, 'Part One The Harbour');
      expect(got.first.look.lines, isEmpty);
    });

    test('an e-mail wrapped at its width is a paragraph', () {
      final got = _html('<p>${_wrap(_prose, 72).replaceAll('\n', '<br/>\n')}</p>');
      expect(_set(got), [_prose]);
    });

    test('lines about as long as one another are lines all the same', () {
      const even = ['The boats went out, as they always had,', 'And came back in with the morning light,', 'Because the wind was cold and glad;',
        'Though as for the men, and what they had,', 'They never said it was half as bright,'];
      expect(_set(_html('<p>${even.join('<br/>')}</p>')), [even.join('\n')]);
      expect(_text([for (final l in even) l.toLowerCase()].join('\n')), [even.join('\n').toLowerCase()]);
    });

    test('links and notes are where they were', () {
      final got = _html('<p>The harbour<br/>keeps its <a href="https://example.org/lamps">lamps<br/>alight</a>,<br/>they say</p>').single;
      expect(linedText(got), 'The harbour\nkeeps its lamps\nalight,\nthey say');
      final link = got.links.single;
      expect(got.text.substring(link.start, link.end), 'lamps alight');
    });

    test('in a quotation and in a list', () {
      final got = _html('<blockquote><p>${_first.join('<br/>')}</p></blockquote><ul><li>One<br/>and more</li></ul>');
      expect(_set(got), [_stanzas.first, 'One\nand more']);
      expect(got.first.look.quoted, isTrue);
      expect(got.last.look.mark, isNotNull);
    });
  });

  group('a poem with a block to a line', () {
    test('its stanzas set apart by an empty one', () {
      final lines = [..._first, '', ..._second];
      final got = _html('<div class="o-poem">${[
        for (final l in lines) '<div style="text-indent: -1em">${l.isEmpty ? '&nbsp;' : l}<br/></div>',
      ].join()}</div>');
      expect(_set(got), _stanzas);
    });

    test('its stanzas each a block', () {
      String stanza(List<String> lines) =>
          '<div class="stanza">${[for (final l in lines) '<div class="verse indent0" id="${l.split(' ').take(3).join('-')}">$l</div>\n'].join()}</div>\n';
      final got = htmlChapter('<html><body><div class="poetry">\n${stanza(_first)}${stanza(_second)}</div></body></html>');
      expect(_set(got.blocks), _stanzas);
      expect(got.anchors['the-gulls-are'], 1);
    });

    test('a book that names each line', () {
      final got = _html('<p>He read it out.</p>'
          '${[for (final l in _first) '<p class="verse1">$l</p>'].join('\n')}<p>Nobody spoke.</p>');
      expect(_set(got), ['He read it out.', _stanzas.first, 'Nobody spoke.']);
    });

    test('two lines of a program are one', () {
      expect(_html('<pre><span>for page in book:\n    read(page)</span></pre>').single.role, BlockRole.code);
    });

    test('a page number in a stanza is no line of it', () {
      final got = _html('<div class="poem">${[for (final l in _first) '<p>$l</p>'].join('<div class="pagenum">[127]</div>')}</div>');
      expect(_set(got), [_stanzas.first]);
    });

    test('paragraphs that are not lines stay paragraphs', () {
      expect(_set(_html('<div class="poem"><p>${_first.join('<br/>')}</p><p>${_second.join('<br/>')}</p></div>')), _stanzas);
      expect(_set(_html('<div class="category-poetry"><p>He said no.</p><p>She said yes.</p></div>')),
          ['He said no.', 'She said yes.']);
      expect(_set(_html('<div class="col-lg-6 lg"><p>He said no.</p><p>She said yes.</p></div>')),
          ['He said no.', 'She said yes.']);
      expect(_set(_html('<div class="universe"><p>He said no.</p><p>She said yes.</p></div>')),
          ['He said no.', 'She said yes.']);
    });
  });

  group('typed in its lines', () {
    test('a poem, whatever it is called', () {
      for (final open in ['<pre>', '<pre class="wp-block-verse">']) {
        final got = _html('$open${_first.join('\n')}\n\n${_second.join('\r\n')}</pre>');
        expect(_set(got), _stanzas, reason: open);
        expect(got.first.role, BlockRole.paragraph);
      }
      expect(_set(_html('<div class="poem">\n${_first.join('\n')}\n</div>')), [_stanzas.first]);
    });

    test('a program is one still, in its lines', () {
      final got = _html('<pre><code>first line\nsecond line</code></pre><pre>if (a) {\n  b();\n}</pre>');
      expect([for (final b in got) b.role], [BlockRole.code, BlockRole.code]);
      expect(_set(got), ['first line\nsecond line', 'if (a) {\nb();\n}']);
    });

    test('a letter wrapped at its width is paragraphs', () {
      expect(_set(_html('<pre>${_wrap(_prose, 70)}\n\nYours,\nA. Clerk</pre>')).first, _prose);
    });
  });

  group('plain text', () {
    test('a poem in stanzas', () => expect(_text('${_stanzas.join('\n\n')}\n'), _stanzas));

    test('a poem in one', () {
      final all = [..._first, ..._second];
      expect(_text(all.join('\n')), [all.join('\n')]);
      expect(_text('LOW WATER\n\n${all.join('\n')}'), ['LOW WATER', all.join('\n')]);
    });

    test('Greek', () {
      const lines = ['Το λιμάνι κρατά τα φώτα του αναμμένα,', 'κανείς δεν γυρίζει απόψε,', 'τα δίχτυα στεγνά·', 'κι ό,τι είπε το νερό ήταν αλήθεια.'];
      expect(_text(lines.join('\n')), [lines.join('\n')]);
    });

    test('verse in a text wrapped at a width', () {
      final got = _text('${_wrap(_prose, 70)}\n\n    ${_first.join('\n    ')}\n\n${_wrap(_prose, 70)}');
      expect(got, [_prose, _stanzas.first, _prose]);
    });

    test('a paragraph to a line, and a list of a word or two, are left so', () {
      expect(_text('One thing happened.\nThen another did.\nThen nothing, for a while.\nIt ended.'), hasLength(4));
      expect(_text('milk\neggs\nbread\ntea'), hasLength(4));
    });

    test('chapters are found as before', () {
      final s = sectionsFromPlainText('Chapter 1\nThe Harbour\n\n${_stanzas.first}\n\nChapter 2\nThe Sea\n\n${_stanzas.last}', fallbackTitle: 'Book');
      expect([for (final x in s) x.title], ['Chapter 1 The Harbour', 'Chapter 2 The Sea']);
      expect(linedText(s.first.blocks.last), _stanzas.first);
    });

    test('a poem and nothing else is told from the rest', () {
      expect(stanzasOf(_stanzas.join('\n\n')), [_first, _second]);
      expect(stanzasOf(_prose), isNull);
      expect(stanzasOf(_wrap(_prose, 60)), isNull);
      expect(stanzasOf('Home\nAbout\nContact\nShop\n\n$_prose\n\n$_prose'), isNull);
      expect(stanzasOf('milk\neggs\n\nbread\ntea'), isNull);
    });
  });

  group('kept', () {
    final verse = makeBlock(role: BlockRole.paragraph, text: inLines(_first));

    test('with the book', () {
      final again = Block.fromJson(verse.toJson());
      expect(linedText(again), _stanzas.first);
      expect(again.text, verse.text);
    });

    test('in what is copied out of it', () {
      final book = assembleBook(
        id: 'a',
        metadata: const BookMetadata(title: 'Low Water'),
        sections: [(title: 'Low Water', blocks: [verse, makeBlock(role: BlockRole.paragraph, text: inLines(_second))])],
        source: SourceKind.html,
      );
      expect(articleAsText(book), 'Low Water\n\n${_stanzas.join('\n\n')}');
    });

    test('there and back', () {
      final (:text, :lines) = unlined(_stanzas.first);
      expect(text, verse.text);
      expect(lines, verse.look.lines);
      expect(unlined('No lines.').lines, isEmpty);
    });

    test('a long verse with no stop in it is cut where lines end', () {
      final lines = [for (var i = 0; i < 14; i++) 'and the ${'long ' * (i % 4)}water went on and on'];
      final b = makeBlock(role: BlockRole.paragraph, text: inLines(lines));
      expect(b.sentences.length, greaterThan(1));
      for (final s in b.sentences.take(b.sentences.length - 1)) {
        expect(b.look.lines, contains(s.endOffset));
      }
    });
  });
}

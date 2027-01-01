import 'package:tomevoice_document/tomevoice_document.dart' show Book, PageAnchor, SourceKind, arxivDoi, ownPaperIds;

import 'library_store.dart';
import 'organise.dart';
import 'reading_list.dart';
import 'shared_text.dart' show articleIdOf;

// One work under several addresses, and as a page and a file: the reader who
// has read a paper's PDF has read what a list gives the address of its
// abstract for.

final _doiIn = RegExp(r'10\.\d{4,9}/[^\s?#&]+', caseSensitive: false);
final _arxivIn = RegExp(r'arxiv\.org/(?:abs|pdf|html)/(\d{4}\.\d{4,5}|[a-z.-]+/\d{7})', caseSensitive: false);

/// The DOI in the address [url] ("10.1145/3442188"), in small letters; null
/// with none.
String? doiOf(Uri url) {
  final doi = _doiIn.stringMatch(Uri.decodeFull(url.path))?.toLowerCase();
  return doi?.replaceFirst(RegExp(r'(?:\.pdf|/(?:full|pdf|epdf|abstract|html|epub))?/?$'), '');
}

/// What [book] is known by wherever it is found: the DOI it gives as its own,
/// that in the address it was read from, and arXiv's; none for most.
List<String> worksOf(Book book) {
  final at = isArticleBook(book) ? Uri.tryParse(book.metadata.identifier ?? '') : null;
  final own = {
    ...book.metadata.dois,
    if (at != null) ...[
      if (doiOf(at) case final doi?) doi,
      if (_arxivIn.firstMatch('${at.host}${at.path}')?[1] case final number?) arxivDoi(number),
    ],
  };
  if (own.isNotEmpty || book.source != SourceKind.pdf) return [...own];
  // One read before its DOI was kept may still have it among the notes of its
  // first page.
  return ownPaperIds([
    for (final s in book.sections.take(3))
      for (final b in s.blocks)
        if (b.anchor case PageAnchor(page: 0)) b.text,
  ].join('\n'));
}

/// A preprint's DOI: what it came out as has another.
final _preprint = RegExp(r'^10\.(?:48550|2139|31234|31235|31219|1101|20944|26434|21203|36227)/');

/// Whether [a] and [b] say they are one work by a DOI both have; false when
/// both came out under one and they are not the same; null when that says
/// nothing.
bool? sameDoi(LibraryEntry a, LibraryEntry b) {
  final x = a.dois ?? const <String>[], y = b.dois ?? const <String>[];
  if (x.any(y.contains)) return true;
  bool out(String doi) => !_preprint.hasMatch(doi);
  return x.any(out) && y.any(out) ? false : null;
}

/// The addresses the work at [url] may have been saved from: its own, and for
/// a paper its publisher's others (what it is about, the whole of it, its file)
/// and the one that leads there.
List<Uri> addressesOf(Uri url) {
  final at = '${url.host}${url.path}';
  if (_arxivIn.firstMatch(at)?[1] case final paper?) {
    return [
      url,
      for (final kind in const ['abs', 'html', 'pdf']) Uri.parse('https://arxiv.org/$kind/$paper'),
      Uri.parse('https://doi.org/10.48550/arXiv.$paper'),
    ];
  }
  final doi = doiOf(url);
  if (doi == null) return [url];
  final site = url.host.endsWith('doi.org') ? null : url.host;
  // As it is written here: an address may mind its capitals.
  final own = _doiIn.stringMatch(Uri.decodeFull(url.path))!.substring(0, doi.length);
  return [
    url,
    Uri.parse('https://doi.org/$own'),
    if (site != null && url.path.contains('/doi/'))
      for (final kind in const ['', 'abs/', 'full/', 'pdf/', 'epdf/', 'fullHtml/']) Uri.parse('https://$site/doi/$kind$own'),
  ];
}

/// The family names in [byline], however they are put: "A. Rose and B. Hill",
/// "Rose, A.; Hill, B.", "A. Rose, B. Hill".
Set<String> writersIn(Iterable<String> byline) => familyNames([
      for (final b in byline)
        for (final part in b.split(RegExp(r'\s*;\s*|\s+(?:and|&|και)\s+')))
          // "Rose, Anna" is one; "Anna Rose, Ben Hill" are two.
          if (RegExp(r'^[^,]*\s[^,]*,').hasMatch(part)) ...part.split(RegExp(r'\s*,\s*')) else part,
    ]);

/// A title as some sites put it, its writer first ("Ada Reed: The Tall
/// Harbour"): the names before it and the title itself, as titles are
/// compared. Null for one with nothing before it.
({Set<String> names, String title})? _afterName(String title) {
  final put = RegExp(r'^([^:]{3,80}):\s+(.+)$').firstMatch(title.trim());
  return put == null ? null : (names: writersIn([put[1]!]), title: titleKey(put[2]!));
}

/// What is in the library, to find a list's pieces in, whatever they were
/// saved from.
class Shelf {
  Shelf(Iterable<LibraryEntry> entries)
      : byId = {
          for (final e in entries)
            for (final id in e.also) id: e,
          for (final e in entries) e.id: e,
        } {
    for (final e in byId.values.toSet()) {
      if (e.isWeb || e.isAudiobook) continue;
      final t = titleKey(e.title);
      if (_says(t)) (_byTitle[t] ??= []).add(e);
      if (_afterName(e.title) case final own? when own.title != t && _says(own.title)) {
        (_byOwnTitle[own.title] ??= []).add((e, own.names));
      }
    }
  }

  static final none = Shelf(const []);

  /// That of [index], made once however often its page is drawn.
  static Shelf of(LibraryIndex index) => _made[index] ??= Shelf(index.entries);
  static final _made = Expando<Shelf>();

  /// By its id, and by those of the copies merged into it.
  final Map<String, LibraryEntry> byId;
  final _byTitle = <String, List<LibraryEntry>>{};

  /// Those with something before their title, by the title, and who that
  /// names if it is a name.
  final _byOwnTitle = <String, List<(LibraryEntry, Set<String>)>>{};

  /// Whether a title, as it is compared, is enough to go by: "Notes" is not.
  static bool _says(String title) => title.length >= 12 && title.contains(' ');

  /// What [piece] is here; of several copies the one that is finished. [id] is
  /// that of what was added for it.
  LibraryEntry? copyOf(ReadingPiece piece, {String? id}) {
    final own = byId[id];
    if (own != null && own.finished) return own;
    final others = [
      for (final at in addressesOf(piece.url))
        if (byId[articleIdOf(at)] case final e?) e,
      ..._alike(piece),
    ];
    return others.where((e) => e.finished).firstOrNull ?? own ?? others.firstOrNull;
  }

  /// The same title, and nobody named on the one who is not on the other; or
  /// the same with its writer's name before it on one of them, when it is
  /// its writer's ("Part Two: The Tall Harbour" is another work's part).
  Iterable<LibraryEntry> _alike(ReadingPiece piece) {
    final t = titleKey(piece.title);
    final by = writersIn([if (piece.byline case final b?) b]);
    return [
      if (_says(t)) ...[
        for (final e in _byTitle[t] ?? const <LibraryEntry>[])
          if (writersIn(e.authors) case final of when by.isEmpty || of.isEmpty || by.intersection(of).isNotEmpty) e,
        for (final (e, names) in _byOwnTitle[t] ?? const <(LibraryEntry, Set<String>)>[])
          if (by.intersection(names).isNotEmpty) e,
      ],
      if (_afterName(piece.title) case final own? when own.title != t && _says(own.title))
        for (final e in _byTitle[own.title] ?? const <LibraryEntry>[])
          if (writersIn(e.authors).intersection(own.names).isNotEmpty) e,
    ];
  }
}

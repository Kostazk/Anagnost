import 'dart:typed_data';

import 'formats/epub.dart';
import 'formats/fb2.dart';
import 'formats/mobi.dart';
import 'model.dart';

/// Whether the file of a book, [bytes], says of itself that it is literature
/// (a novel, stories, poems, a play), or that it is something else; null when
/// it says neither, or both, or is of a kind that says nothing.
bool? literatureOf(Uint8List bytes, SourceKind kind) => literatureBySubjects(subjectsOf(bytes, kind));

/// The subjects a book's file gives it: an EPUB's `dc:subject`, a Kindle
/// book's own record of them, an FB2's genres. Empty when there are none, or
/// the file does not open.
List<String> subjectsOf(Uint8List bytes, SourceKind kind) {
  try {
    return switch (kind) {
      SourceKind.epub => epubSubjects(bytes),
      SourceKind.mobi => mobiSubjects(bytes),
      SourceKind.fb2 => fb2Subjects(bytes),
      _ => const [],
    };
  } on Object {
    // A damaged file is the import's to complain of.
    return const [];
  }
}

/// What [subjects] make of a book: true for literature, false for anything
/// else they name, null when they are silent or do not agree. "Whales --
/// Fiction" is a novel's; "Fiction -- History and criticism" is not.
bool? literatureBySubjects(Iterable<String> subjects) {
  var literary = false, other = false;
  for (final s in subjects.expand((s) => s.split(RegExp('[;|]')))) {
    final label = s.trim().toLowerCase();
    if (label.isEmpty) continue;
    if (_code.hasMatch(label)) {
      _literaryCode.hasMatch(label) ? literary = true : other = true;
    } else if (_onLiterature.hasMatch(label)) {
      other = true;
    } else if (_literature.hasMatch(label)) {
      literary = true;
    } else if (_elsewhere.hasMatch(label)) {
      other = true;
    }
  }
  return literary == other ? null : literary;
}

/// The book trade's codes (BISAC): three letters and six figures.
final _code = RegExp(r'^[a-z]{3}\d{6}$');
final _literaryCode = RegExp('^(fic|poe|dra|juv|yaf|lco)');

/// What is written about literature, or on how to write it.
final _onLiterature = RegExp(
  r'criticism|(?<!\p{L})(critique|study and teaching|technique|authorship|writing|theory|philosophy|bibliography|'
  r'in (fiction|poetry|drama|literature))(?!\p{L})|'
  r'κριτικ[ηή]|θεωρ[ιί]α|μελ[εέ]τ|(?<!\p{L})(ιστορ[ιί]α|φιλοσοφ[ιί]α) (της|του)(?!\p{L})',
  unicode: true,
);

final _literature = RegExp(
  r'(?<!\p{L}|non[- ])(fiction|novels?|novellas?|poems?|poetry|sonnets?|plays|drama|tragedies|comedies|fairy tales|'
  r'(short|love|detective|mystery|ghost|horror|adventure|sea|war|fantasy|western|christmas) stor(y|ies)|'
  r'bildungsromans?|web novels?)(?!\p{L})|'
  r'^((epic |dark |urban )?fantasy|romance|thrillers?|mystery)$|'
  r'(?<!\p{L})(λογοτεχν[ιί]α|πεζογραφ[ιί]α|πο[ιί][ηή](ση|μα(τα)?)|δι[ηή]γ[ηή]μα(τα)?|μυθιστ[οό]ρ[ηή]μα(τα)?|'
  r'νουβ[εέ]λ(α|ες)|θεατρικ[αά] [εέ]ργα|παραμ[υύ]θια?)(?!\p{L})',
  unicode: true,
);

/// The headings that other books are put under, at the start of a label.
final _elsewhere = RegExp(
  r'^(non-?fiction|philosoph|histor(y|ical)|biograph|autobiograph|memoirs?|essays|politic|economic|business|social|'
  r'sociolog|anthropolog|psycholog|psychoanaly|scien|mathematic|medic|health|technolog|computer|law(?!\p{L})|religio|'
  r'theolog|self-help|reference|education|linguistic|language arts|art(?!\p{L})|architecture|music|cook|travel|nature|'
  r'φιλοσοφ|ιστορ[ιί]α|βιογραφ|αυτοβιογραφ|δοκ[ιί]μι|πολιτικ|οικονομ|κοινωνι|ψυχολογ|ψυχαν[αά]λυ|θρησκε|επιστ[ηή]μ)',
  unicode: true,
);

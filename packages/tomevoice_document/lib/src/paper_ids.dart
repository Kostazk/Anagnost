// What a paper is known by wherever it is found: its DOI, and for a preprint
// the number arXiv gave it, which is a DOI too.

/// The DOI of arXiv's paper [number] ("2101.00001"), in small letters.
String arxivDoi(String number) => '10.48550/arxiv.${number.toLowerCase()}';

/// What the paper whose first page says [text] is known by: the one DOI
/// printed there, and arXiv's number when it is stamped with one; in small
/// letters. A page that names two DOIs cites another paper, and which is its
/// own is not guessed.
List<String> ownPaperIds(String text) {
  // An address cut at a line's end goes on over it.
  final whole = text.replaceAllMapped(_cutDoi, (m) => m[1]!);
  final named = {
    for (final m in _doi.allMatches(whole))
      if (_bare(m[0]!) case final doi when !doi.startsWith('10.48550/')) doi,
  };
  // Cut short in one place and whole in another.
  named.removeWhere((a) => named.any((b) => b.length > a.length && b.startsWith(a)));
  final stamp = _stamped.firstMatch(text.replaceAll(RegExp(r'\s+'), ' '));
  return [
    if (named.length == 1) named.single,
    if (stamp != null) arxivDoi(stamp[1]!),
  ];
}

/// [said] as a DOI by itself ("doi:10.1145/3442188." is "10.1145/3442188");
/// null when there is none in it.
String? doiIn(String said) {
  final found = _doi.firstMatch(said);
  return found == null ? null : _bare(found[0]!);
}

/// Without what the sentence around it closes with.
String _bare(String doi) {
  var d = doi.toLowerCase();
  while (true) {
    final last = d[d.length - 1];
    final open = switch (last) { ')' => '(', ']' => '[', _ => null };
    final closes = open != null && open.allMatches(d).length < last.allMatches(d).length;
    if (!closes && !_trailing.contains(last)) return d;
    d = d.substring(0, d.length - 1);
  }
}

const _trailing = '.,;:"\'”’»>}*';

final _doi = RegExp(r'\b10\.\d{4,9}/[^\s"<>]*[^\s"<>.,;:]');
final _cutDoi = RegExp(r'(\b10\.\d{4,9}/\S*[./-])(?:\r?\n|\u2029)+(?=\d)');

/// As arXiv prints it up the side of a first page: "arXiv:2101.00001v2
/// [cs.CL] 1 Jan 2021". A reference gives the number alone.
final _stamped = RegExp(r'arXiv:\s?(\d{4}\.\d{4,5}|[a-z-]+(?:\.[A-Z]{2})?/\d{7})(?:v\d+)?\s?\[[\w.-]+\]');

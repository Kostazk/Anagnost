import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

void main() {
  test('the one DOI on a first page is the paper\'s own, however it is printed', () {
    expect(ownPaperIds('Ada Reed. 2031. Tall Harbours. https://doi.org/10.5555/1234567.7654321\n1 INTRODUCTION'),
        ['10.5555/1234567.7654321']);
    expect(ownPaperIds('doi: 10.5555/ABC(83)90189-5.'), ['10.5555/abc(83)90189-5']);
    expect(ownPaperIds('(see https://doi.org/10.5555/tall.harbour)'), ['10.5555/tall.harbour']);
    expect(ownPaperIds('A page with none, and version 10.2 of a thing'), isEmpty);
  });

  test('cut at the end of a line, it goes on over it', () {
    expect(ownPaperIds('https://doi.org/10.5555/1234567.\n7654321 and more'), ['10.5555/1234567.7654321']);
    // Cut in one place and whole in another.
    expect(ownPaperIds('10.5555/1234567.\nAnd on. 10.5555/1234567.7654321'), ['10.5555/1234567.7654321']);
  });

  test('of two, which is its own is not guessed', () {
    expect(ownPaperIds('10.5555/one.1 A reply to 10.5555/two.2'), isEmpty);
  });

  test('arXiv\'s stamp is one, and a number in a note is not', () {
    expect(ownPaperIds('arXiv:2101.00001v2 [cs.CL] 1 Jan 2021\nTall Harbours'), ['10.48550/arxiv.2101.00001']);
    expect(ownPaperIds('arXiv:2101.00001v2\n[cs.CL]\n1 Jan 2021 doi:10.5555/one.1'), ['10.5555/one.1', '10.48550/arxiv.2101.00001']);
    expect(ownPaperIds('1 As in arXiv:1999.00001, and others.'), isEmpty);
  });

  test('a PDF keeps it, though it is not read out', () {
    final book = bookFromPdfText(id: 'a', pages: ['Tall Harbours\nhttps://doi.org/10.5555/1234567.7654321\nThe harbour was tall, and the ships were small.']);
    expect(book.metadata.dois, ['10.5555/1234567.7654321']);
    expect(Book.fromJson(book.toJson()).metadata.dois, ['10.5555/1234567.7654321']);
    expect(book.metadata.copyWith(title: 'Other').dois, ['10.5555/1234567.7654321']);
  });
}

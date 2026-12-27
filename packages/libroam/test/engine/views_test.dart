import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/library/views.dart';
import 'package:libroam/model/book_view.dart';

void main() {
  BookProgress? progress(
    Duration time, {
    Duration? inFile,
    Duration? inLibrary,
  }) => bookView((
    isbn: '1',
    title: 'One',
    authors: const [],
    coverUrl: null,
    color: null,
    duration: inLibrary,
    download: null,
    progress: (time: time, duration: inFile, listenedAt: DateTime.utc(2026)),
  ), percent: null).progress;

  test('says how much is left', () {
    const length = Duration(hours: 10);
    expect(
      progress(const Duration(hours: 6, minutes: 48), inFile: length),
      const BookProgress(percent: 68, text: '3 h 12 min left'),
    );
    // Before it was downloaded, only the library knows.
    expect(
      progress(const Duration(hours: 5), inLibrary: length)?.text,
      '5 h left',
    );
    expect(
      progress(length - const Duration(seconds: 2), inFile: length),
      const BookProgress(percent: 99, text: 'less than 1 min left'),
    );
    expect(progress(length, inFile: length)?.isFinished, isTrue);
  });

  test('does not guess', () {
    expect(progress(const Duration(hours: 1)), isNull);
    expect(progress(Duration.zero, inFile: const Duration(hours: 1)), isNull);
  });

  BookDetails details({
    String? series,
    num? number,
    String? publisher,
    DateTime? publishedAt,
  }) => bookDetails('1', (
    subtitle: null,
    narrators: const [],
    series: series,
    seriesNumber: number,
    duration: null,
    publisher: publisher,
    publishedAt: publishedAt,
    description: null,
  ));

  test('describes a book with what is known', () {
    expect(details(series: 'S', number: 2.0).series, 'S, book 2');
    expect(details(series: 'S', number: 2.5).series, 'S, book 2.5');
    expect(details(series: 'S').series, 'S');
    expect(details(number: 2).series, isNull);
    final year = DateTime.utc(2020);
    expect(details(publisher: 'P', publishedAt: year).publisher, 'P, 2020');
    expect(details(publishedAt: year).publisher, '2020');
    expect(details().narrators, isNull);
    expect(details().description, isNull);
  });

  test('turns HTML into text', () {
    expect(
      plainText('<p>One <b>&amp;</b>\n two</p><p>Three<br/>four</p>'),
      'One & two\n\nThree\nfour',
    );
    expect(plainText('No markup'), 'No markup');
    expect(plainText('<p> </p>'), '');
  });
}

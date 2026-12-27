import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/library/views.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/chapter_view.dart';
import 'package:libroam/model/download_view.dart';

void main() {
  BookProgress? progress(
    Duration? time, {
    Duration? inFile,
    Duration? inLibrary,
    int track = 0,
    bool isFinished = false,
    int speed = 100,
  }) => bookView((
    isbn: '1',
    title: 'One',
    subtitle: null,
    authors: const [],
    narrators: const [],
    series: null,
    seriesNumber: null,
    coverUrl: null,
    color: null,
    duration: inLibrary,
    download: null,
    speed: speed,
    hasOwnSpeed: false,
    isArchived: false,
    progress: (
      position: (track: track, offset: Duration.zero),
      time: time,
      duration: inFile,
      listenedAt: DateTime.utc(2026),
      changedAt: DateTime.utc(2026),
      isFinished: isFinished,
      isSynced: false,
      isBeforeSync: false,
      movedAt: null,
      isFinishNew: false,
      wantsHidden: null,
    ),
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
    // At the speed of the book, but how much of it is done stays the same.
    expect(
      progress(const Duration(hours: 4), inFile: length, speed: 150),
      const BookProgress(percent: 40, text: '4 h left'),
    );
    // Also when the listener marked it without listening to the end.
    expect(progress(null, isFinished: true)?.text, 'Finished');
  });

  test('only says that a book was started if the place is not known', () {
    expect(progress(null, track: 3), const BookProgress(text: 'Started'));
    expect(progress(null), isNull);
  });

  test('numbers the chapters without a title', () {
    const minute = Duration(minutes: 1);
    final chapters = chapterViews([
      (duration: minute, chapterTitle: 'Prologue'),
      (duration: minute * 2, chapterTitle: null),
      (duration: minute, chapterTitle: 'The End'),
    ]);
    expect(chapters.map((c) => (c.title, c.start.inMinutes)), [
      ('Prologue', 0),
      ('Track 2', 1),
      ('The End', 3),
    ]);
    expect(chapterAt(chapters, Duration.zero), 0);
    expect(chapterAt(chapters, minute), 1);
    expect(chapterAt(chapters, const Duration(hours: 1)), 2);
    expect(chapterAt([], minute), isNull);
  });

  test('formats sizes like Android does', () {
    expect(formatSize(0), '0 B');
    expect(formatSize(335600000), '336 MB');
    expect(formatSize(999600000), '1.0 GB');
    expect(formatSize(1240000000), '1.2 GB');
    expect(formatSize(12400000000), '12 GB');
  });

  test('does not guess', () {
    expect(progress(const Duration(hours: 1))?.percent, isNull);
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
  ), const []);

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

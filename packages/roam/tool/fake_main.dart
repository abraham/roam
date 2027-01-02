// Runs the app with a made-up Libro.fm, to try it without an account:
//
//     flutter run -t tool/fake_main.dart
//
// It is an app of its own, named `Roam fake`, so the real one is left alone. It
// signs in by itself. To do that by hand, use any email and `password`. Books take
// about half a minute to download, and are three hours of beeps.
//
// To connect Hardcover, let its page open, and then act as if it was approved, with the
// `state` from the address of the page:
//
//     adb shell am start -a android.intent.action.VIEW -d \
//       "'dev.abraham.roam.fake:/hardcover?code=a&iss=https://api.hardcover.app&state=…'"
//
// --dart-define=BOOKS=1000  how many books there are
// --dart-define=BUSY=true   downloads and plays by itself, to measure while it does
import 'dart:async';

import 'package:roam/engine/run_engine.dart';
import 'package:roam/engine_client.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/start.dart';
import 'package:roam/ui/stores/app_store.dart';

import '../test/fake_libro_fm.dart';

const _bookCount = int.fromEnvironment('BOOKS', defaultValue: 50);
const _isBusy = bool.fromEnvironment('BUSY');

void main() {
  final store = start(
    startEngine: (onEvent) => EngineClient(onEvent, run: _runFakeEngine),
  );
  if (_isBusy) unawaited(_keepBusy(store));
}

void _runFakeEngine(EngineArguments arguments) => runEngineWith(
  arguments,
  adapter: _fakeLibroFm(),
  signIn: const SignIn('listener@example.com', FakeLibroFm.password),
  hardcoverId: 'fake',
);

FakeLibroFm _fakeLibroFm() {
  final now = DateTime.now();
  final libroFm =
      FakeLibroFm(
        bookCount: _bookCount,
        trackCount: 36,
        bytesPerSecond: 6000000,
        coverSize: 1120,
      )..bookmarkElsewhere(
        FakeLibroFm.isbn(1),
        '00000000-0000-4000-8000-000000000000',
        track: 6,
        seconds: 7,
        at: now.subtract(const Duration(days: 3)),
        note: 'From an app of Libro.fm',
      );
  // Hardcover doesn't know some of them, and others only by their title.
  for (var i = 1; i <= _bookCount; i++) {
    if (i % 5 == 4) continue;
    libroFm.addToCatalog(
      i,
      '${libroFm.books[i - 1]['title']}${i % 5 == 3 ? ': A Subtitle' : ''}',
      author: 'Author ${i % 7}',
      isbn: i.isOdd ? FakeLibroFm.isbn(i) : null,
      series: [if (i % 4 == 0) (i % 11, 'Series ${i % 11}', i / 4)],
    );
  }
  _addSeries(libroFm);
  _addAuthors(libroFm);
  // The first and the last one of a series each, and one that Hardcover doesn't know.
  for (var series = 0; series < 3; series++) {
    for (final number in [1000 + series * 10, 1005 + series * 10]) {
      libroFm.wish(
        number,
        'The Missing Book $number',
        author: 'Author ${series % 7}',
      );
    }
  }
  libroFm.wish(3000, 'Something Else', author: 'Somebody');
  // The listener finished some books, and archived half of those. They are in others, but
  // not in the first one.
  for (var i = 4; i <= _bookCount; i++) {
    if (i % 4 > 1) continue;
    libroFm.listenElsewhere(
      FakeLibroFm.isbn(i),
      at: now.subtract(Duration(days: i)),
      track: i % 36,
      finished: i % 4 == 0,
      hidden: i % 8 == 0,
    );
  }
  return libroFm;
}

/// The books that the listener doesn't have, of the series that they have one or two of.
void _addSeries(FakeLibroFm libroFm) {
  for (var series = 0; series < 11; series++) {
    final own = {
      for (var i = 4; i <= _bookCount; i += 4)
        if (i % 11 == series) i / 4,
    };
    for (final (index, position) in const [
      1.0,
      2.0,
      2.5,
      3.0,
      4.0,
      5.0,
      6.0,
    ].indexed) {
      if (own.contains(position)) continue;
      final number = 1000 + series * 10 + index;
      libroFm.addToCatalog(
        number,
        position == 2.5 ? 'A Short Story' : 'The Missing Book $number',
        author: 'Author ${series % 7}',
        isbn: position < 6 ? FakeLibroFm.isbn(number) : null,
        released: switch (position) {
          5 => '2031-03-02',
          6 => null,
          _ => '2020-06-15',
        },
        // Hardcover has paperbacks too.
        cover: position == 6
            ? null
            : 'https://covers.test/${position == 3 ? 'paperback/' : ''}$number.jpg',
        series: [(series, 'Series $series', position)],
      );
      // The store doesn't have the others.
      if (position == 1 || position == 5) {
        libroFm.addToStore(
          FakeLibroFm.isbn(number),
          'The Missing Book $number',
          author: 'Author ${series % 7}',
          canBuy: position == 1,
          canPreorder: position == 5,
        );
      }
    }
  }
}

/// The other books of the authors, in a series that the listener has nothing of, and alone.
void _addAuthors(FakeLibroFm libroFm) {
  for (var author = 0; author < 7; author++) {
    for (var i = 1; i <= 5; i++) {
      final number = 2000 + author * 10 + i;
      libroFm.addToCatalog(
        number,
        'Another Book $number',
        author: 'Author $author',
        isbn: FakeLibroFm.isbn(number),
        cover: 'https://covers.test/$number.jpg',
        series: [if (i < 4) (100 + author, 'Unknown Series $author', i * 1.0)],
      );
    }
  }
}

/// Plays one book, and downloads others for as long as there are any.
Future<void> _keepBusy(AppStore store) async {
  final library = store.library;
  while (library.state.value is! Success<List<String>, EngineFailed>) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  // From the end, where nobody looks.
  final isbns = (library.state.value as Success<List<String>, EngineFailed>)
      .data
      .reversed
      .take(20)
      .toList();
  BookView first() => library.book(isbns.first).value;
  library.download(isbns.first);
  while (first().download is! Downloaded) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  store.play(isbns.first);
  isbns.skip(1).forEach(library.download);
}

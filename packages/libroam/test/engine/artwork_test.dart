import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart';
import 'package:libroam/engine/artwork/artwork.dart';
import 'package:libroam/engine/artwork/cover_color.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/model/messages.dart';
import 'package:librofm/librofm.dart';

import '../fake_libro_fm.dart';

void main() {
  late Directory folder;
  late FakeLibroFm libroFm;
  late AppDatabase database;
  late Map<String, String> paths;
  late List<String> colored;

  Future<void> until(bool Function() isDone) async {
    final watch = Stopwatch()..start();
    while (!isDone()) {
      if (watch.elapsed > const Duration(seconds: 20)) fail('Took too long');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  String url(int number) => 'https://covers.test/$number.jpg';

  setUp(() {
    folder = Directory.systemTemp.createTempSync();
    libroFm = FakeLibroFm();
    database = AppDatabase.inMemory()
      ..writeLibrary([
        for (var i = 1; i <= 100; i++)
          Book(isbn: '$i', title: '$i', coverUrl: Uri.parse(url(i))),
      ], DateTime.now());
    paths = {};
    colored = [];
  });
  tearDown(() async {
    // What was started last can still be busy with colors.
    await until(() => colored.length >= paths.length);
    database.close();
    folder.deleteSync(recursive: true);
  });

  Artwork start({int maxBytes = 1 << 20}) => Artwork(
    (event) => paths[(event as CoverReady).url] = event.path,
    database: database,
    dio: Dio()..httpClientAdapter = libroFm,
    cache: Directory('${folder.path}/cache'),
    kept: Directory('${folder.path}/kept'),
    onColor: colored.add,
    maxBytes: maxBytes,
  );

  test('downloads a cover once, and finds its color', () async {
    final artwork = start()..want(WantCovers([url(1)]));
    await until(() => colored.isNotEmpty);
    expect(colored, ['1']);
    expect(database.readBook('1')?.color, isNotNull);

    paths.clear();
    artwork.want(WantCovers([url(1)]));
    expect(File(paths[url(1)]!).existsSync(), isTrue);
    expect(libroFm.requests, hasLength(1));
    // Nothing else sends the token anywhere.
    expect(libroFm.requests.single.headers, isNot(contains('Authorization')));
  });

  test(
    'loads the most urgent ones, and forgets those that waited longest',
    () async {
      start().want(WantCovers([for (var i = 1; i <= 100; i++) url(i)]));
      await until(() => paths.length == 60);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(paths.keys.toSet(), {for (var i = 1; i <= 60; i++) url(i)});
    },
  );

  test('deletes the ones that were used the longest ago, except for '
      'downloaded books', () async {
    database
      ..queueDownload('1', DateTime.now())
      ..finishDownload('1', file: '1.m4b', bytes: 1, tracks: []);
    final artwork = start();
    for (final number in [1, 2, 3, 4]) {
      artwork.want(WantCovers([url(number)]));
      await until(() => paths.containsKey(url(number)));
    }
    final size = File(paths[url(2)]!).lengthSync();
    // Shown again, so the third is the oldest now.
    artwork.want(WantCovers([], used: [url(2)]));

    // A restart, with space for about two.
    await start(maxBytes: size * 5 ~/ 2).open();
    bool exists(int number) => File(paths[url(number)]!).existsSync();
    expect([1, 2, 3, 4].where(exists), [1, 2, 4]);
  });

  test('keeps a cover for as long as the book is downloaded', () async {
    final artwork = start()..want(WantCovers([url(1)]));
    await until(() => paths.isNotEmpty);
    expect(paths[url(1)], contains('/cache/'));

    artwork.keep(url(1));
    expect(paths[url(1)], contains('/kept/'));
    expect(File(paths[url(1)]!).existsSync(), isTrue);

    artwork.release(url(1));
    expect(paths[url(1)], contains('/cache/'));
    expect(File(paths[url(1)]!).existsSync(), isTrue);
    expect(libroFm.requests, hasLength(1));
  });

  group('the color', () {
    int colorOf(int red, int green, int blue) => coverColor(
      encodePng(Image(width: 8, height: 8)..clear(ColorRgb8(red, green, blue))),
    );

    (int, int, int) parts(int color) =>
        (color >> 16 & 0xFF, color >> 8 & 0xFF, color & 0xFF);

    test('is dark, and still the same hue', () {
      final (red, green, blue) = parts(colorOf(255, 40, 40));
      expect(red, greaterThan(green));
      expect(green, blue);
      expect(red, lessThan(90));
    });

    test('of white and black is a dark gray', () {
      expect(colorOf(255, 255, 255), 0xFF333333);
      expect(colorOf(0, 0, 0), 0xFF333333);
    });

    test('of something that is not an image is neutral', () {
      expect(coverColor(Uint8List.fromList([1, 2, 3])), 0xFF2A2A2E);
    });
  });
}

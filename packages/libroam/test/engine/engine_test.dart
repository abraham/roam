import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/engine.dart';
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';

import '../fake_libro_fm.dart';

final class _MemoryTokens implements TokenStore {
  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String token) async => this.token = token;

  @override
  Future<void> delete() async => token = null;
}

/// The app on one device, which can be stopped and started again.
final class _Device {
  _Device(this.folder);

  final Directory folder;
  final libroFm = FakeLibroFm();
  final tokens = _MemoryTokens();
  final events = <EngineEvent>[];
  final _changes = StreamController<void>.broadcast();

  late AppDatabase database;
  late Engine engine;
  var _jobs = 0;

  void start() {
    events.clear();
    database = AppDatabase.open('${folder.path}/libroam.db');
    Dio dio() => Dio()..httpClientAdapter = libroFm;
    engine = Engine(
      (event) {
        events.add(event);
        _changes.add(null);
      },
      database: database,
      tokens: tokens,
      dio: dio(),
      fileDio: dio(),
      folder: Directory('${folder.path}/books'),
    )..start();
    engine.handle(const OpenLibrary(1));
  }

  void restart() {
    database.close();
    start();
  }

  /// Waits for an event from now on, or since [since].
  Future<T> next<T extends EngineEvent>({
    bool Function(T)? where,
    int? since,
  }) async {
    final from = since ?? events.length;
    while (true) {
      for (final event in events.skip(from).whereType<T>()) {
        if (where?.call(event) ?? true) return event;
      }
      await _changes.stream.first.timeout(const Duration(seconds: 10));
    }
  }

  Future<void> signIn() async {
    final ended = next<RefreshEnded>();
    engine.handle(const SignIn('a@b.test', FakeLibroFm.password));
    expect((await ended).problem, isNull);
  }

  int startJob() {
    engine.handle(DownloadJobStarted(++_jobs));
    return _jobs;
  }

  Future<DownloadJobEnded> runJob() {
    final ended = next<DownloadJobEnded>();
    startJob();
    return ended;
  }

  Future<void> download(String isbn) async {
    engine.handle(DownloadBook(isbn));
    expect((await runJob()).retry, isFalse);
    expect(book(isbn).download, isA<Downloaded>());
  }

  /// The library as the UI would show it.
  List<BookView> get books {
    final from = events.length;
    engine.handle(const OpenLibrary(1));
    return events.skip(from).whereType<LibraryLoaded>().single.books;
  }

  BookView book(String isbn) => books.singleWhere((book) => book.isbn == isbn);

  AccountState get account => events.whereType<AccountChanged>().last.account;

  Duration startOf(String isbn) {
    engine.handle(PlayBook(isbn));
    return events.whereType<PlaybackReady>().last.item.start;
  }

  void listen(String isbn, Duration position) => engine.handle(
    SavePosition(
      isbn,
      position: position,
      fileDuration: null,
      time: DateTime.now(),
    ),
  );
}

void main() {
  late _Device device;
  final isbn = FakeLibroFm.isbn(1);
  final otherIsbn = FakeLibroFm.isbn(2);

  setUp(() {
    device = _Device(Directory.systemTemp.createTempSync())..start();
  });
  tearDown(() {
    device.database.close();
    device.folder.deleteSync(recursive: true);
  });

  group('account:', () {
    test('there is none at first', () {
      expect(device.account, isA<NoAccount>());
      expect(device.libroFm.requests, isEmpty);
    });

    test('signing in loads the library, which is there without a network after '
        'a restart', () async {
      await device.signIn();
      expect(device.books.map((book) => book.title), [
        'Book 1',
        'Book 2',
        'Book 3',
      ]);

      device.libroFm.isReachable = false;
      device.restart();
      expect(device.account, isA<HasAccount>());
      expect(device.books, hasLength(3));
      final refresh = await device.next<RefreshEnded>(since: 0);
      expect(refresh.problem, LoadProblem.unreachable);
      expect(device.tokens.token, isNotNull);
    });

    test('says why signing in failed', () async {
      device.engine.handle(const SignIn('a@b.test', 'wrong'));
      expect(
        (await device.next<SignInFailed>()).problem,
        SignInProblem.wrongCredentials,
      );
      device.libroFm.isReachable = false;
      device.engine.handle(const SignIn('a@b.test', FakeLibroFm.password));
      expect(
        (await device.next<SignInFailed>()).problem,
        SignInProblem.unreachable,
      );
      expect(device.account, isA<NoAccount>());
    });

    test('a rejected login keeps the books, and only their owner can sign in '
        'again', () async {
      await device.signIn();
      device.libroFm.revokeTokens();
      device.engine.handle(const RefreshLibrary());
      expect(
        (await device.next<RefreshEnded>()).problem,
        LoadProblem.signedOut,
      );
      expect((device.account as HasAccount).isSignedIn, isFalse);
      expect(device.tokens.token, isNull);
      expect(device.books, hasLength(3));

      device.libroFm.accountId = 2;
      device.engine.handle(const SignIn('c@d.test', FakeLibroFm.password));
      expect(
        (await device.next<SignInFailed>()).problem,
        SignInProblem.otherAccount,
      );
      expect(device.libroFm.requestsTo('/oauth/revoke'), hasLength(1));
      expect(device.tokens.token, isNull);

      device.libroFm.accountId = 1;
      await device.signIn();
      expect((device.account as HasAccount).isSignedIn, isTrue);
    });
  });

  group('library:', () {
    test('only downloaded books stay when they are removed', () async {
      await device.signIn();
      await device.download(isbn);
      device.libroFm.books.clear();
      device.engine.handle(const RefreshLibrary());
      await device.next<LibraryLoaded>();
      expect(device.books.single.isbn, isbn);
    });

    test('is not sent again when nothing changed', () async {
      await device.signIn();
      final before = device.events.length;
      device.engine.handle(const RefreshLibrary());
      await device.next<RefreshEnded>();
      expect(device.events.skip(before).whereType<LibraryLoaded>(), isEmpty);
    });
  });

  group('downloads:', () {
    late File file;
    setUp(() async {
      file = File('${device.folder.path}/books/$isbn.m4b');
      await device.signIn();
    });

    test('ask for a job, and then download everything that waits', () async {
      device.engine
        ..handle(DownloadBook(isbn))
        ..handle(DownloadBook(otherIsbn));
      expect(device.events.whereType<DownloadJobNeeded>(), isNotEmpty);
      expect(device.book(isbn).download, isA<DownloadWaiting>());
      expect(device.libroFm.requestsTo('/api/v10/download-manifest'), isEmpty);

      expect((await device.runJob()).retry, isFalse);
      expect(device.book(isbn).download, isA<Downloaded>());
      expect(device.book(otherIsbn).download, isA<Downloaded>());
      expect(file.readAsBytesSync(), device.libroFm.audio);
      expect(device.events.whereType<DownloadJobProgress>().last.percent, 100);
    });

    test('do not send the token to the server of the files', () async {
      await device.download(isbn);
      final request = device.libroFm.requests.singleWhere(
        (request) => request.uri.host == 'files.test',
      );
      expect(
        request.headers.keys.map((name) => name.toLowerCase()),
        isNot(contains('authorization')),
      );
    });

    test('continue in a later job, also after a restart', () async {
      device.libroFm.loseConnectionAfter = 1000000;
      device.engine.handle(DownloadBook(isbn));
      expect((await device.runJob()).retry, isTrue);
      expect(device.book(isbn).download, isA<DownloadWaiting>());
      expect(file.existsSync(), isFalse);

      device.restart();
      expect(device.events.whereType<DownloadJobNeeded>(), hasLength(1));
      expect((await device.runJob()).retry, isFalse);
      expect(device.libroFm.requests.last.headers['range'], 'bytes=1000000-');
      expect(file.readAsBytesSync(), device.libroFm.audio);
    });

    test('get a new link when the first is too old', () async {
      device.libroFm.isNextLinkExpired = true;
      await device.download(isbn);
      expect(
        device.libroFm.requestsTo('/api/v10/download-manifest'),
        hasLength(2),
      );
      expect(file.readAsBytesSync(), device.libroFm.audio);
    });

    test('wait when Android stops the job', () async {
      device.engine.handle(DownloadBook(isbn));
      final ended = device.next<DownloadJobEnded>();
      final job = device.startJob();
      await device.next<DownloadJobProgress>(where: (e) => e.percent > 0);
      device.engine.handle(DownloadJobStopped(job));
      expect((await ended).retry, isTrue);
      expect(device.book(isbn).download, isA<DownloadWaiting>());
      expect(file.existsSync(), isFalse);

      expect((await device.runJob()).retry, isFalse);
      expect(file.readAsBytesSync(), device.libroFm.audio);
    });

    test('can be tried again after they failed', () async {
      device.libroFm.hasM4b = false;
      device.engine.handle(DownloadBook(isbn));
      expect((await device.runJob()).retry, isFalse);
      expect(
        device.book(isbn).download,
        const DownloadFailed(DownloadProblem.noM4b),
      );
      device.libroFm.hasM4b = true;
      await device.download(isbn);
    });

    test('need a login', () async {
      device.libroFm.revokeTokens();
      device.engine.handle(DownloadBook(isbn));
      expect((await device.runJob()).retry, isFalse);
      expect(
        device.book(isbn).download,
        const DownloadFailed(DownloadProblem.signedOut),
      );
      expect((device.account as HasAccount).isSignedIn, isFalse);

      // They continue by themselves after signing in again.
      await device.signIn();
      expect(device.book(isbn).download, isA<DownloadWaiting>());
      expect((await device.runJob()).retry, isFalse);
      expect(device.book(isbn).download, isA<Downloaded>());
    });
  });

  group('playing:', () {
    setUp(() async {
      await device.signIn();
      await device.download(isbn);
    });

    test('starts at the beginning, and where the listener was after a restart '
        'without a network', () async {
      expect(device.startOf(isbn), Duration.zero);

      // In the second track.
      const position = Duration(minutes: 7, seconds: 3, milliseconds: 21);
      device.listen(isbn, position);
      expect(device.database.readPosition(isbn), (
        track: 1,
        offset: const Duration(minutes: 2, seconds: 3, milliseconds: 21),
      ));

      device.libroFm.isReachable = false;
      device.restart();
      expect(device.startOf(isbn), position);
    });

    test('a book whose file is gone can be downloaded again, and keeps its '
        'position', () async {
      const position = Duration(minutes: 1);
      device.listen(isbn, position);
      File('${device.folder.path}/books/$isbn.m4b').deleteSync();
      device.engine.handle(PlayBook(isbn));
      expect(device.events.whereType<PlaybackReady>(), isEmpty);
      expect(device.book(isbn).download, isA<NotDownloaded>());

      await device.download(isbn);
      expect(device.startOf(isbn), position);
    });
  });
}

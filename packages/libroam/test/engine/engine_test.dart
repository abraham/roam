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
import 'package:sqlite3/sqlite3.dart' show sqlite3;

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

/// Runs an engine like `runEngine` does, until its process ends.
final class _Process {
  _Process(Engine Function() start, void Function() onEnd) : _onEnd = onEnd {
    _zone = runZonedGuarded(() {
      _engine = start()..start();
      return Zone.current;
    }, _handle)!;
  }

  final void Function() _onEnd;
  late final Zone _zone;
  late final Engine _engine;
  var _hasEnded = false;

  void handle(Command command) => _zone.run(() => _engine.handle(command));

  /// What it was doing at that moment never gets done.
  void end() {
    _hasEnded = true;
    _onEnd();
  }

  void _handle(Object error, StackTrace stack) {
    if (!_hasEnded) Zone.root.handleUncaughtError(error, stack);
  }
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
  late _Process engine;
  var _jobs = 0;

  void start() {
    events.clear();
    database = AppDatabase.open('${folder.path}/libroam.db');
    Dio dio() => Dio()..httpClientAdapter = libroFm;
    engine = _Process(
      () => Engine(
        (event) {
          events.add(event);
          _changes.add(null);
        },
        database: database,
        tokens: tokens,
        dio: dio(),
        fileDio: dio(),
        folder: Directory('${folder.path}/books'),
        coverCache: Directory('${folder.path}/cache'),
      ),
      database.close,
    );
    engine.handle(const OpenLibrary(1));
  }

  void restart() {
    engine.end();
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

  List<String> get audioFiles => [
    for (final file in Directory('${folder.path}/books').listSync())
      if (file is File) file.uri.pathSegments.last,
  ];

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
    device.engine.end();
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

  group('signing out', () {
    test('works without a network, and keeps everything else', () async {
      await device.signIn();
      await device.download(isbn);
      device.listen(isbn, const Duration(minutes: 7));
      device.libroFm.isReachable = false;
      device.engine.handle(const SignOut());
      await device.next<AccountChanged>();
      expect((device.account as HasAccount).isSignedIn, isFalse);
      await pumpEventQueue();
      expect(device.tokens.token, isNull);
      expect(device.books, hasLength(3));

      device.restart();
      expect(device.startOf(isbn), const Duration(minutes: 7));
      // Listening goes on as usual.
      device.listen(isbn, const Duration(minutes: 8));
      expect(device.startOf(isbn), const Duration(minutes: 8));
    });

    test('revokes the token', () async {
      await device.signIn();
      device.engine.handle(const SignOut());
      await device.next<AccountChanged>();
      await pumpEventQueue();
      expect(device.libroFm.requestsTo('/oauth/revoke'), hasLength(1));
    });

    test('during a refresh does not hold up the next login', () async {
      await device.signIn();
      device.engine
        ..handle(const RefreshLibrary())
        ..handle(const SignOut());
      expect(
        (await device.next<RefreshEnded>()).problem,
        LoadProblem.signedOut,
      );
      await device.signIn();
      expect((device.account as HasAccount).isSignedIn, isTrue);
    });
  });

  test(
    'removing the account leaves nothing, and lets someone else in',
    () async {
      await device.signIn();
      await device.download(isbn);
      device.listen(isbn, const Duration(minutes: 7));
      device.engine
        ..handle(WantCovers([device.book(otherIsbn).coverUrl!]))
        // Still running when the account is gone.
        ..handle(DownloadBook(otherIsbn));
      unawaited(device.runJob());
      await device.next<DownloadJobProgress>(where: (e) => e.percent > 0);

      device.engine
        ..handle(const RefreshLibrary())
        ..handle(const RemoveAccount());
      await device.next<AccountChanged>(where: (e) => e.account is NoAccount);
      expect(device.books, isEmpty);
      bool exists(String name) =>
          Directory('${device.folder.path}/$name').existsSync();
      while (exists('books') || exists('cache')) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(device.tokens.token, isNull);
      expect(device.account, isA<NoAccount>());

      device.libroFm.accountId = 2;
      await device.signIn();
      expect(device.books, hasLength(3));
      expect(device.book(isbn).download, isA<NotDownloaded>());
      expect(device.book(isbn).progress, isNull);
    },
  );

  test(
    'removing the account also ends a sign-in that is still running',
    () async {
      await device.signIn();
      device.engine.handle(const SignOut());
      await device.next<AccountChanged>();
      await pumpEventQueue();
      for (final steps in [0, 1, 2, 3, 5, 8, 13]) {
        device.engine.handle(const SignIn('a@b.test', FakeLibroFm.password));
        await pumpEventQueue(times: steps);
        device.engine.handle(const RemoveAccount());
        await pumpEventQueue(times: 200);
        expect(device.account, isA<NoAccount>(), reason: 'after $steps');
        expect(device.tokens.token, isNull, reason: 'after $steps');
        expect(device.database.readAccount(), isNull, reason: 'after $steps');
        expect(device.books, isEmpty, reason: 'after $steps');
      }
      // And the next one isn't held up.
      await device.signIn();
      expect(device.books, hasLength(3));
    },
  );

  test('a refresh ends even if nothing can be saved', () async {
    await device.signIn();
    sqlite3.open('${device.folder.path}/libroam.db')
      ..execute('DROP TABLE refreshes')
      ..close();
    device.engine.handle(const RefreshLibrary());
    expect((await device.next<RefreshEnded>()).problem, LoadProblem.failed);
  });

  group('library:', () {
    test('is asked for again only if that was a while ago', () async {
      await device.signIn();
      int count() => device.libroFm.requestsTo('/api/v12/library').length;
      final before = count();
      device.engine.handle(const RefreshLibrary(onlyIfStale: true));
      await pumpEventQueue();
      expect(count(), before);

      // It failed since, so what is shown can be old.
      device.libroFm.isReachable = false;
      device.engine.handle(const RefreshLibrary());
      final failed = await device.next<RefreshEnded>();
      expect(failed.problem, LoadProblem.unreachable);
      expect(failed.updatedAt, isNotNull);
      device.libroFm.isReachable = true;
      device.engine.handle(const RefreshLibrary(onlyIfStale: true));
      expect((await device.next<RefreshEnded>()).problem, isNull);
    });

    test('says how far the listener is, and what to continue with', () async {
      await device.signIn();
      await device.download(isbn);
      await device.download(otherIsbn);
      LibraryLoaded loaded() {
        device.engine.handle(const OpenLibrary(1));
        return device.events.last as LibraryLoaded;
      }

      expect(loaded().lastPlayed, isNull);
      device
        ..listen(isbn, const Duration(minutes: 5))
        ..listen(otherIsbn, const Duration(minutes: 5));
      expect(device.book(isbn).progress?.text, '10 min left');
      expect(loaded().lastPlayed, otherIsbn);
      // The end of a book is nothing to continue with.
      device.listen(otherIsbn, const Duration(minutes: 15));
      expect(device.book(otherIsbn).progress?.isFinished, isTrue);
      expect(loaded().lastPlayed, isNull);

      // Neither is one without audio, which the UI has to hear about.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      device.listen(isbn, const Duration(minutes: 6));
      expect(loaded().lastPlayed, isbn);
      device.engine.handle(RemoveDownload(isbn));
      expect(device.events.whereType<LibraryLoaded>().last.lastPlayed, isNull);
    });

    test('has the details of a book', () async {
      await device.signIn();
      device.engine.handle(OpenBook(isbn));
      final details = (device.events.last as BookOpened).details;
      expect(details.isbn, isbn);
      expect(details.narrators, 'Narrator 1');
      expect(details.series, isNull);
      expect(details.length, '15 min');
      expect(details.description, startsWith('The first paragraph'));
    });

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

    test('stop without a login, and continue with one', () async {
      device.libroFm.loseConnectionAfter = 1000000;
      device.engine.handle(DownloadBook(isbn));
      await device.runJob();
      device.engine.handle(const SignOut());
      await device.next<LibraryLoaded>();
      expect(
        device.book(isbn).download,
        const DownloadFailed(DownloadProblem.signedOut),
      );
      // The same for one that is asked for now, without bothering Android.
      final before = device.events.length;
      device.engine.handle(DownloadBook(otherIsbn));
      expect(
        device.book(otherIsbn).download,
        const DownloadFailed(DownloadProblem.signedOut),
      );
      expect(
        device.events.skip(before).whereType<DownloadJobNeeded>(),
        isEmpty,
      );

      await device.signIn();
      expect(device.book(isbn).download, isA<DownloadWaiting>());
      expect((await device.runJob()).retry, isFalse);
      expect(device.book(isbn).download, isA<Downloaded>());
      expect(device.book(otherIsbn).download, isA<Downloaded>());
      expect(
        device.libroFm.requests.map((request) => request.headers['range']),
        contains('bytes=1000000-'),
      );
    });

    test('find out that the login is not accepted anymore', () async {
      device.libroFm.revokeTokens();
      device.engine.handle(DownloadBook(isbn));
      expect((await device.runJob()).retry, isFalse);
      expect(
        device.book(isbn).download,
        const DownloadFailed(DownloadProblem.signedOut),
      );
      expect((device.account as HasAccount).isSignedIn, isFalse);
    });

    test('can be cancelled, without stopping the next one', () async {
      device.engine
        ..handle(DownloadBook(isbn))
        ..handle(DownloadBook(otherIsbn));
      final ended = device.runJob();
      await device.next<DownloadJobProgress>(where: (e) => e.percent > 0);
      device.engine.handle(RemoveDownload(isbn));
      expect(device.book(isbn).download, isA<NotDownloaded>());
      expect((await ended).retry, isFalse);
      expect(device.book(isbn).download, isA<NotDownloaded>());
      expect(device.book(otherIsbn).download, isA<Downloaded>());
      expect(device.audioFiles, ['$otherIsbn.m4b']);
    });

    test('can be removed, and the position stays', () async {
      await device.download(isbn);
      const position = Duration(minutes: 7);
      device
        ..listen(isbn, position)
        ..engine.handle(RemoveDownload(isbn));
      expect(device.audioFiles, isEmpty);
      final book = device.book(isbn);
      expect(book.download, isA<NotDownloaded>());
      expect(book.progress?.text, '8 min left');

      await device.download(isbn);
      expect(device.startOf(isbn), position);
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

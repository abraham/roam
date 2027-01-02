import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roam/engine/accounts/accounts.dart';
import 'package:roam/engine/catalog/connection.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/engine.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/bookmark_view.dart';
import 'package:roam/model/catalog_book.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/model/store_link.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../fake_libro_fm.dart';
import 'stored.dart';

final class _MemoryTokens implements TokenStore {
  String? token;

  @override
  Future<String?> read() async => token;

  @override
  Future<void> write(String token) async => this.token = token;

  @override
  Future<void> delete() async => token = null;
}

/// The time on a device, which stands still until [pass]. The timers of its engine
/// follow it, but files, the database, and requests take as long as they really do.
final class _Time {
  final _fake = FakeAsync();
  late final Clock clock = _fake.getClock(DateTime(2026, 7, 1, 12));

  /// Runs the timers that are due by then.
  void pass(Duration duration) => _fake.elapse(duration);

  Timer _timer(Duration duration, void Function() run) =>
      _fake.run((_) => Timer(duration, run));

  Timer _periodicTimer(Duration duration, void Function(Timer) run) =>
      _fake.run((_) => Timer.periodic(duration, run));
}

/// Runs an engine like `runEngine` does, until its process ends.
final class _Process {
  _Process(Engine Function() start, _Time time, void Function() onEnd)
    : _onEnd = onEnd {
    _zone = withClock(
      time.clock,
      () => runZonedGuarded(
        () {
          _engine = start()..start();
          return Zone.current;
        },
        _handle,
        zoneSpecification: ZoneSpecification(
          createTimer: (_, parent, zone, duration, run) {
            void unlessEnded() => _hasEnded ? null : run();
            // Only waits for its turn, not for time to pass.
            return duration == Duration.zero
                ? parent.createTimer(zone, duration, unlessEnded)
                : time._timer(duration, unlessEnded);
          },
          createPeriodicTimer: (_, _, _, duration, run) => time._periodicTimer(
            duration,
            (timer) => _hasEnded ? timer.cancel() : run(timer),
          ),
        ),
      ),
    )!;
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
  final hardcoverTokens = _MemoryTokens();
  final hardcoverSignIn = _MemoryTokens();
  var hardcoverId = 'roam';
  final _time = _Time();
  final events = <EngineEvent>[];
  final _changes = StreamController<void>.broadcast();

  int? freeSpace = 64 * 1000 * 1000 * 1000;

  late AppDatabase database;
  late _Process engine;
  var _jobs = 0;

  void start() {
    events.clear();
    database = AppDatabase.open('${folder.path}/roam.db');
    Dio dio() => Dio()..httpClientAdapter = libroFm;
    engine = _Process(
      () => Engine(
        (event) {
          events.add(event);
          _changes.add(null);
        },
        database: database,
        tokens: tokens,
        hardcoverId: hardcoverId,
        hardcoverTokens: hardcoverTokens,
        hardcoverSignIn: hardcoverSignIn,
        dio: dio(),
        fileDio: dio(),
        folder: Directory('${folder.path}/books'),
        coverCache: Directory('${folder.path}/cache'),
        freeSpace: () async => freeSpace,
      ),
      _time,
      database.close,
    );
    engine.handle(const OpenLibrary(1));
  }

  void restart() {
    engine.end();
    start();
  }

  /// The time on this device.
  DateTime get now => _time.clock.now();

  DateTime ago(Duration duration) => now.subtract(duration);

  void pass(Duration duration) => _time.pass(duration);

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

  /// The book that the UI offers to continue with.
  String? get offered => events
      .map(
        (event) => switch (event) {
          LibraryLoaded(:final lastPlayed) => (lastPlayed,),
          LibraryChanged(:final lastPlayed) => (lastPlayed,),
          _ => null,
        },
      )
      .nonNulls
      .last
      .$1;

  BookView book(String isbn) => books.singleWhere((book) => book.isbn == isbn);

  List<String> get audioFiles => [
    for (final file in Directory('${folder.path}/books').listSync())
      if (file is File) file.uri.pathSegments.last,
  ];

  AccountState get account => events.whereType<AccountChanged>().last.account;

  Future<PlaybackItem> play(String isbn, {Duration? from}) async {
    final ready = next<PlaybackReady>();
    engine.handle(PlayBook(isbn, from: from));
    return (await ready).item;
  }

  Future<Duration> startOf(String isbn) async => (await play(isbn)).start;

  void listen(
    String isbn,
    Duration position, {
    bool isPlaying = false,
    Duration? fileDuration = const Duration(minutes: 15),
    DateTime? time,
  }) => engine.handle(
    SavePosition(
      isbn,
      position: position,
      fileDuration: fileDuration,
      time: time ?? now,
      isPlaying: isPlaying,
    ),
  );

  Future<void> refresh() async {
    final ended = next<RefreshEnded>();
    engine.handle(const RefreshLibrary());
    expect((await ended).problem, isNull);
  }

  List<BookmarkView> bookmarks(String isbn) {
    engine.handle(OpenBookmarks(isbn));
    return (events.last as BookmarksLoaded).bookmarks;
  }

  /// The position in Libro.fm.
  (Object?, Object?) remote(String isbn) {
    final state = libroFm.states[isbn];
    return (state?['track_index'], state?['track_seconds']);
  }

  /// Lets Libro.fm hear about what the listener did, and waits until [condition] is
  /// true.
  Future<void> untilSent(bool Function() condition) {
    pass(const Duration(seconds: 2));
    return until(condition);
  }

  /// Waits until [condition] is true, since no event says so.
  Future<void> until(bool Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!condition()) {
      expect(DateTime.now().isBefore(deadline), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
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

  group('Hardcover', () {
    /// Starts a sign-in, and returns what the browser comes back with if [answer] is
    /// what the listener chose there.
    Future<String> open([
      Map<String, String> answer = const {'code': 'good'},
    ]) async {
      final ready = device.next<CatalogSignInReady>();
      device.engine.handle(const ConnectCatalog());
      final page = Uri.parse((await ready).url);
      return '${Uri.parse(page.queryParameters['redirect_uri']!).replace(queryParameters: {...answer, 'state': page.queryParameters['state'], 'iss': 'https://api.hardcover.app'})}';
    }

    Future<ConnectProblem> failure(String redirect) async {
      final failed = device.next<CatalogConnectFailed>();
      device.engine.handle(FinishCatalogSignIn(redirect));
      return (await failed).problem;
    }

    Future<void> connect() async {
      final redirect = await open();
      final changed = device.next<CatalogChanged>();
      device.engine.handle(FinishCatalogSignIn(redirect));
      expect((await changed).state, CatalogState.connected);
    }

    Future<CatalogState> stateAtStart() async {
      device.restart();
      return (await device.next<CatalogChanged>(since: 0)).state;
    }

    test('is connected in the browser, also if the app is stopped then, and '
        'stays connected', () async {
      expect(await stateAtStart(), CatalogState.disconnected);
      final redirect = await open();
      expect(redirect, startsWith('dev.abraham.roam:/hardcover?'));
      device
        ..restart()
        ..engine.handle(FinishCatalogSignIn(redirect));
      await device.next<CatalogChanged>(
        since: 0,
        where: (event) => event.state == CatalogState.connected,
      );
      expect(device.libroFm.connected, hasLength(1));
      // It can't be used again.
      expect(device.hardcoverSignIn.token, isNull);
      expect(await stateAtStart(), CatalogState.connected);
    });

    test('ignores what other apps open, and still waits', () async {
      const other = 'dev.abraham.roam:/hardcover?code=evil&state=guess';
      expect(await failure(other), ConnectProblem.cancelled);
      final redirect = await open();
      for (final other in [other, 'dev.abraham.roam:/hardcover', '::']) {
        expect(await failure(other), ConnectProblem.cancelled);
      }
      expect(device.libroFm.requests, isEmpty);
      device.engine.handle(FinishCatalogSignIn(redirect));
      expect(
        (await device.next<CatalogChanged>()).state,
        CatalogState.connected,
      );
    });

    test('says why it is not connected', () async {
      expect(
        await failure(await open({'error': 'access_denied'})),
        ConnectProblem.cancelled,
      );
      expect(
        await failure(await open({'error': 'invalid_scope'})),
        ConnectProblem.failed,
      );
      device.libroFm.hardcoverError = 'invalid_client';
      expect(await failure(await open()), ConnectProblem.failed);
      device.libroFm.isReachable = false;
      expect(await failure(await open()), ConnectProblem.unreachable);
      expect(device.hardcoverTokens.token, isNull);
      expect(device.hardcoverSignIn.token, isNull);
    });

    test('is disconnected without a network too', () async {
      await connect();
      device.libroFm.isReachable = false;
      device.engine.handle(const DisconnectCatalog());
      expect(
        (await device.next<CatalogChanged>()).state,
        CatalogState.disconnected,
      );
      expect(device.hardcoverTokens.token, isNull);

      await pumpEventQueue();
      device.libroFm.isReachable = true;
      await connect();
      expect(device.libroFm.connected, hasLength(2));
      device.engine.handle(const DisconnectCatalog());
      // Hardcover hears about this one.
      await device.until(() => device.libroFm.connected.length == 1);
      expect(await stateAtStart(), CatalogState.disconnected);
    });

    test('stays disconnected when a sign-in ends after that', () async {
      for (var steps = 0; steps < 30; steps++) {
        final redirect = await open();
        device.engine.handle(FinishCatalogSignIn(redirect));
        await pumpEventQueue(times: steps);
        device.engine.handle(const DisconnectCatalog());
        await pumpEventQueue(times: 200);
        expect(device.hardcoverTokens.token, isNull, reason: 'after $steps');
        expect(
          device.events.whereType<CatalogChanged>().last.state,
          CatalogState.disconnected,
          reason: 'after $steps',
        );
        expect(device.libroFm.connected, isEmpty, reason: 'after $steps');
      }
    });

    test('goes away with the account of Libro.fm, but not its login', () async {
      await device.signIn();
      await connect();
      device.engine.handle(const SignOut());
      await device.next<AccountChanged>();
      expect(device.hardcoverTokens.token, isNotNull);
      device.engine.handle(const RemoveAccount());
      await device.next<CatalogChanged>();
      expect(device.hardcoverTokens.token, isNull);
    });

    CatalogCounted counted() => device.events.whereType<CatalogCounted>().last;

    Future<void> untilCounted() => device.until(
      () =>
          device.events.whereType<CatalogCounted>().lastOrNull?.isRunning ==
          false,
    );

    /// The ID at Hardcover of each book.
    Map<String, int?> matches() => {
      for (final MapEntry(key: isbn, value: match)
          in device.database.readMatches().entries)
        isbn: match.bookId,
    };

    /// Hardcover has something new to do.
    void buyBook(int number) => device.libroFm.books.add({
      ...device.libroFm.books.first,
      'isbn': 9780000000000 + number,
      'title': 'Book $number',
    });

    test('finds the books by ISBN, title, and searching, once', () async {
      final libroFm = device.libroFm;
      libroFm
        ..addToCatalog(
          11,
          'Another Title',
          author: 'Author 1',
          isbn: isbn,
          series: const [(4, 'A Series', 1.5), (5, 'Another', null)],
        )
        ..addToCatalog(12, 'Book 2', author: 'Someone Else')
        ..addToCatalog(22, 'Book 2', author: 'Author 2')
        ..addToCatalog(13, 'Book 3: A Subtitle', author: 'Author 3');
      await device.signIn();
      expect(libroFm.catalogQueries, isEmpty);
      await connect();
      await device.until(() => matches().length == 2);
      expect((counted().found, counted().isRunning), (2, true));
      expect(libroFm.catalogQueries, ['BooksByIsbn', 'BooksByTitle']);
      device.pass(const Duration(seconds: 3));
      await untilCounted();
      expect((counted().found, counted().total), (3, 3));
      expect(matches(), {isbn: 11, otherIsbn: 22, FakeLibroFm.isbn(3): 13});
      expect(device.database.readPlaces()[isbn], const [
        (seriesId: 4, name: 'A Series', position: 1.5, isCompilation: false),
        (seriesId: 5, name: 'Another', position: null, isCompilation: false),
      ]);

      // Nothing is asked again soon, also not after a restart.
      final before = libroFm.catalogQueries.length;
      device.restart();
      await device.next<RefreshEnded>(since: 0);
      await device.until(() => device.events.any((e) => e is CatalogCounted));
      expect(counted().found, 3);
      expect(libroFm.catalogQueries, hasLength(before));

      buyBook(4);
      await device.refresh();
      await device.until(() => libroFm.catalogQueries.length == before + 2);
      expect(
        ((libroFm.requests.last.data as Map)['variables'] as Map)['titles'],
        ['Book 4'],
      );
      await pumpEventQueue();
      device.pass(const Duration(seconds: 3));
      await untilCounted();
      expect((counted().found, counted().total), (3, 4));
      expect(matches()[FakeLibroFm.isbn(4)], isNull);

      // Also not those that aren't there.
      final after = libroFm.catalogQueries.length;
      await device.refresh();
      await pumpEventQueue();
      expect(libroFm.catalogQueries, hasLength(after));
    });

    test(
      'starts over when it is connected again between two searches',
      () async {
        device.libroFm.addToCatalog(
          13,
          'Book 3: A Subtitle',
          author: 'Author 3',
        );
        await device.signIn();
        await connect();
        await device.until(() => device.libroFm.catalogQueries.length == 2);
        await pumpEventQueue();
        device.engine.handle(const DisconnectCatalog());
        await device.next<CatalogChanged>();
        await connect();
        await device.until(() => device.libroFm.catalogQueries.length == 4);
      },
    );

    /// With tokens as version 0.2.0 saved them.
    (Connection, _MemoryTokens) connection({
      required DateTime expiresAt,
      String refreshToken = 'hc_rt_old',
    }) {
      device.libroFm.connected.add(refreshToken);
      final tokens = _MemoryTokens()
        ..token = jsonEncode({
          'access_token': 'hc_at_999',
          'refresh_token': refreshToken,
          'expires_at': expiresAt.millisecondsSinceEpoch,
        });
      return (
        Connection(
          (_) {},
          clientId: 'id',
          tokens: tokens,
          signIn: _MemoryTokens(),
          dio: Dio()..httpClientAdapter = device.libroFm,
          onConnected: () {},
        )..start(),
        tokens,
      );
    }

    test('stays connected after an update from version 0.2.0', () async {
      final (connected, _) = connection(
        expiresAt: DateTime.now().add(const Duration(days: 3)),
      );
      await connected.ask((client) => client.booksByIsbn([isbn]));
      expect(
        device.libroFm.requests.single.headers['Authorization'],
        'Bearer hc_at_999',
      );
    });

    test(
      'stays disconnected when its tokens are replaced after that',
      () async {
        for (var steps = 0; steps < 30; steps++) {
          final (connected, tokens) = connection(
            expiresAt: DateTime(2026),
            refreshToken: 'hc_rt_old_$steps',
          );
          final asked = connected
              .ask((client) => client.booksByIsbn([isbn]))
              .then<void>((_) {}, onError: (_) {});
          await pumpEventQueue(times: steps);
          await connected.disconnect();
          await asked;
          await pumpEventQueue(times: 100);
          expect(await connected.isConnected, isFalse, reason: 'after $steps');
          expect(tokens.token, isNull, reason: 'after $steps');
          expect(device.libroFm.connected, isEmpty, reason: 'after $steps');
        }
      },
    );

    test('uses each refresh token once, also for requests at the same '
        'time', () async {
      final libroFm = device.libroFm;
      final (connected, tokens) = connection(expiresAt: DateTime(2026));
      await Future.wait([
        for (var i = 0; i < 3; i++)
          connected.ask((client) => client.booksByIsbn([isbn])),
      ]);
      expect(libroFm.requestsTo('/oauth2/token'), hasLength(1));
      expect(tokens.token, contains(libroFm.connected.single));
    });

    test('asks again after a month', () async {
      await device.signIn();
      device.libroFm
        ..addToCatalog(11, 'Book 1', author: 'Author 1')
        ..addToCatalog(12, 'Book 2', author: 'Author 2')
        ..addToCatalog(13, 'Book 3', author: 'Author 3');
      await connect();
      await untilCounted();
      expect(device.libroFm.catalogQueries, hasLength(2));
      device.pass(const Duration(days: 29));
      await device.refresh();
      await pumpEventQueue();
      expect(device.libroFm.catalogQueries, hasLength(2));
      device.pass(const Duration(days: 2));
      await device.refresh();
      await device.until(() => device.libroFm.catalogQueries.length == 4);
    });

    /// Connected, with all books looked up.
    Future<void> settle() async {
      for (var i = 1; i <= 9; i++) {
        device.libroFm.addToCatalog(i, 'Book $i', author: 'Author 1');
      }
      for (final book in device.libroFm.books) {
        book['authors'] = ['Author 1'];
      }
      await device.signIn();
      await connect();
      await device.until(() => matches().length == 3);
      await untilCounted();
    }

    /// Right before an access token ends.
    const almostWeek = Duration(days: 6, hours: 23, minutes: 58);

    test('gets new tokens before the old ones end, and keeps them', () async {
      await settle();
      final before = device.libroFm.connected.single;
      device.pass(almostWeek);
      buyBook(4);
      await device.refresh();
      await device.until(() => matches().length == 4);
      final after = device.libroFm.connected.single;
      expect(after, isNot(before));
      expect(device.hardcoverTokens.token, contains(after));

      // The new one is what is used next.
      device
        ..restart()
        ..pass(almostWeek);
      buyBook(5);
      await device.refresh();
      await device.until(() => matches().length == 5);
      expect(device.libroFm.connected.single, isNot(after));
    });

    test('goes on with the old tokens while there are no new ones', () async {
      await settle();
      device.libroFm.isRefreshDown = true;
      device.pass(almostWeek);
      buyBook(4);
      await device.refresh();
      await device.until(() => matches().length == 4);
      expect(device.libroFm.connected, hasLength(1));

      // But not after their end. It isn't disconnected for that.
      device.pass(const Duration(days: 1));
      buyBook(5);
      await device.refresh();
      await pumpEventQueue();
      expect(matches(), hasLength(4));
      device.libroFm.isRefreshDown = false;
      await device.refresh();
      await device.until(() => matches().length == 5);
    });

    test('gets new tokens when Hardcover rejects the old ones early', () async {
      await settle();
      device.libroFm.expireHardcover();
      buyBook(4);
      await device.refresh();
      await device.until(() => matches().length == 4);
      expect(device.libroFm.connected, hasLength(1));
    });

    test('has to be connected again when that is refused', () async {
      await settle();
      device.libroFm
        ..expireHardcover()
        ..hardcoverError = 'invalid_grant';
      buyBook(4);
      final changed = device.next<CatalogChanged>();
      await device.refresh();
      expect((await changed).state, CatalogState.disconnected);
      await device.until(() => device.hardcoverTokens.token == null);
      // What is known is still right.
      expect(matches(), hasLength(3));
      device.libroFm.hardcoverError = null;
      await connect();
      await device.until(() => matches().length == 4);
    });

    test('waits when there were too many requests, but not all day', () async {
      await settle();
      device.libroFm.hardcoverWait = const Duration(seconds: 40);
      buyBook(4);
      await device.refresh();
      await device.until(() => device.libroFm.hardcoverWait == null);
      await pumpEventQueue();
      expect(matches(), hasLength(3));
      device.pass(const Duration(seconds: 40));
      await device.until(() => matches().length == 4);

      device.libroFm.hardcoverWait = const Duration(hours: 5);
      buyBook(5);
      await device.refresh();
      await device.until(() => device.libroFm.hardcoverWait == null);
      await untilCounted();
      expect(matches(), hasLength(4));
      await device.refresh();
      await device.until(() => matches().length == 5);
    });

    test('goes on after that without asking for the same again', () async {
      for (var i = 4; i <= 60; i++) {
        buyBook(i);
      }
      final libroFm = device.libroFm;
      libroFm.onCatalogQuery = (name) {
        if (name != 'BooksByTitle') return;
        libroFm
          ..onCatalogQuery = null
          ..hardcoverWait = const Duration(seconds: 40);
      };
      await device.signIn();
      await connect();
      await device.until(() => libroFm.catalogQueries.length == 3);
      await pumpEventQueue();
      device.pass(const Duration(seconds: 40));
      await device.until(() => libroFm.catalogQueries.length == 4);
      expect(libroFm.catalogQueries, [
        'BooksByIsbn',
        for (var i = 0; i < 3; i++) 'BooksByTitle',
      ]);
      final [first, limited, again] = [
        for (final request in libroFm.requestsTo('/v1/graphql').skip(1))
          ((request.data as Map)['variables'] as Map)['titles'] as List,
      ];
      expect(again, limited);
      expect(first.toSet().intersection(again.toSet()), isEmpty);
    });

    test('forgets the books when it is disconnected, also while they are '
        'looked up', () async {
      await settle();
      device.engine.handle(const DisconnectCatalog());
      await device.until(() => matches().isEmpty);

      for (var steps = 0; steps < 40; steps++) {
        await connect();
        await pumpEventQueue(times: steps);
        device.engine.handle(const DisconnectCatalog());
        await pumpEventQueue(times: 100);
        device.pass(const Duration(seconds: 3));
        await pumpEventQueue(times: 100);
        expect(matches(), isEmpty, reason: 'after $steps');
      }
      // The one before doesn't get in the way.
      await connect();
      await device.until(() => matches().length == 3);
    });

    /// The books of a series, those that the listener doesn't have by their title.
    List<String> booksOf(GroupView view) => [
      for (final section in view.sections)
        for (final entry in section.entries)
          switch (entry) {
            OwnBook(:final isbn) => isbn,
            MissingBook(:final title) || WishedBook(:final title) => title,
          },
    ];

    GroupView series(String name) => device.events
        .whereType<GroupOpened>()
        .lastWhere((event) => event.group == GroupId.series(name))
        .view;

    Future<GroupView> openSeries(String name) async {
      final before = device.events.length;
      device.engine.handle(OpenGroup(GroupId.series(name)));
      await device.until(
        () => device.events
            .skip(before)
            .whereType<GroupOpened>()
            .any((event) => event.view.whole is! Pending),
      );
      return series(name);
    }

    /// Three books of a series, of which the listener has the second.
    void addSeries() {
      device.libroFm.books[1].addAll({'series': 'Tales', 'series_num': 2});
      for (var i = 1; i <= 3; i++) {
        device.libroFm.addToCatalog(
          20 + i,
          i == 2 ? 'Book 2' : 'Tale $i',
          author: 'Author 2',
          readers: 10,
          series: [(4, 'The Tales Series', i.toDouble())],
        );
      }
    }

    test('has the whole series, also without a network after that', () async {
      final libroFm = device.libroFm;
      addSeries();
      await device.signIn();
      const own = ['9780000000002'];
      expect(
        (await openSeries('Tales')).whole,
        isA<Initial<CatalogSource, LoadProblem>>(),
      );
      expect(booksOf(series('Tales')), own);

      await connect();
      await device.until(() => matches().length == 1);
      final before = device.events.length;
      final view = await openSeries('Tales');
      const all = ['Tale 1', ...own, 'Tale 3'];
      expect(booksOf(view), all);
      expect(view.whole.dataOrNull?.name, 'The Tales Series');
      // The books of the listener are there right away.
      final first = device.events.skip(before).whereType<GroupOpened>().first;
      expect(first.view.whole, isA<Pending<CatalogSource, LoadProblem>>());
      expect(booksOf(first.view), own);

      libroFm.isReachable = false;
      device.restart();
      await device.next<RefreshEnded>(since: 0);
      expect(booksOf(await openSeries('Tales')), all);
      final asked = libroFm.catalogQueries;
      expect(asked.where((query) => query == 'Series'), hasLength(1));

      // It is replaced after a month, but stays until then.
      libroFm.isReachable = true;
      libroFm.addToCatalog(
        24,
        'Tale 4',
        author: 'Author 2',
        series: const [(4, 'The Tales Series', 4)],
      );
      device.pass(const Duration(days: 31));
      expect(booksOf(await openSeries('Tales')), all);
      await device.until(() => booksOf(series('Tales')).length == 4);
      // This only takes what is saved.
      libroFm.isReachable = false;
      expect(booksOf(await openSeries('Tales')), [...all, 'Tale 4']);
    });

    test('says what of a series is on the wishlist', () async {
      addSeries();
      device.libroFm.wish(70, 'Tale 3', author: 'Author 2');
      await device.signIn();
      await connect();
      await device.until(() => matches().length == 1);
      final view = await openSeries('Tales');
      expect(
        {
          for (final section in view.sections)
            for (final book in section.entries.whereType<MissingBook>())
              book.title: book.wishPage,
        },
        {'Tale 1': null, 'Tale 3': 'https://libro.fm/audiobooks/9780000000070'},
      );
    });

    test('can be asked again for a series that could not be loaded', () async {
      addSeries();
      await device.signIn();
      await connect();
      await device.until(() => matches().length == 1);
      device.libroFm.isReachable = false;
      final view = await openSeries('Tales');
      expect(
        view.whole,
        const Failure<CatalogSource, LoadProblem>(LoadProblem.unreachable),
      );
      expect(booksOf(view), ['9780000000002']);
      device.libroFm.isReachable = true;
      expect(booksOf(await openSeries('Tales')), hasLength(3));
    });

    test('knows the series of a book when Libro.fm does not', () async {
      addSeries();
      device.libroFm.books[1].addAll({'series': '', 'series_num': null});
      await device.signIn();
      await connect();
      await device.until(() => matches().length == 1);
      device.engine.handle(OpenBook(otherIsbn));
      final BookDetails(:series, :seriesName) = device.events
          .whereType<BookOpened>()
          .last
          .details;
      expect(series, 'The Tales Series, book 2');
      expect(booksOf(await openSeries(seriesName!)), hasLength(3));
    });

    test('says that a series is looked up while its books are', () async {
      addSeries();
      // This one is only found by searching.
      device.libroFm.books[1]['title'] = 'Tale 3 and More';
      await device.signIn();
      await connect();
      await device.until(() => device.libroFm.catalogQueries.length == 2);
      await pumpEventQueue();
      device.engine.handle(const OpenGroup(GroupId.series('Tales')));
      expect(series('Tales').whole, isA<Pending<CatalogSource, LoadProblem>>());
    });

    test('forgets the series too, also while one is asked for', () async {
      addSeries();
      await device.signIn();
      for (var steps = 0; steps < 30; steps++) {
        await connect();
        await device.until(() => matches().length == 1);
        device.engine.handle(const OpenGroup(GroupId.series('Tales')));
        await pumpEventQueue(times: steps);
        device.engine.handle(const DisconnectCatalog());
        await pumpEventQueue(times: 100);
        expect(device.database.readSeries(4), isNull, reason: 'after $steps');
        expect(
          series('Tales').whole,
          anyOf(
            isA<Initial<CatalogSource, LoadProblem>>(),
            // It was there before that.
            isA<Success<CatalogSource, LoadProblem>>(),
          ),
          reason: 'after $steps',
        );
      }
    });

    GroupView author(String name) => device.events
        .whereType<GroupOpened>()
        .lastWhere((event) => event.group == GroupId.author(name))
        .view;

    Future<GroupView> openAuthor(String name) async {
      final before = device.events.length;
      device.engine.handle(OpenGroup(GroupId.author(name)));
      await device.until(
        () => device.events
            .skip(before)
            .whereType<GroupOpened>()
            .any((event) => event.view.whole is! Pending),
      );
      return author(name);
    }

    test('has all books of an author, also without a network after that, and '
        'leads to series without a book of the listener', () async {
      final libroFm = device.libroFm;
      addSeries();
      for (var i = 1; i <= 2; i++) {
        libroFm.addToCatalog(
          40 + i,
          'Song $i',
          author: 'Author 2',
          readers: 5,
          isbn: '979000000004$i',
          series: [(8, 'Songs', i.toDouble())],
        );
      }
      libroFm.addToCatalog(50, 'Not Theirs', author: 'Author 3');
      await device.signIn();
      const own = ['9780000000002'];
      expect(booksOf(await openAuthor('Author 2')), own);
      await connect();
      await device.until(() => matches().length == 1);
      final before = device.events.length;
      final view = await openAuthor('Author 2');
      expect(
        [for (final section in view.sections) section.series],
        ['Tales', 'Songs'],
      );
      const all = ['Tale 1', ...own, 'Tale 3', 'Song 1', 'Song 2'];
      expect(booksOf(view), all);
      expect(view.whole.dataOrNull?.name, 'Author 2');
      // The books of the listener are there right away.
      final first = device.events.skip(before).whereType<GroupOpened>().first;
      expect(first.view.whole, isA<Pending<CatalogSource, LoadProblem>>());
      expect(booksOf(first.view), own);

      libroFm.isReachable = false;
      device.restart();
      await device.next<RefreshEnded>(since: 0);
      expect(booksOf(await openAuthor('Author 2')), all);
      expect(
        libroFm.catalogQueries.where((query) => query == 'AuthorBooks'),
        hasLength(1),
      );
      // It is known from there, and can be opened later.
      expect(
        (await openSeries('Songs')).whole,
        const Failure<CatalogSource, LoadProblem>(LoadProblem.unreachable),
      );
      libroFm.isReachable = true;
      expect(booksOf(await openSeries('Songs')), ['Song 1', 'Song 2']);
      // So is where to get it.
      libroFm.addToStore('9790000000041', 'Song 1', author: 'Author 2');
      final found = device.next<StoreSearched>();
      device.engine.handle(const FindInStore(41));
      expect((await found).link, isNotNull);

      device.engine.handle(const DisconnectCatalog());
      await device.until(() => matches().isEmpty);
      expect(booksOf(await openAuthor('Author 2')), own);
    });

    test('leads to the books that Libro.fm sells', () async {
      final libroFm = device.libroFm;
      addSeries();
      String number(int id, int index) => '979${id}00000000$index';
      for (final (id, title, count) in const [
        (30, 'Sold', 7),
        (31, 'Translated', 2),
        (32, 'Announced', 1),
        (33, 'Elsewhere', 3),
        (34, 'Popular', 20),
      ]) {
        libroFm.addToCatalog(
          id,
          title,
          author: 'Author 2',
          otherIsbns: [for (var i = 0; i < count; i++) number(id, i)],
          series: [(4, 'The Tales Series', id.toDouble())],
        );
      }
      libroFm
        // A translation comes first, but isn't the best one.
        ..addToStore(number(30, 1), 'Verkauft', author: 'Author 2')
        ..addToStore(number(30, 5), 'Sold: A Novel', author: 'Author 2')
        ..addToStore(number(31, 1), 'Traducido', author: 'Author 2')
        ..addToStore(
          number(32, 0),
          'Announced',
          author: 'Author 2',
          canBuy: false,
          canPreorder: true,
        )
        // It has the wrong ISBN, or isn't sold here.
        ..addToStore(number(33, 0), 'Elsewhere', author: 'Someone Else')
        ..addToStore(
          number(33, 1),
          'Elsewhere',
          author: 'Author 2',
          canBuy: false,
        );
      await device.signIn();
      await connect();
      await device.until(() => matches().length == 1);
      final view = await openSeries('Tales');
      final missing = [
        for (final section in view.sections)
          ...section.entries.whereType<MissingBook>(),
      ];
      expect(
        missing.firstWhere((book) => book.id == 21).storeSearch,
        'https://libro.fm/search?q=Tale+1+Author+2',
      );

      Future<StoreLink?> find(int id) async {
        final found = device.next<StoreSearched>();
        device.engine.handle(FindInStore(id));
        return (await found).link;
      }

      const page = 'https://libro.fm/audiobooks/';
      final sold = (await find(30))!;
      expect(sold.page, '$page${number(30, 5)}');
      expect((sold.isPreorder, sold.otherTitle), (false, null));
      final translated = (await find(31))!;
      expect(translated.page, '$page${number(31, 1)}');
      expect(translated.otherTitle, 'Traducido');
      expect((await find(32))!.isPreorder, isTrue);
      expect(await find(33), isNull);

      // Not all of them, and only once.
      final before = libroFm.storeQueries.length;
      expect(await find(34), isNull);
      expect(await find(34), isNull);
      expect(libroFm.storeQueries.skip(before), hasLength(12));
      // Libro.fm doesn't have to know who looks at which books.
      expect(
        libroFm.requests.where(
          (request) =>
              request.uri.path.contains('explore/audiobook') &&
              request.headers.containsKey('Authorization'),
        ),
        isEmpty,
      );
    });

    test('looks for a book in the store again after that failed', () async {
      addSeries();
      device.libroFm
        ..addToCatalog(
          30,
          'Sold',
          author: 'Author 2',
          isbn: '9790000000030',
          series: const [(4, 'The Tales Series', 30)],
        )
        ..addToStore('9790000000030', 'Sold', author: 'Author 2');
      await device.signIn();
      await connect();
      await device.until(() => matches().length == 1);
      await openSeries('Tales');
      device.libroFm.isReachable = false;
      final failed = device.next<CommandFailed>();
      device.engine.handle(const FindInStore(30));
      expect((await failed).command, isA<FindInStore>());
      device.libroFm.isReachable = true;
      final found = device.next<StoreSearched>();
      device.engine.handle(const FindInStore(30));
      expect((await found).link, isNotNull);
    });

    group('corrected by the listener,', () {
      const first = '9780000000001';
      const second = '9780000000002';

      /// The third one is no part of the series, and not found either.
      Future<void> endLookup() async {
        while (device.events
                .whereType<CatalogCounted>()
                .lastOrNull
                ?.isRunning ??
            true) {
          await pumpEventQueue();
          device.pass(const Duration(seconds: 3));
        }
      }

      /// The listener has two books of a series, but Hardcover has the second one with
      /// another title.
      Future<void> settle() async {
        addSeries();
        for (final (index, title) in const ['Tale 1', 'Zwei'].indexed) {
          device.libroFm.books[index].addAll({
            'title': title,
            'authors': ['Author 2'],
            'series': 'Tales',
            'series_num': null,
          });
        }
        await device.signIn();
        await connect();
        await endLookup();
        expect(matches()[second], isNull);
        expect(booksOf(await openSeries('Tales')), [
          first,
          'Book 2',
          'Tale 3',
          second,
        ]);
      }

      const corrected = [first, second, 'Tale 3'];

      Future<void> refresh() async {
        final before = device.events.whereType<CatalogCounted>().length;
        await device.refresh();
        await device.until(
          () => device.events.whereType<CatalogCounted>().length > before,
        );
        await endLookup();
      }

      test('a book is another one right away, and stays that', () async {
        await settle();
        device.libroFm.isReachable = false;
        device.engine.handle(const ChooseMatch(second, 22));
        expect(counted().missing, [FakeLibroFm.isbn(3)]);
        expect(booksOf(await openSeries('Tales')), corrected);
        await pumpEventQueue();

        // Also when everything is looked up again.
        device.libroFm.isReachable = true;
        device
          ..restart()
          ..pass(const Duration(days: 31));
        await refresh();
        expect(device.libroFm.catalogQueries, contains('BooksNow'));
        expect(matches()[second], 22);

        // And in another account of Hardcover.
        device.engine.handle(const DisconnectCatalog());
        await device.until(() => matches().isEmpty);
        await connect();
        await device.until(() {
          device.pass(const Duration(seconds: 3));
          return matches().length == 3;
        });
        expect(matches()[second], 22);
        expect(booksOf(await openSeries('Tales')), corrected);

        device.engine.handle(const ForgetMatch(second));
        await device.until(() {
          device.pass(const Duration(seconds: 3));
          return matches().containsKey(second);
        });
        expect(matches()[second], isNull);
      });

      test('a book can be none of them', () async {
        await settle();
        device.engine.handle(const ChooseMatch(first, null));
        await pumpEventQueue();
        device.pass(const Duration(days: 31));
        await refresh();
        expect(matches()[first], isNull);
        expect(counted().missing, contains(first));
      });

      test('a book follows the one at Hardcover, or is found again', () async {
        await settle();
        device.engine.handle(const ChooseMatch(second, 22));
        await device.until(() => !counted().isRunning);
        device.libroFm.removeFromCatalog(22, into: 23);
        device.pass(const Duration(days: 31));
        await refresh();
        expect(matches()[second], 23);
        expect(device.database.readChoices(), {second: 23});

        device.libroFm
          ..removeFromCatalog(23)
          ..addToCatalog(50, 'Zwei', author: 'Author 2');
        device.pass(const Duration(days: 31));
        await refresh();
        expect(matches()[second], 50);
        expect(device.database.readChoices(), isEmpty);
      });

      test('a book is never replaced by what is looked up then', () async {
        await settle();
        for (var steps = 0; steps < 40; steps++) {
          device
            ..engine.handle(const ForgetMatch(first))
            ..engine.handle(const ForgetMatch(second));
          await pumpEventQueue(times: steps);
          device.engine
            ..handle(const ChooseMatch(first, 23))
            ..handle(const ChooseMatch(second, 22));
          await pumpEventQueue(times: 50);
          await endLookup();
          await pumpEventQueue(times: 50);
          expect(matches()[first], 23, reason: 'after $steps');
          expect(matches()[second], 22, reason: 'after $steps');
          // It was looked up after that, even if something else was before.
          await device.until(
            () => device.database.readMatches()[first]!.checkedAt.year > 2000,
          );
        }
      });

      MatchChoices choices(CatalogSearched event) =>
          (event.result as Success<MatchChoices, LoadProblem>).data;

      test('a book can be searched for', () async {
        await settle();
        Future<CatalogSearched> search(String text) {
          final searched = device.next<CatalogSearched>();
          device.engine.handle(SearchCatalog(first, text));
          return searched;
        }

        final found = choices(await search('Tale 3'));
        // The one that it is now is first, also if the search didn't find it.
        expect([for (final book in found.books) book.id], [21, 23]);
        expect((found.current, found.isChosen), (21, false));
        expect(found.books.last.title, 'Tale 3');
        expect(found.books.last.authors, 'Author 2');
        expect(
          found.books.last.about,
          '2020, The Tales Series, book 3, 10 readers',
        );

        // What was found is enough to know its series.
        device.libroFm.isReachable = false;
        device.engine.handle(const ChooseMatch(first, 23));
        expect(device.database.readPlaces()[first]?.single.position, 3);
        expect(
          (await search('Tale 3')).result,
          const Failure<MatchChoices, LoadProblem>(LoadProblem.unreachable),
        );
        device.libroFm.isReachable = true;
        final after = choices(await search('nothing'));
        expect([for (final book in after.books) book.id], [23]);
        expect((after.current, after.isChosen), (23, true));

        // Only the latest is answered.
        final before = device.events.length;
        device.engine
          ..handle(const SearchCatalog(first, 'Tale 1'))
          ..handle(const SearchCatalog(first, 'Tale 3'));
        await device.next<CatalogSearched>(since: before);
        await pumpEventQueue();
        final answers = device.events.skip(before).whereType<CatalogSearched>();
        expect(answers.single.text, 'Tale 3');

        device.engine.handle(const DisconnectCatalog());
        await device.next<CatalogChanged>();
        expect(
          (await search('Tale 3')).result,
          const Failure<MatchChoices, LoadProblem>(LoadProblem.signedOut),
        );
      });
    });

    test('is not there in a build without its ID', () async {
      device
        ..hardcoverId = ''
        ..restart();
      device.engine.handle(const ConnectCatalog());
      await device.next<CatalogConnectFailed>(since: 0);
      expect(device.events.whereType<CatalogChanged>(), isEmpty);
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
      expect(await device.startOf(isbn), const Duration(minutes: 7));
      // Listening goes on as usual.
      device.listen(isbn, const Duration(minutes: 8));
      expect(await device.startOf(isbn), const Duration(minutes: 8));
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
    sqlite3.open('${device.folder.path}/roam.db')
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
        ..listen(
          isbn,
          const Duration(minutes: 5),
          time: device.ago(const Duration(minutes: 1)),
        )
        ..listen(otherIsbn, const Duration(minutes: 5));
      expect(device.book(isbn).progress?.text, '10 min left');
      expect(loaded().lastPlayed, otherIsbn);
      // The end of a book is nothing to continue with, but the one before is.
      device.listen(otherIsbn, const Duration(minutes: 15));
      expect(device.book(otherIsbn).progress?.isFinished, isTrue);
      expect(loaded().lastPlayed, isbn);

      // Neither is one without audio, which the UI has to hear about.
      device
        ..pass(const Duration(seconds: 1))
        ..listen(isbn, const Duration(minutes: 6));
      expect(loaded().lastPlayed, isbn);
      device.engine.handle(RemoveDownload(isbn));
      expect(device.offered, isNull);
    });

    test('marking a book does not count as listening to it', () async {
      await device.signIn();
      await device.download(isbn);
      await device.download(otherIsbn);
      device.engine.handle(const OpenLibrary(1));
      DateTime ago(int minutes) => device.ago(Duration(minutes: minutes));
      device
        ..listen(otherIsbn, const Duration(minutes: 5), time: ago(20))
        ..listen(isbn, const Duration(minutes: 5), time: ago(10));
      // The UI has to hear about it, since that can be the one that it offers.
      Future<String?> forHeadset() async {
        final found = device.next<LastPlayedFound>();
        device.engine.handle(const FindLastPlayed());
        return (await found).item?.isbn;
      }

      device.engine.handle(SetFinished(otherIsbn, isFinished: true));
      expect(device.offered, isbn);
      expect(await forHeadset(), isbn);
      device.engine.handle(SetFinished(otherIsbn, isFinished: false));
      expect(device.offered, isbn);
      expect(await forHeadset(), isbn);

      // Now the one that was played last.
      device.engine.handle(SetFinished(isbn, isFinished: true));
      expect(device.offered, otherIsbn);
      expect(await forHeadset(), otherIsbn);
      device.engine.handle(SetFinished(otherIsbn, isFinished: true));
      expect(device.offered, isNull);
      expect(await forHeadset(), isNull);
    });

    test('has what to find a book by, and others like it', () async {
      device.libroFm.books[0].addAll({
        'title': 'Café',
        'subtitle': 'A Novel',
        'authors': ['J. R. Doe', 'Ann Other'],
        'series': 'Tales',
        'series_num': 2,
      });
      device.libroFm.books[1].addAll({
        'authors': ['J.R. Doe'],
        'series': 'The Tales',
        'series_num': 1,
        'publisher': 'A Studio',
        'genres': [
          {'name': 'Fiction'},
          {'name': 'Mystery & Thriller'},
        ],
      });
      device.libroFm.books[2].addAll({
        'title': 'Another',
        'publisher': 'A Studio',
        'genres': [
          {'name': 'Mystery & Thriller'},
        ],
      });
      await device.signIn();
      final book = device.book(isbn);
      expect(book.authorNames, ['J. R. Doe', 'Ann Other']);
      for (final word in ['cafe', 'novel', 'jrdoe', 'other', 'tales']) {
        expect(book.searchText, contains(word));
      }
      expect(book.searchText, contains('narrator 1'));

      List<String> isbns(GroupId group) {
        device.engine.handle(OpenGroup(group));
        final GroupOpened(group: answer, :view) =
            device.events.last as GroupOpened;
        expect(answer, group);
        return [
          for (final section in view.sections)
            for (final OwnBook(:isbn) in section.entries.whereType()) isbn,
        ];
      }

      expect(isbns(const GroupId.author('J. R. Doe')), [otherIsbn, isbn]);
      expect(isbns(const GroupId.author('Ann Other')), [isbn]);
      expect(isbns(const GroupId.series('Tales')), [otherIsbn, isbn]);
      expect(isbns(const GroupId(GroupKind.narrator, 'Narrator 1')), [isbn]);
      final lastIsbn = FakeLibroFm.isbn(3);
      const genre = GroupId(GroupKind.genre, 'Mystery & Thriller');
      const publisher = GroupId(GroupKind.publisher, 'A Studio');
      expect(isbns(const GroupId(GroupKind.genre, 'Fiction')), [
        isbn,
        otherIsbn,
      ]);
      expect(isbns(genre), [otherIsbn, lastIsbn]);
      expect(isbns(publisher), [otherIsbn, lastIsbn]);
      device.engine.handle(
        const ChangeSettings(Settings(sort: LibrarySort.title)),
      );
      expect(isbns(genre), [lastIsbn, otherIsbn]);
      expect(isbns(publisher), [lastIsbn, otherIsbn]);
    });

    test('has the details of a book', () async {
      await device.signIn();
      device.engine.handle(OpenBook(isbn));
      final details = (device.events.last as BookOpened).details;
      expect(details.isbn, isbn);
      expect(details.narrators, ['Narrator 1']);
      expect(details.genres, ['Fiction']);
      expect(details.publisher, 'Publisher 1');
      expect(details.year, 2011);
      expect(details.series, isNull);
      expect(details.length, const Duration(minutes: 15));
      expect(details.description, startsWith('The first paragraph'));
    });

    test('has the wishlist, without what the listener has', () async {
      List<String> wished() => [
        for (final book
            in device.events.whereType<WishlistChanged>().last.books)
          book.title,
      ];
      int count() => device.events.whereType<WishlistChanged>().length;
      final libroFm = device.libroFm
        ..wish(8, 'Later', author: 'Author 8')
        ..wish(1, 'Book 1', author: 'Author 1')
        ..wish(7, 'Sooner', author: 'Author 7');
      await device.signIn();
      expect(wished(), ['Later', 'Sooner']);
      final later = device.events.whereType<WishlistChanged>().last.books.first;
      expect(later.authors, 'Author 8');
      expect(later.coverUrl, 'https://covers.test/8.jpg');
      expect(later.page, 'https://libro.fm/audiobooks/9780000000008');

      final before = count();
      await device.refresh();
      expect(count(), before);

      // The library is up to date without it, and says what was bought.
      libroFm
        ..isWishlistDown = true
        ..books.add({...libroFm.books.first, 'isbn': 9780000000008});
      await device.refresh();
      expect(device.books, hasLength(4));
      expect(wished(), ['Sooner']);

      libroFm.isReachable = false;
      device.restart();
      await device.next<RefreshEnded>(since: 0);
      expect(wished(), ['Sooner']);

      device.engine.handle(const RemoveAccount());
      await device.until(() => device.account is NoAccount);
      await device.until(() => wished().isEmpty);
    });

    test('only downloaded books stay when they are removed', () async {
      await device.signIn();
      await device.download(isbn);
      final before = device.book(isbn);
      device.libroFm.books.clear();
      device.engine.handle(const RefreshLibrary());
      await device.next<LibraryChanged>();
      expect(device.books.single, before);
      // So it is still found by its author and narrator.
      expect(before.authorNames, isNotEmpty);
      expect(device.books.single.authorNames, before.authorNames);
      device.engine.handle(OpenBook(isbn));
      expect((device.events.last as BookOpened).details.narrators, [
        'Narrator 1',
      ]);
      device.engine.handle(OpenGroup(GroupId.author(before.authors)));
      final view = (device.events.last as GroupOpened).view;
      expect((view.sections.single.entries.single as OwnBook).isbn, isbn);
    });

    test('is not sent again when nothing changed', () async {
      await device.signIn();
      final before = device.events.length;
      device.engine.handle(const RefreshLibrary());
      await device.next<RefreshEnded>();
      expect(
        device.events
            .skip(before)
            .where(
              (event) => event is LibraryLoaded || event is LibraryChanged,
            ),
        isEmpty,
      );
    });
  });

  group('after the first time, the library only sends', () {
    const minutes5 = Duration(minutes: 5);

    setUp(() async {
      await device.signIn();
      await device.download(isbn);
      await device.download(otherIsbn);
      device
        ..listen(isbn, minutes5, time: device.ago(const Duration(minutes: 1)))
        ..listen(otherIsbn, minutes5);
      // Everything, as when the app is opened.
      device.engine.handle(const OpenLibrary(1));
    });

    /// All events about books since [action], and none that has all of them.
    Future<List<LibraryChanged>> changesOf(
      FutureOr<void> Function() action,
    ) async {
      final before = device.events.length;
      await action();
      final events = device.events.skip(before);
      expect(events.whereType<LibraryLoaded>(), isEmpty);
      return events.whereType<LibraryChanged>().toList();
    }

    List<String> isbnsOf(LibraryChanged change) => [
      for (final book in change.books) book.isbn,
    ];

    test('nothing when no book looks different', () async {
      final settings = Settings(skipBack: Settings.skips.first);
      expect(
        await changesOf(() => device.engine.handle(ChangeSettings(settings))),
        isEmpty,
      );
      expect(await changesOf(device.refresh), isEmpty);
      // It is its own now, for when the one for all books changes.
      device.engine.handle(SetSpeed(isbn, 100));
      final before = device.events.length;
      device.engine.handle(SetSpeed(isbn, 100));
      expect(device.events, hasLength(before));
    });

    test('books that take longer or shorter at another speed', () async {
      device.engine.handle(SetSpeed(otherIsbn, 150));
      final [change] = await changesOf(
        () => device.engine.handle(const ChangeSettings(Settings(speed: 200))),
      );
      expect(isbnsOf(change), [isbn]);
      expect(change.isbns, isNull);
      expect(change.lastPlayed, otherIsbn);
    });

    test('a book that is marked, and what to continue with', () async {
      final [change] = await changesOf(
        () => device.engine.handle(SetFinished(otherIsbn, isFinished: true)),
      );
      expect(isbnsOf(change), [otherIsbn]);
      expect(change.isbns, isNull);
      expect(change.lastPlayed, isbn);
    });

    test('the order when the listener chooses another', () async {
      device.libroFm.books[0]['title'] = 'Zoo';
      await device.refresh();
      final third = FakeLibroFm.isbn(3);
      const byTitle = Settings(sort: LibrarySort.title);
      final [change] = await changesOf(
        () => device.engine.handle(const ChangeSettings(byTitle)),
      );
      expect(change.books, isEmpty);
      expect(change.isbns, [otherIsbn, third, isbn]);

      device.restart();
      expect(device.books.map((book) => book.isbn), [otherIsbn, third, isbn]);
    });

    test('what is played first of those in progress', () async {
      final third = FakeLibroFm.isbn(3);
      LibraryLoaded open() {
        final before = device.events.length;
        device.engine.handle(const OpenLibrary(1));
        return device.events.skip(before).whereType<LibraryLoaded>().single;
      }

      expect(open().inProgress, [otherIsbn, isbn]);
      final [change] = await changesOf(
        () => device
          ..listen(isbn, const Duration(minutes: 6))
          // Only that book again.
          ..listen(isbn, const Duration(minutes: 7)),
      );
      expect(change.inProgress, [isbn, otherIsbn]);

      // Also one that isn't downloaded, but it can't be continued.
      device.libroFm.listenElsewhere(
        third,
        at: device.now.add(const Duration(minutes: 1)),
        track: 1,
      );
      final [elsewhere] = await changesOf(device.refresh);
      expect(elsewhere.inProgress, [third, isbn, otherIsbn]);
      expect(elsewhere.lastPlayed, isbn);

      // The same one as before, but it isn't first anymore.
      final [again] = await changesOf(
        () => device.listen(
          isbn,
          const Duration(minutes: 8),
          time: device.now.add(const Duration(minutes: 2)),
        ),
      );
      expect(again.inProgress, [isbn, third, otherIsbn]);

      final [finished] = await changesOf(
        () => device.listen(isbn, const Duration(minutes: 15)),
      );
      expect(finished.inProgress, [third, otherIsbn]);
      expect(finished.lastPlayed, otherIsbn);
    });

    test('a book without its download, and what to continue with', () async {
      final [change] = await changesOf(
        () => device.engine.handle(RemoveDownload(otherIsbn)),
      );
      expect(isbnsOf(change), [otherIsbn]);
      expect(change.books.single.download, isA<NotDownloaded>());
      expect(change.isbns, isNull);
      expect(change.lastPlayed, isbn);
    });

    test('what to continue with after a download', () async {
      final third = FakeLibroFm.isbn(3);
      device.libroFm.listenElsewhere(
        third,
        at: device.now.add(const Duration(minutes: 1)),
        track: 1,
      );
      await device.refresh();
      expect(device.offered, otherIsbn);
      final before = device.events.length;
      await device.download(third);
      // Not counting what the test asked for.
      final changes = device.events.skip(before).whereType<LibraryChanged>();
      expect(changes.last.lastPlayed, third);
    });

    test('the order without a book that is gone', () async {
      device.libroFm.books.removeAt(1);
      expect(
        (await changesOf(device.refresh)).single.isbns,
        // Still there while it is downloaded, but last.
        [isbn, FakeLibroFm.isbn(3), otherIsbn],
      );
      final [change] = await changesOf(
        () => device.engine.handle(RemoveDownload(otherIsbn)),
      );
      expect(change.isbns, [isbn, FakeLibroFm.isbn(3)]);
      expect(change.books, isEmpty);
    });

    test('new books and those that Libro.fm changed', () async {
      device.libroFm.books[2]['title'] = 'Another Title';
      device.libroFm.books.insert(0, {
        ...device.libroFm.books.first,
        'isbn': 9780000000099,
      });
      final [change] = await changesOf(device.refresh);
      expect(isbnsOf(change), ['9780000000099', FakeLibroFm.isbn(3)]);
      expect(change.books.last.title, 'Another Title');
      expect(change.isbns, [
        '9780000000099',
        isbn,
        otherIsbn,
        FakeLibroFm.isbn(3),
      ]);
    });

    test('the downloads that wait for a login', () async {
      final waiting = FakeLibroFm.isbn(3);
      device.engine.handle(DownloadBook(waiting));
      final [change] = await changesOf(() async {
        device.engine.handle(const SignOut());
        await device.next<LibraryChanged>();
      });
      expect(isbnsOf(change), [waiting]);
      expect(change.isbns, isNull);
    });

    test('all of them again to a new view', () {
      final before = device.events.length;
      device.engine.handle(const OpenLibrary(2));
      final loaded = device.events
          .skip(before)
          .whereType<LibraryLoaded>()
          .single;
      expect((loaded.viewId, loaded.books.length), (2, 3));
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
      expect(
        device.events.whereType<DownloadJobNeeded>().first.isRequested,
        isTrue,
      );
      expect(device.book(isbn).download, isA<DownloadWaiting>());
      expect(device.libroFm.requestsTo('/api/v12/download-manifest'), isEmpty);

      expect((await device.runJob()).retry, isFalse);
      expect(device.book(isbn).download, isA<Downloaded>());
      expect(device.book(otherIsbn).download, isA<Downloaded>());
      expect(file.readAsBytesSync(), device.libroFm.audio);
      expect(device.events.whereType<DownloadJobProgress>().last.percent, 100);
    });

    test('ask for a job again when the app is opened, if Android refused the '
        'first', () async {
      device.engine.handle(DownloadBook(isbn));
      // Started by Android without a screen, so it refuses what start asks for.
      device.restart();
      final before = device.events.length;
      Iterable<DownloadJobNeeded> asked() =>
          device.events.skip(before).whereType<DownloadJobNeeded>();
      device.engine.handle(const ResumeDownloads());
      // Asking for a permission here would lead to the app being opened again.
      expect(asked().single.isRequested, isFalse);

      // Not while there is one, or without anything to download.
      final ended = device.next<DownloadJobEnded>();
      device.startJob();
      await device.next<DownloadJobProgress>();
      device.engine.handle(const ResumeDownloads());
      await ended;
      device.engine.handle(const ResumeDownloads());
      expect(asked(), hasLength(1));
      expect(device.book(isbn).download, isA<Downloaded>());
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
        device.libroFm.requestsTo('/api/v12/download-manifest'),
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
      await device.next<LibraryChanged>();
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
      expect(await device.startOf(isbn), position);
    });

    test('are listed with their size', () async {
      await device.download(isbn);
      final loaded = device.next<DownloadsLoaded>();
      device.engine.handle(const OpenDownloads());
      final DownloadsLoaded(:downloads, :summary) = await loaded;
      expect(downloads.single.isbn, isbn);
      expect(downloads.single.size, '7 MB');
      expect(summary, '7 MB used, 64 GB free');

      final changed = device.next<DownloadsLoaded>();
      device.engine.handle(RemoveDownload(isbn));
      expect((await changed).downloads, isEmpty);
    });

    test('leave some space for the rest of the device', () async {
      device.freeSpace = 200 * 1000 * 1000;
      device.engine.handle(DownloadBook(isbn));
      expect((await device.runJob()).retry, isFalse);
      expect(
        device.book(isbn).download,
        const DownloadFailed(DownloadProblem.noSpace),
      );
      device.freeSpace = 250 * 1000 * 1000;
      await device.download(isbn);
    });

    test(
      'that finished right before the app stopped are not repeated',
      () async {
        device.engine.handle(DownloadBook(isbn));
        file
          ..createSync(recursive: true)
          ..writeAsBytesSync(device.libroFm.audio);
        device.restart();
        expect((await device.runJob()).retry, isFalse);
        expect(device.book(isbn).download, isA<Downloaded>());
        expect(
          device.libroFm.requests.where((r) => r.uri.host == 'files.test'),
          isEmpty,
        );
      },
    );

    test('leave no files behind that nobody can remove', () async {
      await device.download(isbn);
      final left = File('${device.folder.path}/books/$otherIsbn.part')
        ..writeAsBytesSync([1]);
      device.restart();
      await device.until(() => !left.existsSync());
      expect(device.audioFiles, ['$isbn.m4b']);
    });
  });

  group('playing:', () {
    setUp(() async {
      await device.signIn();
      await device.download(isbn);
    });

    test('starts at the beginning, and where the listener was after a restart '
        'without a network', () async {
      expect(await device.startOf(isbn), Duration.zero);

      // In the second track.
      const position = Duration(minutes: 7, seconds: 3, milliseconds: 21);
      device.listen(isbn, position);
      expect(device.database.readProgress(isbn)?.position, (
        track: 1,
        offset: const Duration(minutes: 2, seconds: 3, milliseconds: 21),
      ));

      device.libroFm.isReachable = false;
      device.restart();
      expect(await device.startOf(isbn), position);
    });

    test('says when the file is gone', () async {
      File('${device.folder.path}/books/${device.audioFiles.single}')
          .deleteSync();
      final missing = device.next<AudioMissing>();
      device.engine.handle(PlayBook(isbn));
      expect((await missing).isbn, isbn);
    });

    test('a book whose file is gone can be downloaded again, and keeps its '
        'position', () async {
      const position = Duration(minutes: 1);
      device.listen(isbn, position);
      File('${device.folder.path}/books/$isbn.m4b').deleteSync();
      device.engine.handle(PlayBook(isbn));
      await device.next<LibraryChanged>();
      expect(device.events.whereType<PlaybackReady>(), isEmpty);
      expect(device.book(isbn).download, isA<NotDownloaded>());

      await device.download(isbn);
      expect(await device.startOf(isbn), position);
    });

    test('has the chapters and the cover', () async {
      device.engine.handle(WantCovers([device.book(isbn).coverUrl!]));
      await device.next<CoverReady>();
      final item = await device.play(isbn, from: const Duration(minutes: 5));
      expect(item.start, const Duration(minutes: 5));
      expect(item.chapters.map((c) => (c.title, c.start.inMinutes)), [
        ('Opening Credits', 0),
        ('Track 2', 5),
        ('Track 3', 10),
      ]);
      expect(File(item.coverPath!).existsSync(), isTrue);
    });

    test('only the last book that was tapped starts', () async {
      await device.download(otherIsbn);
      device.restart();
      device.libroFm.isStateSlow = true;
      device.engine.handle(PlayBook(isbn));
      await pumpEventQueue();
      device.libroFm.isStateSlow = false;
      expect((await device.play(otherIsbn)).isbn, otherIsbn);
      // The first one gives up waiting.
      device.pass(const Duration(seconds: 2));
      await pumpEventQueue();
      expect(device.events.whereType<PlaybackReady>(), hasLength(1));
    });

    test('tells Android what to continue with', () async {
      Future<PlaybackItem?> find() async {
        final found = device.next<LastPlayedFound>();
        device.engine.handle(const FindLastPlayed());
        return (await found).item;
      }

      expect(await find(), isNull);
      device.listen(
        isbn,
        const Duration(minutes: 7),
        time: device.ago(const Duration(hours: 1)),
      );
      device
        ..libroFm.isReachable = false
        ..restart();
      final item = await find();
      expect(item?.isbn, isbn);
      expect(item?.start, const Duration(minutes: 7));

      // Another device went on since.
      device
        ..libroFm.isReachable = true
        ..libroFm.listenElsewhere(
          isbn,
          at: device.ago(const Duration(minutes: 1)),
          track: 2,
        )
        ..restart();
      expect((await find())?.start, const Duration(minutes: 10));
    });
  });

  group('when a position cannot be saved,', () {
    const minutes7 = Duration(minutes: 7);
    const untilRetry = Duration(seconds: 5);
    void onDatabase(String sql) => sqlite3.open('${device.folder.path}/roam.db')
      ..execute(sql)
      ..close();
    // As a full disk does.
    void breakDatabase() => onDatabase('''
      CREATE TRIGGER full BEFORE INSERT ON positions
      BEGIN SELECT RAISE(FAIL, 'full'); END;
      CREATE TRIGGER full_too BEFORE UPDATE ON positions
      BEGIN SELECT RAISE(FAIL, 'full'); END
    ''');
    void repairDatabase() =>
        onDatabase('DROP TRIGGER full; DROP TRIGGER full_too');
    DateTime ago(Duration duration) => device.ago(duration);
    List<bool> saved() => [
      for (final event in device.events.whereType<ProgressSaveChanged>())
        event.isWorking,
    ];

    setUp(() async {
      await device.signIn();
      await device.download(isbn);
      device.listen(
        isbn,
        const Duration(minutes: 1),
        time: ago(const Duration(hours: 1)),
      );
      breakDatabase();
    });

    test('says so once, until it works again', () {
      device
        ..listen(isbn, const Duration(minutes: 2), isPlaying: true)
        ..listen(isbn, const Duration(minutes: 3), isPlaying: true);
      expect(saved(), [false]);
      repairDatabase();
      device.listen(isbn, const Duration(minutes: 4), isPlaying: true);
      expect(saved(), [false, true]);
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 4),
      );
    });

    test('continues from there and not from the last saved one', () async {
      device.listen(isbn, minutes7);
      expect(await device.startOf(isbn), minutes7);
    });

    test('tries again by itself, also after pausing', () async {
      device
        ..listen(isbn, minutes7, isPlaying: true)
        ..listen(isbn, minutes7);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      expect(device.database.readProgress(isbn)?.time, minutes7);
      // Libro.fm gets it as usual.
      await device.untilSent(() => device.remote(isbn) == (1, 120.0));
    });

    test('saves it after its download was removed to get space', () async {
      device
        ..listen(isbn, minutes7)
        ..engine.handle(RemoveDownload(isbn));
      expect(device.database.readProgress(isbn)?.position.track, 0);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      expect(device.database.readProgress(isbn)?.position, (
        track: 1,
        offset: const Duration(minutes: 2),
      ));
    });

    test('also says so for a mark, and keeps both', () async {
      device
        ..listen(isbn, minutes7)
        ..engine.handle(SetFinished(isbn, isFinished: true));
      expect(saved(), [false]);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      final progress = device.database.readProgress(isbn);
      expect(progress?.time, minutes7);
      expect(progress?.isFinished, isTrue);
    });

    test('does not offer a book that was only archived and brought '
        'back', () async {
      repairDatabase();
      await device.download(otherIsbn);
      breakDatabase();
      device.engine
        ..handle(SetArchived(otherIsbn, isArchived: true))
        ..handle(SetArchived(otherIsbn, isArchived: false));
      final found = device.next<LastPlayedFound>();
      device.engine.handle(const FindLastPlayed());
      expect((await found).item?.isbn, isbn);
    });

    test('keeps what was archived, also when listening goes on', () async {
      device.engine
        ..handle(SetArchived(isbn, isArchived: true))
        ..handle(SetFinished(isbn, isFinished: true));
      // Playing it again only changes that it is finished.
      final item = await device.play(isbn, from: Duration.zero);
      expect(item.start, Duration.zero);
      device
        ..listen(isbn, Duration.zero, isPlaying: true)
        ..listen(isbn, minutes7);
      final found = device.next<LastPlayedFound>();
      device.engine.handle(const FindLastPlayed());
      expect((await found).item, isNull);

      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      expect(device.book(isbn).isArchived, isTrue);
      final progress = device.database.readProgress(isbn);
      expect(progress?.time, minutes7);
      expect(progress?.isFinished, isFalse);
      await device.untilSent(() => device.remote(isbn) == (1, 120.0));
      expect(device.libroFm.states[isbn]?['hidden'], isTrue);
    });

    test('says which command failed, so none is lost silently', () async {
      repairDatabase();
      device.engine.handle(AddBookmark('b', isbn, const Duration(minutes: 1)));
      onDatabase('''
        CREATE TRIGGER no_note BEFORE INSERT ON bookmarks
        BEGIN SELECT RAISE(FAIL, 'full'); END;
        CREATE TRIGGER no_download BEFORE INSERT ON downloads
        BEGIN SELECT RAISE(FAIL, 'full'); END;
        CREATE TRIGGER no_removal BEFORE DELETE ON downloads
        BEGIN SELECT RAISE(FAIL, 'full'); END
      ''');
      final before = device.events.length;
      device.engine
        ..handle(const EditBookmark('b', 'Good'))
        ..handle(DownloadBook(otherIsbn))
        ..handle(RemoveDownload(isbn));
      final failed = device.events
          .skip(before)
          .whereType<CommandFailed>()
          .toList();
      expect(
        [for (final event in failed) event.command.runtimeType],
        [EditBookmark, DownloadBook, RemoveDownload],
      );
      expect(failed.first.reason, startsWith('SqliteException'));
      // Which makes space, whatever the database says.
      expect(device.audioFiles, isEmpty);

      onDatabase('DROP TRIGGER no_note; DROP TRIGGER no_removal');
      device.engine.handle(failed.first.command);
      expect(device.bookmarks(isbn).single.note, 'Good');
      device.engine.handle(failed.last.command);
      expect(device.book(isbn).download, isA<NotDownloaded>());
    });

    test('forgets a download whose file is gone when it starts', () async {
      repairDatabase();
      File('${device.folder.path}/books/${device.audioFiles.single}')
          .deleteSync();
      device.restart();
      await device.until(
        () => device.database.readBook(isbn)?.download == null,
      );
      expect(device.book(isbn).progress, isNotNull);
    });

    test('knows that a finished book is played again', () async {
      repairDatabase();
      device.listen(isbn, const Duration(minutes: 15));
      breakDatabase();
      expect(await device.startOf(isbn), Duration.zero);
      device
        ..listen(isbn, Duration.zero, isPlaying: true)
        ..listen(isbn, const Duration(seconds: 61), isPlaying: true)
        ..listen(isbn, minutes7);
      // Not over again.
      expect(await device.startOf(isbn), minutes7);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      expect(device.book(isbn).progress?.text, '8 min left');
    });

    test('knows about a mark', () async {
      repairDatabase();
      device.listen(isbn, const Duration(minutes: 14, seconds: 30));
      device.engine.handle(SetFinished(isbn, isFinished: true));
      breakDatabase();
      device.engine.handle(SetFinished(isbn, isFinished: false));
      // Only a finished book would start over.
      expect(
        await device.startOf(isbn),
        const Duration(minutes: 14, seconds: 30),
      );
    });

    test('offers the book that was played last to a headset', () async {
      repairDatabase();
      await device.download(otherIsbn);
      breakDatabase();
      device.listen(otherIsbn, minutes7);
      Future<PlaybackItem?> find() async {
        final found = device.next<LastPlayedFound>();
        device.engine.handle(const FindLastPlayed());
        return (await found).item;
      }

      expect((await find())?.isbn, otherIsbn);
      device.listen(otherIsbn, const Duration(minutes: 15));
      expect((await find())?.isbn, isbn);
    });

    test('offers another book if the last one cannot be continued', () async {
      repairDatabase();
      await device.download(otherIsbn);
      device.listen(
        otherIsbn,
        minutes7,
        time: ago(const Duration(minutes: 30)),
      );
      breakDatabase();
      Future<String?> find() async {
        final found = device.next<LastPlayedFound>();
        device.engine.handle(const FindLastPlayed());
        return (await found).item?.isbn;
      }

      expect(await find(), otherIsbn);
      device.engine.handle(SetFinished(otherIsbn, isFinished: true));
      expect(await find(), isbn);
      device.engine.handle(SetFinished(otherIsbn, isFinished: false));
      device.listen(isbn, minutes7);
      device.engine.handle(RemoveDownload(isbn));
      expect(await find(), otherIsbn);
    });

    test('counts it as lost with the account', () async {
      repairDatabase();
      await device.refresh();
      int count() {
        device.engine.handle(const CountUnsynced());
        return (device.events.last as UnsyncedCounted).positions;
      }

      expect(count(), 0);
      device.listen(isbn, const Duration(minutes: 2));
      expect(count(), 1);
      breakDatabase();
      // The same book.
      device.listen(isbn, minutes7);
      expect(count(), 1);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      await device.refresh();
      expect(count(), 0);
      breakDatabase();
      device.listen(isbn, const Duration(minutes: 8));
      expect(count(), 1);
    });

    test('still continues where another device was', () async {
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 5)),
        track: 2,
      );
      device.restart();
      expect(await device.startOf(isbn), const Duration(minutes: 10));
      expect(saved(), [false]);
      // Only opening it isn't listening.
      device.listen(isbn, const Duration(minutes: 10));
      device.libroFm.requests.clear();
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
      expect(device.database.countUnsynced(), 0);
    });

    test('hears the same twice without losing what came after', () async {
      // The clock of this device is behind.
      device.libroFm.listenElsewhere(
        isbn,
        at: device.now.add(const Duration(hours: 1)),
        track: 2,
      );
      device.restart();
      expect(await device.startOf(isbn), const Duration(minutes: 10));
      device.listen(isbn, const Duration(minutes: 12));
      final ended = device.next<RefreshEnded>();
      device.engine.handle(const RefreshLibrary());
      await ended;
      expect(await device.startOf(isbn), const Duration(minutes: 12));
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      await device.untilSent(() => device.remote(isbn) == (2, 120.0));
    });

    test('goes on from where another device was', () async {
      device.listen(isbn, minutes7, time: ago(const Duration(minutes: 10)));
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 5)),
        track: 2,
      );
      device.engine.handle(PlayBook(isbn));
      await device.next<PlaybackReady>();
      device.restart();
      expect(await device.startOf(isbn), const Duration(minutes: 10));
      device.listen(isbn, const Duration(minutes: 12));
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      await device.untilSent(() => device.remote(isbn) == (2, 120.0));
    });

    test('does not take a book that is only open for listening', () async {
      device.listen(isbn, minutes7, time: ago(const Duration(minutes: 10)));
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 5)),
        track: 2,
      );
      // Such as before another book is played.
      device.listen(isbn, minutes7);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      await device.refresh();
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
      expect(device.remote(isbn), (2, 0));
    });

    test('does not go to an older place of another device', () async {
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 5)),
        track: 2,
      );
      device.listen(isbn, minutes7);
      repairDatabase();
      final before = device.events.length;
      await device.refresh();
      expect(device.events.skip(before).whereType<PositionMoved>(), isEmpty);
      expect(device.database.readProgress(isbn)?.time, minutes7);
      expect(device.remote(isbn), (1, 120.0));
    });

    test('a mark does not take the listener back', () async {
      device.engine.handle(SetFinished(isbn, isFinished: true));
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 5)),
        track: 2,
      );
      repairDatabase();
      await device.refresh();
      final progress = device.database.readProgress(isbn);
      expect(progress?.time, const Duration(minutes: 10));
      expect(progress?.isFinished, isTrue);
      expect(device.remote(isbn), (2, 0.0));
      expect(device.libroFm.states[isbn]?['finished'], isTrue);
    });

    test('keeps a mark that is later than another device, but not the place '
        'from before', () async {
      device.listen(isbn, minutes7, time: ago(const Duration(minutes: 10)));
      device.engine.handle(SetFinished(isbn, isFinished: true));
      // As if a refresh had saved it a moment before.
      repairDatabase();
      device.database.replaceProgress({
        isbn: storedProgress(
          at: ago(const Duration(minutes: 5)),
          track: 2,
          time: const Duration(minutes: 10),
          duration: const Duration(minutes: 15),
          movedAt: ago(const Duration(minutes: 5)),
        ),
      });
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      final progress = device.database.readProgress(isbn);
      expect(progress?.time, const Duration(minutes: 10));
      expect(progress?.isFinished, isTrue);
    });

    test('does not tell Libro.fm the same again and again', () async {
      device
        ..listen(isbn, minutes7)
        ..pass(const Duration(seconds: 4));
      final sent = device.libroFm.requestsTo('/api/v12/library/sync_library');
      await device.until(() => sent.isNotEmpty);
      // Tries to save it again and again.
      device.pass(const Duration(minutes: 1));
      await pumpEventQueue();
      expect(sent, hasLength(1));
    });

    test('saves it although the clock is behind', () async {
      repairDatabase();
      device.libroFm.listenElsewhere(
        isbn,
        at: device.now.add(const Duration(hours: 1)),
        track: 0,
      );
      await device.refresh();
      breakDatabase();
      device.listen(isbn, minutes7);
      repairDatabase();
      device.pass(untilRetry);
      expect(saved().last, isTrue);
      expect(device.database.readProgress(isbn)?.time, minutes7);
    });

    test('does not replace what another device did later', () async {
      device.listen(
        isbn,
        minutes7,
        time: device.ago(const Duration(minutes: 1)),
      );
      repairDatabase();
      device.libroFm.listenElsewhere(isbn, at: device.now, track: 2);
      await device.refresh();
      expect(saved(), [false, true]);
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
      expect(device.remote(isbn), (2, 0));
    });
  });

  group('speed:', () {
    setUp(() async {
      await device.signIn();
      await device.download(isbn);
      await device.download(otherIsbn);
    });

    test('is remembered for each book, and the others have the one from the '
        'settings', () async {
      const settings = Settings(
        speed: 200,
        skipBack: Duration(seconds: 10),
        skipForward: Duration(seconds: 45),
      );
      device.listen(isbn, const Duration(minutes: 3));
      device.engine
        ..handle(SetSpeed(isbn, 150))
        ..handle(const ChangeSettings(settings));
      expect(device.book(isbn).progress?.text, '8 min left');
      expect(device.book(isbn).progress?.percent, 20);
      expect(device.book(isbn).ownSpeed, 150);
      expect(device.book(otherIsbn).ownSpeed, isNull);

      device.restart();
      expect(
        device.events.whereType<SettingsChanged>().single.settings,
        settings,
      );
      final own = await device.play(isbn);
      expect((own.speed, own.hasOwnSpeed), (150, true));
      // It doesn't change where the listener is.
      expect(own.start, const Duration(minutes: 3));
      final other = await device.play(otherIsbn);
      expect((other.speed, other.hasOwnSpeed), (200, false));
    });

    test('shows how long the others take after it changed', () {
      device.listen(isbn, const Duration(minutes: 5));
      final before = device.events.length;
      device.engine.handle(const ChangeSettings(Settings(speed: 200)));
      final changed = device.events
          .skip(before)
          .whereType<LibraryChanged>()
          .single;
      expect(changed.books.single.isbn, isbn);
      expect(changed.books.single.progress?.text, '5 min left');
    });
  });

  group('bookmarks:', () {
    const minutes7 = Duration(minutes: 7);
    DateTime ago(Duration duration) => device.ago(duration);

    setUp(() async {
      await device.signIn();
      await device.download(isbn);
    });

    test('are saved with their chapter, and can be changed', () {
      device.engine
        ..handle(AddBookmark('b', isbn, minutes7))
        ..handle(AddBookmark('a', isbn, const Duration(minutes: 1)))
        ..handle(const EditBookmark('b', 'Good'));
      device.restart();
      final [first, second] = device.bookmarks(isbn);
      expect(
        (first.id, first.chapter, first.note),
        ('a', 'Opening Credits', ''),
      );
      expect(second.chapter, 'Track 2');
      expect(second.offset, const Duration(minutes: 2));
      expect(second.time, minutes7);
      expect(second.note, 'Good');
      expect(device.bookmarks(otherIsbn), isEmpty);

      device.engine.handle(const DeleteBookmark('a'));
      expect(device.bookmarks(isbn).single.id, 'b');
      device.engine.handle(const CountUnsynced());
      expect((device.events.last as UnsyncedCounted).bookmarks, 1);
    });

    test('say so when they cannot be saved', () {
      final before = device.events.length;
      device.engine.handle(AddBookmark('a', otherIsbn, minutes7));
      sqlite3.open('${device.folder.path}/roam.db')
        ..execute('DROP TABLE bookmarks')
        ..close();
      device.engine.handle(AddBookmark('b', isbn, minutes7));
      expect(
        device.events
            .skip(before)
            .whereType<BookmarkNotSaved>()
            .map((event) => event.id),
        ['a', 'b'],
      );
    });

    test('stay when the download is removed', () async {
      device.engine.handle(AddBookmark('a', isbn, const Duration(minutes: 1)));
      final before = device.bookmarks(isbn);
      device.engine.handle(RemoveDownload(isbn));
      expect(device.bookmarks(isbn), before);
      await device.download(isbn);
      expect(device.bookmarks(isbn), before);
    });

    test('have the last place where the sleep timer paused first', () {
      device.engine
        ..handle(AddBookmark('a', isbn, const Duration(minutes: 1)))
        ..handle(SaveSleepStop(isbn, minutes7))
        ..handle(SaveSleepStop(isbn, const Duration(minutes: 11)));
      final [stop, bookmark] = device.bookmarks(isbn);
      expect(stop.isSleepStop, isTrue);
      expect(stop.time, const Duration(minutes: 11));
      expect(bookmark.isSleepStop, isFalse);
      // Nobody would miss it.
      device.engine.handle(const CountUnsynced());
      expect((device.events.last as UnsyncedCounted).bookmarks, 1);
    });

    test('of Libro.fm are there too, and can be played once the book is '
        'downloaded', () async {
      device.libroFm
        ..bookmarkElsewhere(
          isbn,
          'x',
          track: 1,
          seconds: 2.5,
          at: ago(const Duration(days: 1)),
          note: 'Hm',
        )
        ..bookmarkElsewhere(
          otherIsbn,
          'y',
          track: 0,
          seconds: 7,
          at: ago(const Duration(days: 1)),
        )
        // The audio was replaced since.
        ..bookmarkElsewhere(
          otherIsbn,
          'z',
          track: 128,
          at: ago(const Duration(days: 1)),
        );
      await device.refresh();
      final here = device.bookmarks(isbn).single;
      expect(here.time, const Duration(minutes: 5, milliseconds: 2500));
      expect(here.note, 'Hm');

      final [there, _] = device.bookmarks(otherIsbn);
      expect(there.time, isNull);
      expect((there.chapter, there.offset.inSeconds), ('Track 1', 7));
      await device.download(otherIsbn);
      final [found, lost] = device.bookmarks(otherIsbn);
      expect((found.chapter, found.time?.inSeconds), ('Opening Credits', 7));
      expect((lost.chapter, lost.time), ('Track 129', null));
      // Those aren't lost with the account.
      device.engine.handle(const CountUnsynced());
      expect((device.events.last as UnsyncedCounted).bookmarks, 0);
    });

    test('of Libro.fm follow what happens there, and keep what was changed '
        'here', () async {
      final yesterday = ago(const Duration(days: 1));
      for (final id in ['deleted', 'edited', 'left', 'removed']) {
        device.libroFm.bookmarkElsewhere(isbn, id, track: 1, at: yesterday);
      }
      await device.refresh();
      device.engine
        ..handle(AddBookmark('own', isbn, minutes7))
        ..handle(const EditBookmark('edited', 'Mine'))
        ..handle(const DeleteBookmark('deleted'));
      Map<String, String> notes() => {
        for (final bookmark in device.bookmarks(isbn))
          bookmark.id: bookmark.note,
      };
      const kept = {'edited': 'Mine', 'left': '', 'own': ''};
      expect(notes(), {...kept, 'removed': ''});
      device.engine.handle(const CountUnsynced());
      expect((device.events.last as UnsyncedCounted).bookmarks, 2);

      device.libroFm.bookmarks[isbn]!.removeWhere(
        (b) => b['uuid'] == 'removed',
      );
      await device.refresh();
      expect(notes(), kept);

      // A later change there is the one that counts.
      device.libroFm.bookmarkElsewhere(
        isbn,
        'edited',
        track: 2,
        at: device.now,
        note: 'Theirs',
      );
      await device.refresh();
      expect(notes(), {...kept, 'edited': 'Theirs'});

      // One with a note from here stays, although it is gone there.
      device.engine.handle(const EditBookmark('edited', 'Mine again'));
      device.libroFm.bookmarks.clear();
      await device.refresh();
      expect(notes(), {'edited': 'Mine again', 'own': ''});

      // Writing a note about a deleted one brings it back.
      device.engine.handle(const DeleteBookmark('edited'));
      expect(notes(), {'own': ''});
      device.engine.handle(const EditBookmark('edited', 'After all'));
      expect(notes(), {'edited': 'After all', 'own': ''});
    });
  });

  group('syncing:', () {
    const minutes5 = Duration(minutes: 5);
    const minutes7 = Duration(minutes: 7);
    DateTime ago(Duration duration) => device.ago(duration);

    setUp(() async {
      await device.signIn();
      await device.download(isbn);
    });

    /// Makes the position look like one of a version without sync.
    void makeOld() => sqlite3.open('${device.folder.path}/roam.db')
      ..execute('UPDATE positions SET is_before_sync = 1')
      ..close();

    test('Libro.fm hears about it after pausing', () async {
      device.listen(isbn, minutes7);
      device.pass(const Duration(seconds: 1));
      await pumpEventQueue();
      expect(device.libroFm.states, isEmpty);
      await device.untilSent(() => device.remote(isbn) == (1, 120.0));
      expect(device.libroFm.states[isbn]?['finished'], isFalse);
    });

    test('Libro.fm hears about it later when there was no network', () async {
      device.libroFm.isReachable = false;
      device.listen(isbn, minutes7);
      // Android has to call again.
      final notSaved = device.next<PositionsNotSaved>();
      device.pass(const Duration(seconds: 2));
      await notSaved;
      device.engine.handle(const CountUnsynced());
      expect((device.events.last as UnsyncedCounted).positions, 1);

      device.restart();
      await device.next<RefreshEnded>(since: 0);
      device.libroFm.isReachable = true;
      await device.refresh();
      expect(device.remote(isbn), (1, 120.0));
      device.engine.handle(const CountUnsynced());
      expect((device.events.last as UnsyncedCounted).positions, 0);
    });

    test('continues where another device was', () async {
      device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 1)),
        track: 2,
        seconds: 1.5,
      );
      device.restart();
      final moved = device.next<PositionMoved>();
      expect(
        await device.startOf(isbn),
        const Duration(minutes: 10, milliseconds: 1500),
      );
      expect((await moved).isbn, isbn);
      expect(device.book(isbn).progress?.text, '4 min left');
      expect(device.database.countUnsynced(), 0);
    });

    test('shows what another device did, also without the audio', () async {
      final at = ago(const Duration(minutes: 1));
      device.libroFm
        ..listenElsewhere(isbn, at: at, track: 1)
        ..listenElsewhere(otherIsbn, at: at, track: 1);
      await device.refresh();
      expect(device.book(isbn).progress?.text, '10 min left');
      expect(device.book(otherIsbn).progress?.text, 'Started');
      // Then the tracks are known.
      await device.download(otherIsbn);
      expect(device.book(otherIsbn).progress?.text, '10 min left');
    });

    test('an older change of another device does not matter', () async {
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(hours: 1)),
        track: 2,
      );
      device.listen(isbn, minutes5);
      await device.refresh();
      expect(await device.startOf(isbn), minutes5);
      expect(device.remote(isbn), (1, 0.0));
    });

    test(
      'opening a book does not replace what another device does later',
      () async {
        device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
        await device.refresh();
        device.libroFm.listenElsewhere(
          isbn,
          at: ago(const Duration(minutes: 1)),
          track: 2,
        );
        // The player sends its position whenever anything about it changes.
        device.listen(isbn, minutes5 + const Duration(milliseconds: 100));
        await device.refresh();
        expect(device.remote(isbn), (2, 0));
        expect(await device.startOf(isbn), const Duration(minutes: 10));
      },
    );

    test('a book does not jump while it plays', () async {
      device
        ..listen(
          isbn,
          minutes5,
          isPlaying: true,
          time: ago(const Duration(minutes: 2)),
        )
        ..libroFm.listenElsewhere(
          isbn,
          at: ago(const Duration(minutes: 1)),
          track: 0,
        );
      final before = device.events.length;
      await device.refresh();
      expect(device.events.skip(before).whereType<PositionMoved>(), isEmpty);
      device.listen(isbn, minutes7);
      await device.refresh();
      expect(device.remote(isbn), (1, 120.0));
    });

    test('a headset does not take the listener back', () async {
      device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
      await device.refresh();
      device.restart();
      await device.next<RefreshEnded>(since: 0);
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 1)),
        track: 2,
      );
      // As if the last answer was a while ago.
      device.restart();
      final moved = device.next<PositionMoved>(where: (e) => e.evenIfPlaying);
      // The player starts by itself, and goes on while Libro.fm is asked.
      device
        ..listen(isbn, minutes5, isPlaying: true)
        ..listen(isbn, minutes5 + const Duration(seconds: 1), isPlaying: true);
      expect((await moved).position, const Duration(minutes: 10));
      expect(device.remote(isbn), (2, 0));
      device.listen(isbn, const Duration(minutes: 11), isPlaying: true);
      device.listen(isbn, const Duration(minutes: 11));
      await device.refresh();
      expect(device.remote(isbn), (2, 60.0));
    });

    test('what is played while Libro.fm is asked is not lost', () async {
      device.listen(isbn, minutes5);
      device
        ..libroFm.isReachable = false
        ..restart()
        ..listen(isbn, minutes5, isPlaying: true)
        ..listen(isbn, minutes7);
      await device.until(
        () => device.database.readProgress(isbn)?.time == minutes7,
      );
    });

    test('marking a book does not take the listener back', () async {
      device
        ..listen(isbn, minutes5, time: ago(const Duration(hours: 1)))
        ..listen(otherIsbn, minutes5);
      await device.refresh();
      device.libroFm
        ..listenElsewhere(isbn, at: ago(const Duration(minutes: 1)), track: 2)
        ..listenElsewhere(
          otherIsbn,
          at: ago(const Duration(minutes: 1)),
          track: 1,
          seconds: 7,
        );
      device.engine
        ..handle(SetFinished(isbn, isFinished: true))
        // This was never played here.
        ..handle(SetFinished(otherIsbn, isFinished: true));
      await device.untilSent(
        () =>
            device.libroFm.states[isbn]?['finished'] == true &&
            device.libroFm.states[otherIsbn]?['finished'] == true,
      );
      expect(device.remote(isbn), (2, 0.0));
      expect(device.remote(otherIsbn), (1, 7.0));
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
    });

    test('marking a book does not make an older position new', () async {
      device.listen(isbn, minutes5, time: ago(const Duration(hours: 2)));
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(hours: 1)),
        track: 2,
      );
      device.engine.handle(SetFinished(isbn, isFinished: true));
      await device.untilSent(
        () => device.libroFm.states[isbn]?['finished'] == true,
      );
      expect(device.remote(isbn), (2, 0.0));
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
    });

    test('an old answer does not take a marked book back', () async {
      device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
      await device.refresh();
      final old = {...device.libroFm.states[isbn]!};
      device.listen(isbn, minutes7);
      await device.refresh();
      device.engine.handle(SetFinished(isbn, isFinished: true));
      // Libro.fm needs a moment to know the new position everywhere.
      device.libroFm.states[isbn] = old;
      await device.refresh();
      expect(device.database.readProgress(isbn)?.time, minutes7);
      expect(device.remote(isbn), (1, 120.0));
      expect(device.libroFm.states[isbn]?['finished'], isTrue);
    });

    test(
      'a headset does not replace a place that the audio does not have',
      () async {
        device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
        await device.refresh();
        device.libroFm.listenElsewhere(
          isbn,
          at: ago(const Duration(minutes: 1)),
          track: 128,
        );
        device.restart();
        final lost = device.next<PositionLost>();
        device
          ..listen(isbn, minutes5, isPlaying: true)
          ..listen(
            isbn,
            minutes5 + const Duration(seconds: 5),
            isPlaying: true,
          );
        await lost;
        // Until it is paused, and when it is started once more.
        final again = device.next<PositionLost>();
        device
          ..listen(isbn, minutes7)
          ..listen(isbn, minutes7, isPlaying: true);
        await again;
        await device.refresh();
        expect(device.remote(isbn), (128, 0));

        // Now they chose.
        await device.play(isbn, from: minutes7);
        device.listen(isbn, minutes7);
        await device.refresh();
        expect(device.remote(isbn), (1, 120.0));
      },
    );

    test('a book finished elsewhere without a position keeps the one that is '
        'here', () async {
      await device.download(otherIsbn);
      final hourAgo = ago(const Duration(hours: 1));
      device.listen(otherIsbn, minutes7, time: hourAgo);
      makeOld();
      device.listen(isbn, minutes7, time: hourAgo);
      for (final isbn in [isbn, otherIsbn]) {
        device.libroFm.listenElsewhere(
          isbn,
          at: ago(const Duration(minutes: 1)),
          finished: true,
        );
      }
      await device.refresh();
      for (final isbn in [isbn, otherIsbn]) {
        expect(device.database.readProgress(isbn)?.time, minutes7);
        expect(device.book(isbn).progress?.isFinished, isTrue);
        expect(device.remote(isbn), (1, 120.0));
        expect(device.libroFm.states[isbn]?['finished'], isTrue);
      }
    });

    test('playing a book before Libro.fm was asked about it does not take the '
        'listener back', () async {
      // As right after an update of the app.
      sqlite3.open('${device.folder.path}/roam.db')
        ..execute('UPDATE books SET is_hidden = NULL')
        ..close();
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(days: 1)),
        track: 2,
      );
      device.listen(isbn, const Duration(seconds: 5));
      await device.refresh();
      expect(device.remote(isbn), (2, 0));
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
    });

    test('a change during an update is sent right after it', () async {
      device.listen(isbn, minutes5);
      device.engine.handle(const RefreshLibrary());
      await device.until(
        () => device.libroFm
            .requestsTo('/api/v12/library/sync_library')
            .isNotEmpty,
      );
      device.listen(isbn, minutes7);
      await device.untilSent(() => device.remote(isbn) == (1, 120.0));
    });

    test('a book that does not start is not taken for playing', () async {
      await device.download(otherIsbn);
      device
        ..listen(isbn, minutes5, isPlaying: true)
        ..listen(otherIsbn, Duration.zero);
      device.libroFm.listenElsewhere(
        isbn,
        at: device.now.add(const Duration(minutes: 1)),
        track: 2,
      );
      await device.refresh();
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
    });

    test('ignores what the player says after its tracks are gone', () async {
      device
        ..listen(isbn, minutes5)
        ..engine.handle(RemoveDownload(isbn))
        ..listen(isbn, minutes7, isPlaying: true)
        ..listen(isbn, minutes7);
      await device.refresh();
      expect(device.remote(isbn), (1, 0.0));
    });

    test('does not show a book that was hidden a moment ago', () async {
      device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
      await device.refresh();
      device.restart();
      await device.next<RefreshEnded>(since: 0);
      device.restart();
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 1)),
        track: 1,
        hidden: true,
      );
      await device.play(isbn);
      device.listen(isbn, minutes7);
      await device.untilSent(() => device.remote(isbn) == (1, 120.0));
      expect(device.libroFm.states[isbn]?['hidden'], isTrue);
    });

    test('going to the end by mistake does not lose the place', () async {
      device
        ..listen(isbn, minutes7)
        ..listen(isbn, const Duration(minutes: 15))
        ..listen(isbn, minutes7);
      expect(await device.startOf(isbn), minutes7);
      // Also when it was marked by mistake.
      device.engine.handle(SetFinished(isbn, isFinished: true));
      expect(await device.startOf(isbn), minutes7);
    });

    test('a rejected position is replaced by the newer one', () async {
      device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
      // Libro.fm gets this between the refresh and the update.
      await device.untilSent(() {
        device.libroFm.listenElsewhere(
          isbn,
          at: ago(const Duration(minutes: 1)),
          track: 2,
        );
        return device.database.countUnsynced() == 0;
      });
      expect(device.remote(isbn), (2, 0));
      expect(
        device.database.readProgress(isbn)?.time,
        const Duration(minutes: 10),
      );
    });

    test('works although the clock is behind', () async {
      device.libroFm.listenElsewhere(
        isbn,
        at: device.now.add(const Duration(hours: 1)),
        track: 0,
      );
      await device.refresh();
      device.listen(isbn, minutes7);
      await device.refresh();
      expect(device.remote(isbn), (1, 120.0));
    });

    test('keeps a hidden book hidden', () async {
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(hours: 1)),
        track: 0,
        hidden: true,
      );
      await device.refresh();
      device.listen(isbn, minutes7);
      await device.refresh();
      expect(device.remote(isbn), (1, 120.0));
      expect(device.libroFm.states[isbn]?['hidden'], isTrue);
    });

    test('Libro.fm is right if it was further along before the sync', () async {
      device.listen(isbn, minutes5);
      makeOld();
      device.restart();
      // Older, since this app was only tried for a moment.
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(days: 1)),
        track: 2,
      );
      expect(await device.startOf(isbn), const Duration(minutes: 10));
      await device.refresh();
      expect(device.remote(isbn), (2, 0));
    });

    test(
      'this device is right if it was further along before the sync',
      () async {
        device.listen(isbn, minutes7);
        makeOld();
        device.libroFm.listenElsewhere(
          isbn,
          at: device.now.add(const Duration(minutes: 1)),
          track: 1,
          seconds: 3,
        );
        device.restart();
        await device.refresh();
        await device.untilSent(() => device.remote(isbn) == (1, 120.0));
        expect(await device.startOf(isbn), minutes7);
      },
    );

    test('a position from before the sync does not make a finished book '
        'unfinished', () async {
      device.listen(isbn, minutes7);
      makeOld();
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(days: 1)),
        track: 0,
        finished: true,
      );
      device.restart();
      await device.refresh();
      expect(device.book(isbn).progress?.isFinished, isTrue);
      expect(device.libroFm.states[isbn]?['finished'], isTrue);
    });

    test('does not hold up playing for long', () async {
      device.listen(isbn, minutes5);
      device.restart();
      device.libroFm.isStateSlow = true;
      final start = device.startOf(isbn);
      await pumpEventQueue();
      device.pass(const Duration(seconds: 2));
      expect(await start, minutes5);
      // And not again for each tap.
      expect(await device.startOf(isbn), minutes5);
    });

    test('asks what to do if the audio does not have the position', () async {
      device.libroFm.listenElsewhere(
        isbn,
        at: ago(const Duration(minutes: 1)),
        track: 128,
      );
      device.restart();
      final lost = device.next<PositionLost>();
      device.engine.handle(PlayBook(isbn));
      expect((await lost).chapters, hasLength(3));
      expect(device.events.whereType<PlaybackReady>(), isEmpty);
      expect(device.book(isbn).progress?.text, 'Started');
      await device.refresh();
      expect(device.remote(isbn), (128, 0));

      // Even the start is a choice then.
      await device.play(isbn, from: Duration.zero);
      device.listen(isbn, Duration.zero, isPlaying: true);
      expect(device.book(isbn).progress, isNull);
      expect(await device.startOf(isbn), Duration.zero);
    });

    test('says when a book is finished, and that it is played again', () async {
      device.listen(isbn, const Duration(minutes: 15));
      expect(device.book(isbn).progress?.isFinished, isTrue);
      await device.refresh();
      expect(device.libroFm.states[isbn]?['finished'], isTrue);

      expect(await device.startOf(isbn), Duration.zero);
      device.listen(isbn, const Duration(seconds: 30));
      expect(device.book(isbn).progress?.isFinished, isTrue);
      device.listen(isbn, const Duration(seconds: 61));
      expect(device.book(isbn).progress?.text, '13 min left');
      await device.refresh();
      expect(device.libroFm.states[isbn]?['finished'], isFalse);
    });

    test('notices that the player started over by itself', () async {
      device
        ..listen(isbn, const Duration(minutes: 15))
        ..listen(isbn, Duration.zero, isPlaying: true)
        ..listen(isbn, const Duration(seconds: 59), isPlaying: true);
      expect(device.book(isbn).progress?.isFinished, isTrue);
      device.listen(isbn, const Duration(seconds: 61), isPlaying: true);
      expect(device.book(isbn).progress?.isFinished, isFalse);

      // But going on after marking it isn't that.
      device
        ..engine.handle(SetFinished(isbn, isFinished: true))
        ..listen(isbn, minutes7, isPlaying: true);
      expect(device.book(isbn).progress?.isFinished, isTrue);
    });

    test('marks a book as finished, and keeps its position', () async {
      device
        ..listen(isbn, minutes7)
        ..engine.handle(SetFinished(isbn, isFinished: true))
        ..engine.handle(SetFinished(otherIsbn, isFinished: true));
      expect(device.book(isbn).progress?.text, 'Finished');
      expect(device.book(otherIsbn).progress?.text, 'Finished');
      await device.refresh();
      expect(device.remote(isbn), (1, 120.0));
      expect(device.libroFm.states[isbn]?['finished'], isTrue);
      expect(device.libroFm.states[otherIsbn]?['finished'], isTrue);

      device.engine.handle(SetFinished(isbn, isFinished: false));
      expect(device.book(isbn).progress?.text, '8 min left');
      await device.refresh();
      expect(device.libroFm.states[isbn]?['finished'], isFalse);
    });

    group('archiving a book', () {
      void archive(String isbn, {bool isArchived = true}) =>
          device.engine.handle(SetArchived(isbn, isArchived: isArchived));
      Object? isHidden(String isbn) => device.libroFm.states[isbn]?['hidden'];

      test('works without a network, and is not listening to it', () async {
        final heardAt = ago(const Duration(hours: 1));
        device.listen(isbn, minutes7, time: heardAt);
        await device.refresh();
        final touchedAt = device.libroFm.states[isbn]?['last_touched_at'];
        expect(device.offered, isbn);

        device.libroFm.isReachable = false;
        archive(isbn);
        // Never played, and not even downloaded.
        archive(otherIsbn);
        expect(device.offered, isNull);
        final change = device.events.whereType<LibraryChanged>().firstWhere(
          (event) => event.books.any((book) => book.isArchived),
        );
        expect(change.inProgress, isEmpty);
        device.restart();
        await device.next<RefreshEnded>(since: 0);
        expect(device.book(isbn).isArchived, isTrue);
        expect(device.book(isbn).progress?.text, '8 min left');
        expect(device.book(otherIsbn).isArchived, isTrue);
        expect(device.book(otherIsbn).progress, isNull);

        device.libroFm.isReachable = true;
        await device.refresh();
        expect((isHidden(isbn), isHidden(otherIsbn)), (true, true));
        expect(device.remote(isbn), (1, 120.0));
        expect(device.libroFm.states[isbn]?['finished'], isFalse);
        expect(device.libroFm.states[isbn]?['last_touched_at'], touchedAt);
        device.engine.handle(const CountUnsynced());
        expect((device.events.last as UnsyncedCounted).positions, 0);

        archive(isbn, isArchived: false);
        expect(device.offered, isbn);
        await device.untilSent(() => isHidden(isbn) == false);
        await device.refresh();
        expect(device.book(isbn).isArchived, isFalse);
      });

      test('elsewhere is shown here, and undone by a later change', () async {
        device.listen(isbn, minutes7, time: ago(const Duration(hours: 1)));
        await device.refresh();
        void changeElsewhere(Duration time, {required bool hidden}) =>
            device.libroFm.listenElsewhere(
              isbn,
              at: ago(time),
              track: 1,
              seconds: 120,
              hidden: hidden,
            );
        changeElsewhere(const Duration(minutes: 5), hidden: true);
        await device.refresh();
        expect(device.book(isbn).isArchived, isTrue);
        expect(device.offered, isNull);
        changeElsewhere(const Duration(minutes: 4), hidden: false);
        await device.refresh();
        expect(device.book(isbn).isArchived, isFalse);
        expect(device.offered, isbn);
      });

      test('also works after another device played it', () async {
        device.listen(isbn, minutes5, time: ago(const Duration(hours: 2)));
        await device.refresh();
        final playedAt = ago(const Duration(hours: 1));
        device.libroFm.listenElsewhere(isbn, at: playedAt, track: 2);
        final touchedAt = device.libroFm.states[isbn]?['last_touched_at'];
        archive(isbn);
        await device.untilSent(() => isHidden(isbn) == true);
        expect(device.remote(isbn), (2, 0));
        expect(device.libroFm.states[isbn]?['last_touched_at'], touchedAt);
      });

      test('is not undone by an old answer, nor by what is sent after '
          'that', () async {
        device.listen(isbn, minutes5, time: ago(const Duration(hours: 1)));
        await device.refresh();
        final old = {...device.libroFm.states[isbn]!};
        archive(isbn);
        await device.refresh();
        expect(isHidden(isbn), isTrue);
        // Libro.fm needs a moment to know it everywhere.
        device.libroFm.states[isbn] = old;
        await device.refresh();
        expect(device.book(isbn).isArchived, isTrue);
        device.listen(isbn, minutes7);
        await device.untilSent(() => device.remote(isbn) == (1, 120.0));
        expect(isHidden(isbn), isTrue);
      });

      test('stays when Libro.fm does not have the book anymore', () async {
        device.libroFm.books.clear();
        await device.refresh();
        archive(isbn);
        await device.untilSent(() => device.database.countUnsynced() == 0);
        expect(device.book(isbn).isArchived, isTrue);
        archive(isbn, isArchived: false);
        await device.untilSent(() => device.database.countUnsynced() == 0);
        expect(device.book(isbn).isArchived, isFalse);
      });

      test('works before Libro.fm was asked about it', () async {
        sqlite3.open('${device.folder.path}/roam.db')
          ..execute('UPDATE books SET is_hidden = NULL')
          ..close();
        device.libroFm.listenElsewhere(
          isbn,
          at: ago(const Duration(days: 1)),
          track: 2,
        );
        archive(isbn);
        await device.refresh();
        expect(isHidden(isbn), isTrue);
        expect(device.remote(isbn), (2, 0));
        expect(device.book(isbn).isArchived, isTrue);
      });
    });

    test('nothing is sent after signing out', () async {
      device.listen(isbn, minutes7);
      device.engine.handle(const SignOut());
      await device.next<AccountChanged>();
      device.pass(const Duration(minutes: 1));
      await pumpEventQueue();
      expect(device.libroFm.states, isEmpty);
      // The next login catches up.
      await device.signIn();
      expect(device.remote(isbn), (1, 120.0));
    });
  });
}

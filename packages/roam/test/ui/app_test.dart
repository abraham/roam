import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart'
    show
        AppBar,
        BottomSheet,
        ChoiceChip,
        FilterChip,
        IconButton,
        Icons,
        ListTile,
        Slider,
        SnackBar,
        TextField;
import 'package:roam/browser/browser.dart';
import 'package:roam/jobs/download_jobs.dart';
import 'package:roam/jobs/refresh_jobs.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/bookmark_view.dart';
import 'package:roam/model/catalog_book.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/model/download_view.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/messages.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/model/store_link.dart';
import 'package:roam/playback/player.dart';
import 'package:roam/ui/app.dart';
import 'package:roam/ui/book_page.dart';
import 'package:roam/ui/book_row.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/chapters_sheet.dart';
import 'package:roam/ui/continue_card.dart';
import 'package:roam/ui/cover.dart';
import 'package:roam/ui/downloads_page.dart';
import 'package:roam/ui/group_page.dart';
import 'package:roam/ui/library_page.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/player_page.dart';
import 'package:roam/ui/position_builder.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/library_store.dart';
import 'package:roam/ui/time.dart';

/// The largest that Android has. Text that is large already gets less of it.
final class _LargeText extends TextScaler {
  const _LargeText();

  @override
  double scale(double fontSize) => fontSize < 24 ? fontSize * 2 : fontSize + 24;

  @override
  double get textScaleFactor => 2;
}

final class _FakePlayer implements Player {
  final calls = <String>[];
  late void Function(PlaybackState?) tell;
  late void Function(String isbn, Duration position) onSlept;
  late Future<PlaybackItem?> Function() findLastPlayed;
  var attached = 0;

  @override
  void attach(
    void Function(PlaybackState?) onState, {
    required void Function(String isbn, Duration position) onSlept,
    required Future<PlaybackItem?> Function() findLastPlayed,
  }) {
    tell = onState;
    this.onSlept = onSlept;
    this.findLastPlayed = findLastPlayed;
    attached++;
  }

  @override
  void play(PlaybackItem item) => calls.add('play ${item.isbn} ${item.start}');
  @override
  void resume() => calls.add('resume');
  @override
  void pause() => calls.add('pause');
  @override
  void seekTo(Duration position) => calls.add('seek $position');
  @override
  void setSpeed(int speed) => calls.add('speed $speed');
  @override
  void setSkips({required Duration back, required Duration forward}) =>
      calls.add('skips ${back.inSeconds} ${forward.inSeconds}');
  @override
  void startTimer(Duration? duration) =>
      calls.add('timer ${duration?.inMinutes}');
  @override
  void cancelTimer() => calls.add('no timer');
  @override
  void stop() => calls.add('stop');
}

final class _FakeJobs implements DownloadJobs {
  final calls = <String>[];
  var shouldExplain = false;
  late void Function(Command) tell;

  @override
  void attach(void Function(Command) send) {
    tell = send;
    calls.add('attach');
  }

  @override
  void schedule() => calls.add('schedule');
  @override
  Future<bool> shouldExplainNotifications() async {
    calls.add('should explain');
    return shouldExplain;
  }

  @override
  void askForNotifications() => calls.add('ask');
  @override
  void showProgress(DownloadJobProgress progress) => calls.add('progress');
  @override
  void end(DownloadJobEnded event) => calls.add('end ${event.jobId}');
  @override
  void abandon() => calls.add('abandon');
}

final class _FakeRefreshJobs implements RefreshJobs {
  final calls = <String>[];
  late Future<bool> Function() refresh;

  @override
  void attach(Future<bool> Function() refresh) => this.refresh = refresh;
  @override
  void schedule() => calls.add('schedule');
  @override
  void retryLater() => calls.add('retry');
  @override
  void cancel() => calls.add('cancel');
}

final class _FakeBrowser implements Browser {
  final opened = <String>[];
  var canOpen = true;
  late void Function(String redirect) comeBack;

  @override
  void attach(void Function(String redirect) onRedirect) =>
      comeBack = onRedirect;

  @override
  Future<bool> open(String url) async {
    opened.add(url);
    return canOpen;
  }
}

void main() {
  /// What the UI asked of the engine.
  late List<Command> sent;
  late int restarts;
  late _FakePlayer player;
  late _FakeJobs jobs;
  late _FakeRefreshJobs refreshJobs;
  late _FakeBrowser browser;
  late AppStore store;

  setUp(() {
    sent = [];
    restarts = 0;
    player = _FakePlayer();
    jobs = _FakeJobs();
    refreshJobs = _FakeRefreshJobs();
    browser = _FakeBrowser();
    store = AppStore(
      sent.add,
      player: player,
      jobs: jobs,
      refreshJobs: refreshJobs,
      browser: browser,
      restartEngine: () => restarts++,
    )..start();
  });

  /// On a phone, unless the test has chosen a size.
  Future<void> pumpApp(WidgetTester tester) {
    if (tester.view.physicalSize.width == 2400) {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
    }
    return tester.pumpWidget(RoamApp(store));
  }

  const signedIn = AccountChanged(HasAccount('a@b.test', isSignedIn: true));
  const signedOut = AccountChanged(HasAccount('a@b.test', isSignedIn: false));
  const wishes = [
    WishedBook(isbn: '8', title: 'A Wish', authors: 'An Author'),
    WishedBook(isbn: '9', title: 'Another Wish'),
  ];
  const started = BookProgress(percent: 40, text: '3 h 12 min left');

  const chapters = [
    ChapterView(title: 'Prologue', start: Duration.zero),
    ChapterView(title: 'Track 2', start: Duration(minutes: 5)),
    ChapterView(title: 'Track 3', start: Duration(minutes: 10)),
  ];

  PlaybackItem item({Duration start = Duration.zero}) => PlaybackItem(
    isbn: '1',
    title: 'A Book',
    authors: 'An Author',
    path: '/1',
    start: start,
    chapters: chapters,
  );

  int viewId() => sent.whereType<OpenLibrary>().last.viewId;

  BookView book(DownloadState download, {BookProgress? progress}) => BookView(
    isbn: '1',
    title: 'A Book',
    authors: 'An Author',
    authorNames: const ['An Author'],
    download: download,
    progress: progress,
  );

  void showBooks([List<BookView>? books, String? lastPlayed]) => store
    ..handle(signedIn)
    ..handle(
      LibraryLoaded(
        viewId(),
        books ?? [book(const NotDownloaded())],
        lastPlayed: lastPlayed,
      ),
    )
    ..handle(const RefreshEnded(null));

  PlaybackState playback({
    bool isPlaying = true,
    bool hasFailed = false,
    Duration position = const Duration(minutes: 1),
    Duration ago = Duration.zero,
    int speed = 100,
    SleepTimer? timer,
  }) => PlaybackState(
    isbn: '1',
    title: 'A Book',
    isPlaying: isPlaying,
    position: position,
    duration: const Duration(hours: 2),
    time: clock.now().subtract(ago),
    speed: speed,
    timer: timer,
    hasFailed: hasFailed,
  );

  Finder tile(String title) => find.byWidgetPredicate(
    (widget) =>
        widget is BookTile &&
        !widget.showsStatus &&
        widget.book.value.title == title,
  );

  /// What is further down isn't built yet.
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> openPage(WidgetTester tester) async {
    // A row with large text.
    final book = find.byWidgetPredicate(
      (widget) => switch (widget) {
        BookTile(showsStatus: false, :final book) ||
        BookRow(:final book) => book.value.title == 'A Book',
        _ => false,
      },
    );
    await scrollTo(tester, book);
    await tester.tapAt(tester.getTopLeft(book) + const Offset(40, 40));
    await tester.pumpAndSettle();
  }

  /// What Android sends while the listener swipes back.
  Future<void> swipeBack(
    WidgetTester tester,
    String event, [
    double? progress,
  ]) => tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall(event, switch (progress) {
        null => null,
        _ => {
          'touchOffset': [progress * 300, 300.0],
          'progress': progress,
          'swipeEdge': 0,
        },
      }),
    ),
    (_) {},
  );

  /// What the menu on the page of a book offers.
  Future<void> chooseOnPage(WidgetTester tester, String action) async {
    await tester.tap(find.byTooltip('More for this book'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, action));
    await tester.pumpAndSettle();
  }

  /// What a long press on a book offers.
  Future<void> choose(
    WidgetTester tester,
    String action, {
    String title = 'A Book',
  }) async {
    await scrollTo(tester, tile(title));
    await tester.longPress(tile(title));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, action));
    await tester.pumpAndSettle();
  }

  group('library:', () {
    testWidgets('without books, waits for Libro.fm before it says so', (
      tester,
    ) async {
      await pumpApp(tester);
      store
        ..handle(signedIn)
        ..handle(LibraryLoaded(viewId(), const []))
        ..handle(const RefreshStarted());
      await tester.pump();
      expect(find.bySemanticsLabel('Loading library'), findsOne);

      store.handle(const RefreshEnded(LoadProblem.unreachable));
      await tester.pump();
      expect(find.text("Libro.fm can't be reached."), findsOne);
      await tester.tap(find.text('Try again'));
      expect(sent.last, isA<RefreshLibrary>());

      store.handle(const RefreshEnded(null));
      await tester.pump();
      expect(find.text('Your Libro.fm audiobooks will be here.'), findsOne);
    });

    testWidgets('keeps showing its books when it cannot be updated, and says '
        'how old they are', (tester) async {
      showBooks();
      store.handle(
        RefreshEnded(
          LoadProblem.unreachable,
          updatedAt: clock.now().subtract(const Duration(hours: 2)),
        ),
      );
      await pumpApp(tester);
      expect(find.text('A Book'), findsOne);
      expect(
        find.text("Libro.fm can't be reached. Last updated 2 hours ago."),
        findsOne,
      );
    });

    testWidgets('can be pulled down to update it', (tester) async {
      showBooks();
      await pumpApp(tester);
      await tester.fling(tile('A Book'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(sent.last, isA<RefreshLibrary>());
      store.handle(const RefreshStarted());
      await tester.pump(const Duration(seconds: 1));
      store.handle(const RefreshEnded(null));
      await tester.pumpAndSettle();
    });

    testWidgets('is updated when the app is opened again', (tester) async {
      showBooks();
      await pumpApp(tester);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(sent.whereType<RefreshLibrary>().single.onlyIfStale, isTrue);
      // Android only allows a download job while the app is visible.
      expect(sent.whereType<ResumeDownloads>(), hasLength(1));
    });

    testWidgets(
      'restarts an engine that failed, and ignores its late answers',
      (tester) async {
        await pumpApp(tester);
        final before = viewId();
        store.handle(const EngineFailed('Stopped'));
        await tester.pump();
        expect(find.text('Roam stopped working'), findsOne);
        expect(jobs.calls.last, 'abandon');

        await tester.tap(find.text('Restart'));
        expect(restarts, 1);
        // So the new engine hears about what is playing or downloading.
        expect(jobs.calls.last, 'attach');
        expect(player.attached, 2);
        store
          ..handle(signedIn)
          ..handle(LibraryLoaded(before, const []))
          ..handle(const RefreshEnded(null));
        await tester.pump();
        expect(find.bySemanticsLabel('Loading library'), findsOne);

        showBooks();
        await tester.pump();
        expect(find.text('A Book'), findsOne);
      },
    );

    test('restarts a failed engine when Android starts a job', () {
      store.handle(const EngineFailed('Stopped'));
      jobs.tell(const DownloadJobStarted(1));
      expect(restarts, 1);
      expect(sent.whereType<DownloadJobStarted>(), isEmpty);

      jobs.tell(const DownloadJobStarted(1));
      expect(restarts, 1);
      expect(sent.last, isA<DownloadJobStarted>());
    });
  });

  group('the grid', () {
    const finished = BookProgress(
      percent: 100,
      text: 'Finished',
      isFinished: true,
    );
    BookView one(String isbn, {BookProgress? progress}) => BookView(
      isbn: isbn,
      title: 'Title $isbn',
      authors: 'An Author',
      download: const Downloaded(),
      progress: progress,
    );
    void showInProgress() => store
      ..handle(signedIn)
      ..handle(
        LibraryLoaded(
          viewId(),
          [
            one('1', progress: started),
            one('2', progress: started),
            one('3'),
            one('4', progress: finished),
          ],
          lastPlayed: '1',
          inProgress: const ['1', '2'],
        ),
      )
      ..handle(const RefreshEnded(null));
    List<String> inProgress(WidgetTester tester) => [
      for (final tile in tester.widgetList<BookTile>(find.byType(BookTile)))
        if (tile.showsStatus) tile.book.value.isbn,
    ];

    testWidgets('has as many columns as fit, and is a list with large text', (
      tester,
    ) async {
      showBooks([for (var i = 0; i < 20; i++) one('$i')]);
      for (final (width, columns) in [
        (320.0, 2),
        (360.0, 3),
        (412.0, 3),
        (900.0, 5),
      ]) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = Size(width, 915);
        addTearDown(tester.view.reset);
        await pumpApp(tester);
        final top = tester.getTopLeft(tile('Title 0')).dy;
        final row = [
          for (var i = 0; i < 6; i++)
            if (tester.getTopLeft(tile('Title $i')).dy == top) i,
        ];
        expect(row, hasLength(columns), reason: '$width wide');
        // Up to the margin on the right.
        expect(
          tester.getTopRight(tile('Title ${columns - 1}')).dx,
          moreOrLessEquals(width - 16),
        );
      }
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(412, 915),
            textScaler: _LargeText(),
          ),
          child: RoamApp(store),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BookTile), findsNothing);
      expect(find.byType(BookRow), findsWidgets);
    });

    testWidgets('says everything to screen readers that a cover shows', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      showBooks([book(const Downloaded(), progress: started)]);
      await pumpApp(tester);
      final tile = find.semantics.byLabel(
        'A Book, An Author, 3 h 12 min left, Downloaded',
      );
      expect(tile, findsOne);
      // Without a long press.
      tester.semantics.customAction(
        tile,
        const CustomSemanticsAction(label: 'Resume'),
      );
      expect((sent.last as PlayBook).isbn, '1');
      semantics.dispose();
    });

    testWidgets('has the books to go on with above it, without the one that '
        'is there already', (tester) async {
      showInProgress();
      await pumpApp(tester);
      expect(find.text('Continue'), findsOne);
      expect(inProgress(tester), ['2']);
      // A book can be there twice, which has to work while its cover moves.
      await tester.tap(
        find.byWidgetPredicate((w) => w is BookTile && w.showsStatus),
      );
      await tester.pumpAndSettle();
      expect((sent.last as OpenBookmarks).isbn, '2');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ContinueCard));
      await tester.pumpAndSettle();
      expect(sent.whereType<OpenBook>().last.isbn, '1');
      await tester.pageBack();
      await tester.pumpAndSettle();

      player.tell(playback(isPlaying: false));
      await tester.pump();
      expect(find.text('Continue'), findsNothing);
      expect(inProgress(tester), ['1', '2']);

      store.handle(LibraryChanged(viewId(), inProgress: const ['2', '1']));
      await tester.pump();
      expect(inProgress(tester), ['2', '1']);
      store.library.setFilter((
        isDownloaded: true,
        reading: null,
        isArchived: false,
      ));
      await tester.pump();
      expect(inProgress(tester), isEmpty);
      store.library.setFilter(LibraryStore.everything);
      store.handle(LibraryChanged(viewId()));
      await tester.pump();
      expect(inProgress(tester), isEmpty);
    });

    testWidgets('moves a cover to its page without a delay, and back', (
      tester,
    ) async {
      showBooks();
      await pumpApp(tester);
      double width() => tester
          .getSize(
            find
                .descendant(
                  of: find.byType(Overlay),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is ClipRRect &&
                        w.borderRadius == BorderRadius.circular(28),
                  ),
                )
                .first,
          )
          .width;
      final small = tester.getSize(tile('A Book')).width;

      await tester.tap(tile('A Book'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(width(), greaterThan(small + (224 - small) / 4));
      await tester.pump(const Duration(milliseconds: 251));
      final route = ModalRoute.of(tester.element(find.text('Download')))!;
      expect(route.animation!.isCompleted, isTrue);
      expect(width(), 224);

      await tester.pageBack();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pump();
      expect(find.text('Download'), findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('never shows an empty cover on the way to its page', (
      tester,
    ) async {
      const color = 0xFF123456;
      const url = 'https://a.test/1.jpg';
      final folder = Directory.systemTemp.createTempSync();
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/1.png')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
            'hgGAWjR9awAAAABJRU5ErkJggg==',
          ),
        );
      showBooks([
        const BookView(
          isbn: '1',
          title: 'A Book',
          authors: '',
          coverUrl: url,
          color: color,
          download: NotDownloaded(),
        ),
      ]);
      store.handle(CoverReady(url, file.path));
      await pumpApp(tester);
      final empty = find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == const Color(color),
      );
      final drawn = find.byWidgetPredicate(
        (w) => w is RawImage && w.image != null,
      );
      expect(empty, findsOne);
      for (var i = 0; i < 100 && drawn.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(drawn, findsOne);
      expect(empty, findsNothing);

      // The larger one isn't decoded, since that needs real time.
      await tester.tap(tile('A Book'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(drawn, findsOne);
      expect(empty, findsNothing);
      await tester.pumpAndSettle();
    });

    testWidgets('can be sorted', (tester) async {
      showInProgress();
      await pumpApp(tester);
      expect(find.bySemanticsLabel(RegExp('Sorted by newest')), findsOne);
      await tester.tap(find.byTooltip('Sort books'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Recently played'));
      await tester.pumpAndSettle();
      final settings = (sent.last as ChangeSettings).settings;
      expect(settings, const Settings(sort: LibrarySort.recentlyPlayed));
      store
        ..handle(SettingsChanged(settings))
        ..handle(LibraryChanged(viewId(), isbns: const ['4', '3', '2', '1']));
      await tester.pumpAndSettle();
      expect(find.text('Recently played'), findsOne);
      expect(
        tester.getTopLeft(tile('Title 4')).dx,
        lessThan(tester.getTopLeft(tile('Title 3')).dx),
      );
    });

    testWidgets('does what was chosen although the books moved since', (
      tester,
    ) async {
      showInProgress();
      await pumpApp(tester);
      await tester.longPress(tile('Title 3'));
      await tester.pumpAndSettle();
      // Its tile isn't there anymore.
      store.library.setFilter((
        isDownloaded: false,
        reading: Reading.finished,
        isArchived: false,
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Remove download'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect((sent.last as RemoveDownload).isbn, '3');
    });

    testWidgets('marks books and removes downloads after a long press', (
      tester,
    ) async {
      showInProgress();
      await pumpApp(tester);
      await choose(tester, 'Mark as not finished', title: 'Title 4');
      final command = sent.last as SetFinished;
      expect((command.isbn, command.isFinished), ('4', false));
      await choose(tester, 'Remove download', title: 'Title 4');
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect((sent.last as RemoveDownload).isbn, '4');
    });
  });

  group('refreshing in the background', () {
    test('is on while there is a login', () {
      store.handle(signedIn);
      expect(refreshJobs.calls.last, 'schedule');
      store.handle(signedOut);
      expect(refreshJobs.calls.last, 'cancel');
    });

    for (final (problem, retry) in [
      (null, false),
      (LoadProblem.unreachable, true),
      (LoadProblem.failed, true),
      // Trying again wouldn't help.
      (LoadProblem.signedOut, false),
      (LoadProblem.refused, false),
    ]) {
      test('ends with ${problem?.name ?? 'success'}', () async {
        store.handle(signedIn);
        final result = refreshJobs.refresh();
        expect(sent.last, isA<RefreshLibrary>());
        store.handle(RefreshEnded(problem));
        expect(await result, retry);
        expect(refreshJobs.calls.contains('retry'), retry);
      });
    }

    test('ends without an account', () async {
      // Started by Android, so nobody knows yet whether there is one.
      final result = refreshJobs.refresh();
      store.handle(const AccountChanged(NoAccount()));
      expect(await result, isFalse);
      expect(await refreshJobs.refresh(), isFalse);
    });

    test('ends when the engine fails, and starts a new one later', () async {
      final result = refreshJobs.refresh();
      store.handle(const EngineFailed('Stopped'));
      expect(await result, isTrue);

      final second = refreshJobs.refresh();
      expect(restarts, 1);
      store
        ..handle(signedIn)
        ..handle(const RefreshEnded(null));
      expect(await second, isFalse);
    });
  });

  group('account:', () {
    Future<void> submit(WidgetTester tester) async {
      await tester.enterText(find.bySemanticsLabel('Password'), 'secret');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
    }

    testWidgets('signs in', (tester) async {
      store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(LibraryLoaded(viewId(), const []));
      await pumpApp(tester);
      await tester.enterText(find.bySemanticsLabel('Email'), 'a@b.test');
      await submit(tester);
      final command = sent.last as SignIn;
      expect((command.email, command.password), ('a@b.test', 'secret'));
      expect(find.text('Signing in…'), findsOne);

      store.handle(const SignInFailed(SignInProblem.wrongCredentials));
      await tester.pump();
      expect(find.text('The email or password is wrong.'), findsOne);

      showBooks();
      await tester.pump();
      expect(find.text('A Book'), findsOne);
    });

    testWidgets('only lets a password be saved once it is known to be right', (
      tester,
    ) async {
      /// What password managers were told: to save it, or not to.
      List<bool> told() => [
        for (final call in tester.testTextInput.log)
          if (call.method == 'TextInput.finishAutofillContext')
            call.arguments as bool,
      ];
      showBooks();
      store.handle(signedOut);
      await pumpApp(tester);
      Future<void> open() async {
        await tester.tap(find.text('Sign back in'));
        await tester.pumpAndSettle();
        await submit(tester);
      }

      await open();
      store.handle(const SignInFailed(SignInProblem.wrongCredentials));
      await tester.pump();
      expect(told(), isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(told(), [false]);

      tester.testTextInput.log.clear();
      await open();
      expect(told(), isEmpty);
      store.handle(signedIn);
      expect(told(), [true]);
      await tester.pumpAndSettle();
      // Closing the form comes after that, when there is nothing left to save.
      expect(told(), [true, false]);
    });

    testWidgets('does not close the library after going back', (tester) async {
      showBooks();
      store.handle(signedOut);
      await pumpApp(tester);
      await tester.tap(find.text('Sign back in'));
      await tester.pumpAndSettle();
      await submit(tester);

      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      store.handle(signedIn);
      await tester.pumpAndSettle();
      expect(find.text('A Book'), findsOne);
    });

    testWidgets('signs in again when the login expired', (tester) async {
      // Such as while downloading, long after the library was updated.
      showBooks();
      store.handle(signedOut);
      await pumpApp(tester);
      expect(find.text('A Book'), findsOne);

      await tester.tap(find.text('Sign back in'));
      await tester.pumpAndSettle();
      expect(find.text('a@b.test'), findsOne);
      await submit(tester);

      showBooks();
      await tester.pumpAndSettle();
      expect(find.text('A Book'), findsOne);
      expect(find.text('Sign back in'), findsNothing);
    });

    testWidgets('asks for that before continuing with a book', (tester) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      expect(find.text('Continue'), findsOne);

      store.handle(signedOut);
      await tester.pump();
      expect(find.text('Sign back in'), findsOne);
      expect(find.text('Continue'), findsNothing);
      // Unlike continuing, it doesn't depend on what the library shows.
      store.library.setFilter((
        isDownloaded: true,
        reading: null,
        isArchived: false,
      ));
      await tester.pump();
      expect(find.text('Sign back in'), findsOne);

      store.handle(signedIn);
      await tester.pump();
      expect(find.text('Sign back in'), findsNothing);
      expect(find.text('Continue'), findsNothing);
      store.library.setFilter(LibraryStore.everything);
      await tester.pump();
      expect(find.text('Continue'), findsOne);
    });

    testWidgets('forgets what was wrong with the account that is removed', (
      tester,
    ) async {
      store
        ..handle(signedOut)
        ..account.signIn('c@d.test', 'secret')
        ..handle(const SignInFailed(SignInProblem.otherAccount))
        ..handle(const AccountChanged(NoAccount()))
        // Of a sign-in that was still running.
        ..handle(const SignInFailed(SignInProblem.failed))
        ..handle(LibraryLoaded(viewId(), const []));
      await pumpApp(tester);
      expect(find.text('Sign in to Libro.fm'), findsOne);
      expect(find.textContaining('another account'), findsNothing);
      expect(find.textContaining('failed'), findsNothing);
    });

    testWidgets('explains that downloading needs a login', (tester) async {
      showBooks();
      store.handle(signedOut);
      await pumpApp(tester);
      await choose(tester, 'Download');
      // Only once, however often it is tried.
      await choose(tester, 'Download');
      expect(sent.whereType<DownloadBook>(), isEmpty);
      expect(find.text('Sign in to Libro.fm to download books.'), findsOne);
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Password'), findsOne);
      expect(find.text('Sign in to Libro.fm to download books.'), findsNothing);
    });

    testWidgets('signs out from the settings', (tester) async {
      showBooks();
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      expect(sent.last, isA<SignOut>());
      store.handle(signedOut);
      await tester.pump();
      expect(find.text('Sign back in'), findsOne);
      expect(find.text('Update library'), findsNothing);
    });

    testWidgets('is removed only after asking', (tester) async {
      showBooks();
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove account'));
      expect(sent.last, isA<CountUnsynced>());
      store.handle(const UnsyncedCounted(2, bookmarks: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('Your place in 2 books'), findsOne);
      expect(find.textContaining('3 bookmarks are only'), findsOne);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sent.whereType<RemoveAccount>(), isEmpty);

      await tester.tap(find.text('Remove account'));
      store.handle(const UnsyncedCounted(0));
      await tester.pumpAndSettle();
      expect(find.textContaining('is saved in Libro.fm'), findsOne);
      expect(find.textContaining('bookmarks are only'), findsNothing);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(sent.last, isA<RemoveAccount>());
      // Before its file is deleted.
      expect(player.calls, ['stop']);

      store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(LibraryLoaded(viewId(), const []));
      await tester.pump();
      expect(find.text('Sign in to Libro.fm'), findsOne);
    });
  });

  group('finding books:', () {
    const finished = BookProgress(
      percent: 100,
      text: 'Finished',
      isFinished: true,
    );
    BookView one(
      String isbn, {
      BookProgress? progress,
      DownloadState download = const NotDownloaded(),
      bool isArchived = false,
    }) => BookView(
      isbn: isbn,
      title: 'Title $isbn',
      authors: 'An Author',
      authorNames: const ['An Author'],
      searchText: 'title $isbn an author',
      progress: progress,
      isArchived: isArchived,
      download: download,
    );
    List<BookView> library() => [
      one('1', progress: started, download: const Downloaded()),
      one('2', progress: finished),
      one('3', progress: started),
      one('4', download: const Downloaded()),
    ];

    /// In the grid of the library, or in a list.
    Set<String> shown(WidgetTester tester) => {
      for (final tile in tester.widgetList<BookTile>(find.byType(BookTile)))
        if (!tile.showsStatus) tile.book.value.isbn,
      for (final row in tester.widgetList<BookRow>(find.byType(BookRow)))
        row.book.value.isbn,
    };

    testWidgets('only opens the keyboard on the page that is on the screen', (
      tester,
    ) async {
      showBooks([one('1'), one('2')]);
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      final keyboard = tester.testTextInput;
      expect(keyboard.isVisible, isTrue);
      await tester.enterText(find.byType(TextField), 'title');
      await tester.pump();
      await tester.tap(find.text('Title 1'));
      await tester.pumpAndSettle();

      Future<void> swipe(String end) async {
        await swipeBack(tester, 'startBackGesture', 0);
        await tester.pump();
        await swipeBack(tester, 'updateBackGestureProgress', 0.5);
        await tester.pump();
        expect(keyboard.isVisible, isFalse);
        await swipeBack(tester, end);
        await tester.pumpAndSettle();
        expect(keyboard.isVisible, isFalse);
      }

      await swipe('cancelBackGesture');
      await tester.tap(find.text('An Author'));
      await tester.pump();
      store.handle(
        const GroupOpened(
          GroupId.author('An Author'),
          GroupView([
            GroupSection([GroupEntry('1')]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      await swipe('commitBackGesture');
      expect(find.byType(BookPage), findsOne);
      await swipe('commitBackGesture');

      // The results are still there, and the text can be changed.
      expect(find.text('Title 2'), findsOne);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(keyboard.isVisible, isTrue);
    });

    testWidgets('goes back to the button that had the focus', (tester) async {
      showBooks([one('1')]);
      await pumpApp(tester);
      final button = Focus.of(
        tester.element(find.byIcon(Icons.settings_outlined)),
      )..requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(button.hasPrimaryFocus, isFalse);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(button.hasPrimaryFocus, isTrue);
    });

    testWidgets('filters the library, also while books change', (tester) async {
      showBooks(library(), '1');
      await pumpApp(tester);
      Future<void> tap(String filter) async {
        await tester.ensureVisible(find.widgetWithText(FilterChip, filter));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilterChip, filter));
        await tester.pumpAndSettle();
      }

      expect(shown(tester), {'1', '2', '3', '4'});
      expect(find.text('Continue'), findsOne);
      await tap('In progress');
      expect(shown(tester), {'1', '3'});
      expect(find.text('2 books'), findsOne);
      expect(find.text('Continue'), findsNothing);
      await tap('Downloaded');
      expect(shown(tester), {'1'});
      expect(find.text('1 book'), findsOne);
      // Only one of these at a time.
      await tap('Not started');
      expect(shown(tester), {'4'});

      store.handle(
        BookChanged(one('4', progress: started, download: const Downloaded())),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), isEmpty);
      await tester.tap(find.text('Show all books'));
      await tester.pumpAndSettle();
      expect(shown(tester), {'1', '2', '3', '4'});

      await tap('Finished');
      expect(shown(tester), {'2'});
      await tap('Finished');
      expect(shown(tester), hasLength(4));
      // The next account starts without a filter.
      await tap('Finished');
      store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(LibraryLoaded(viewId(), const []));
      showBooks(library());
      await tester.pumpAndSettle();
      expect(shown(tester), hasLength(4));
    });

    testWidgets('shows the wishlist on its own, which leads to Libro.fm', (
      tester,
    ) async {
      showBooks(library());
      await pumpApp(tester);
      final chip = find.widgetWithText(FilterChip, 'Wishlist');
      Future<void> tapChip(Finder chip) async {
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      expect(chip, findsNothing);
      store.handle(const WishlistChanged(wishes));
      await tester.pumpAndSettle();
      await tapChip(find.widgetWithText(FilterChip, 'Finished'));
      await tapChip(chip);
      expect(shown(tester), isEmpty);
      expect(find.text('2 books'), findsOne);
      // It is in the order of Libro.fm.
      expect(find.byTooltip('Sort books'), findsNothing);
      await tester.tap(find.text('A Wish'));
      await tester.pumpAndSettle();
      expect(browser.opened, ['https://libro.fm/audiobooks/8']);

      // Another filter goes back to the library.
      await tapChip(find.widgetWithText(FilterChip, 'Downloaded'));
      expect(find.text('A Wish'), findsNothing);
      await tapChip(find.widgetWithText(FilterChip, 'Downloaded'));
      expect(shown(tester), {'1', '2', '3', '4'});

      await tapChip(chip);
      store.handle(const WishlistChanged([]));
      await tester.pumpAndSettle();
      expect(find.text('Nothing on your wishlist'), findsOne);
      await tester.tap(find.text('Show all books'));
      await tester.pumpAndSettle();
      expect(shown(tester), {'1', '2', '3', '4'});
      expect(chip, findsNothing);
    });

    testWidgets('shows the wishlist without any books too', (tester) async {
      showBooks([]);
      store.handle(const WishlistChanged(wishes));
      await pumpApp(tester);
      expect(find.text('No books yet'), findsOne);
      final chip = find.widgetWithText(FilterChip, 'Wishlist');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.text('No books yet'), findsNothing);
      expect(find.text('A Wish'), findsOne);

      // The next account can have another one.
      store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(const WishlistChanged([]));
      expect(store.library.showsWishlist.value, isFalse);
    });

    testWidgets('shows archived books only on their own', (tester) async {
      showBooks(library());
      await pumpApp(tester);
      Future<void> tapFilter(String filter) async {
        await tester.ensureVisible(find.widgetWithText(FilterChip, filter));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilterChip, filter));
        await tester.pumpAndSettle();
      }

      void change(String isbn, {required bool isArchived}) => store.handle(
        LibraryChanged(
          viewId(),
          books: [one(isbn, progress: finished, isArchived: isArchived)],
        ),
      );
      expect(find.widgetWithText(FilterChip, 'Archived'), findsNothing);

      await choose(tester, 'Archive', title: 'Title 2');
      SetArchived last() => sent.last as SetArchived;
      expect((last().isbn, last().isArchived), ('2', true));
      change('2', isArchived: true);
      await tester.pumpAndSettle();
      expect(shown(tester), {'1', '3', '4'});
      await tester.tap(find.text('Undo'));
      expect((last().isbn, last().isArchived), ('2', false));
      await tester.pumpAndSettle();

      await tapFilter('Finished');
      expect(shown(tester), isEmpty);
      await tapFilter('Archived');
      expect(shown(tester), {'2'});
      await tapFilter('Finished');
      expect(shown(tester), {'2'});
      await choose(tester, 'Unarchive', title: 'Title 2');
      expect((last().isbn, last().isArchived), ('2', false));
      change('2', isArchived: false);
      await tester.pumpAndSettle();
      // It can still be turned off.
      expect(shown(tester), isEmpty);
      await tapFilter('Archived');
      expect(shown(tester), {'1', '2', '3', '4'});
      expect(find.widgetWithText(FilterChip, 'Archived'), findsNothing);
    });

    testWidgets('suggests removing the downloads of archived books before '
        'continuing with one', (tester) async {
      BookView archived(String isbn, DownloadState download) =>
          one(isbn, isArchived: true, download: download);
      showBooks([
        one('1', progress: started, download: const Downloaded()),
        archived('2', const Downloaded()),
        archived('3', const Downloading(42)),
        archived('4', const NotDownloaded()),
      ], '1');
      await pumpApp(tester);
      expect(find.text('1 archived book is still downloaded.'), findsOne);
      expect(find.text('Continue'), findsNothing);
      store.handle(BookChanged(archived('3', const Downloaded())));
      await tester.pump();
      expect(find.text('2 archived books are still downloaded.'), findsOne);

      store.handle(signedOut);
      await tester.pump();
      expect(find.text('Sign back in'), findsOne);
      expect(find.text('Remove downloads'), findsNothing);
      store.handle(signedIn);
      await tester.pump();

      await tester.tap(find.text('Remove downloads'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sent.whereType<RemoveDownload>(), isEmpty);
      await tester.tap(find.text('Remove downloads'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(
        [for (final command in sent.whereType<RemoveDownload>()) command.isbn],
        ['2', '3'],
      );

      for (final isbn in ['2', '3']) {
        store.handle(BookChanged(archived(isbn, const NotDownloaded())));
      }
      await tester.pump();
      expect(find.text('Continue'), findsOne);
    });

    testWidgets(
      'never removes the download of an archived book in the player',
      (tester) async {
        showBooks([
          for (final isbn in ['1', '2'])
            one(isbn, isArchived: true, download: const Downloaded()),
          one('3'),
        ]);
        await pumpApp(tester);
        await tester.tap(find.text('Remove downloads'));
        await tester.pumpAndSettle();
        // Such as from a headset, while the question is open.
        player.tell(playback(isPlaying: false));
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        expect(sent.whereType<RemoveDownload>().single.isbn, '2');
        expect(player.calls, isEmpty);
        expect(find.text('1 archived book is still downloaded.'), findsOne);
        store.handle(BookChanged(one('2', isArchived: true)));
        await tester.pump();
        expect(find.textContaining('still downloaded'), findsNothing);
      },
    );

    testWidgets('finds archived books after the others, and says so', (
      tester,
    ) async {
      showBooks([one('1', isArchived: true), one('2')]);
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'title');
      await tester.pumpAndSettle();
      expect(
        [
          for (final row in tester.widgetList<BookRow>(find.byType(BookRow)))
            row.book.value.isbn,
        ],
        ['2', '1'],
      );
      expect(find.text('Archived'), findsOne);
      await tester.tap(find.text('Title 1'));
      await tester.pumpAndSettle();
      await chooseOnPage(tester, 'Unarchive');
      expect((sent.last as SetArchived).isArchived, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('takes over what changed in the library', (tester) async {
      showBooks(library(), '1');
      await pumpApp(tester);
      final rebuilt = <String>[];
      for (final isbn in ['1', '2', '3']) {
        store.library.book(isbn).addListener(() => rebuilt.add(isbn));
      }
      const author = GroupId.author('An Author');
      store.library.groups.open(author);
      addTearDown(() => store.library.groups.close(author));
      final before = sent.length;
      store.handle(
        LibraryChanged(
          viewId(),
          books: [one('2', progress: started)],
          lastPlayed: '1',
        ),
      );
      await tester.pump();
      expect(rebuilt, ['2']);
      expect(shown(tester), {'1', '2', '3', '4'});
      expect(find.text('Continue'), findsOne);
      // Its books are the same.
      expect(sent.skip(before).whereType<OpenGroup>(), isEmpty);

      store.handle(
        LibraryChanged(viewId(), books: [one('5')], isbns: const ['5', '3']),
      );
      await tester.pump();
      expect(shown(tester), {'5', '3'});
      expect(find.text('Continue'), findsNothing);
      expect(store.library.search('title'), ['5', '3']);
      expect(sent.skip(before).whereType<OpenGroup>(), hasLength(1));

      // It belongs to another author now.
      store.handle(
        LibraryChanged(
          viewId(),
          books: [
            const BookView(
              isbn: '3',
              title: 'Title 3',
              authors: 'Another',
              searchText: 'title 3 another',
            ),
          ],
        ),
      );
      expect(sent.skip(before).whereType<OpenGroup>(), hasLength(2));

      // Of an engine that was replaced since.
      store
        ..handle(const EngineFailed('Stopped'))
        ..restart()
        ..handle(LibraryChanged(viewId() - 1, isbns: const []));
      expect(store.library.search('title'), ['5', '3']);
    });

    testWidgets('filters what changed too', (tester) async {
      showBooks(library());
      await pumpApp(tester);
      store.library.setFilter((
        isDownloaded: false,
        reading: Reading.finished,
        isArchived: false,
      ));
      await tester.pump();
      expect(shown(tester), {'2'});
      store.handle(
        LibraryChanged(viewId(), books: [one('3', progress: finished)]),
      );
      await tester.pump();
      expect(shown(tester), {'2', '3'});
    });

    testWidgets('searches while typing', (tester) async {
      showBooks(library());
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      expect(find.text('Find a book'), findsOne);
      Future<void> type(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tester.pumpAndSettle();
      }

      await type('Áuthor');
      expect(shown(tester), {'1', '2', '3', '4'});
      expect(find.text('4 books'), findsOne);
      await type('AUTHOR, 3');
      expect(shown(tester), {'3'});
      await type('author 5');
      expect(find.text('No books found'), findsOne);
      // Nothing to look for isn't everything.
      await type(' !');
      expect(shown(tester), isEmpty);
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Find a book'), findsOne);
    });

    testWidgets('shows the first results after searching for something else', (
      tester,
    ) async {
      showBooks([for (var i = 100; i < 200; i++) one('$i')]);
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'title');
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(shown(tester), isNot(contains('100')));
      await tester.enterText(find.byType(TextField), 'title 1');
      await tester.pumpAndSettle();
      expect(find.text('100 books'), findsOne);
      expect(shown(tester), contains('100'));
    });

    test('still searches after the engine failed', () {
      showBooks(library());
      store.handle(const EngineFailed('Stopped'));
      expect(store.library.search('title 3'), ['3']);
      store.restart();
      expect(store.library.search('title 3'), ['3']);
    });

    test('has no search in an empty library', () {
      showBooks([]);
      expect(store.library.search('a'), isEmpty);
    });

    testWidgets('leads from what a book is like to the others like it', (
      tester,
    ) async {
      showBooks([...library(), one('5', isArchived: true)]);
      await pumpApp(tester);
      await tester.tap(tile('Title 1'));
      await tester.pumpAndSettle();
      store.handle(
        const BookOpened(
          BookDetails(
            isbn: '1',
            narrators: ['A Narrator', 'Another'],
            genres: ['Essays'],
            publisher: 'A Publisher',
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final (kind, name) in const [
        (GroupKind.narrator, 'Another'),
        (GroupKind.genre, 'Essays'),
        (GroupKind.publisher, 'A Publisher'),
      ]) {
        await tester.ensureVisible(find.text(name));
        await tester.pumpAndSettle();
        await tester.tap(find.text(name));
        await tester.pump();
        expect((sent.last as OpenGroup).group, GroupId(kind, name));
        store.handle(GroupOpened(GroupId(kind, name), const GroupView([])));
        await tester.pumpAndSettle();
        // Back to the book.
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await tester.tap(find.text('A Narrator'));
      await tester.pump();
      store.handle(
        const GroupOpened(
          GroupId(GroupKind.narrator, 'A Narrator'),
          GroupView([
            GroupSection([GroupEntry('1'), GroupEntry('2'), GroupEntry('5')]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('3 books read by this narrator'), findsOne);
      expect(shown(tester), {'1', '2', '5'});
      Future<void> tapFilter(String filter) async {
        final chip = find.widgetWithText(FilterChip, filter);
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      await tapFilter('Finished');
      expect(shown(tester), {'2'});
      expect(find.text('1 book'), findsOne);
      store.handle(BookChanged(one('2', progress: started)));
      await tester.pumpAndSettle();
      expect(shown(tester), isEmpty);
      await tester.tap(find.text('Show all books'));
      await tester.pumpAndSettle();
      await tapFilter('Archived');
      expect(shown(tester), {'5'});
      await tester.tap(find.byTooltip('Sort books'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Title'));
      expect((sent.last as ChangeSettings).settings.sort, LibrarySort.title);
      await tester.pumpAndSettle();

      // The library keeps its own filter.
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(shown(tester), {'1', '2', '3', '4'});
    });

    testWidgets('does not ask again for pages that are closed', (tester) async {
      showBooks(library());
      await pumpApp(tester);
      const group = GroupId(GroupKind.genre, 'Essays');
      final context = tester.element(find.byType(LibraryPage));
      openGroup(context, store, group);
      await tester.pump();
      // The same twice, such as from a book on its own page.
      openGroup(context, store, group);
      await tester.pump();
      const loaded = GroupOpened(
        group,
        GroupView([
          GroupSection([GroupEntry('1')]),
        ]),
      );
      store.handle(loaded);
      await tester.pumpAndSettle();
      int askedAfterChange() {
        final before = sent.length;
        showBooks(library());
        return sent.skip(before).whereType<OpenGroup>().length;
      }

      expect(askedAfterChange(), 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(shown(tester), {'1'});
      expect(askedAfterChange(), 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(askedAfterChange(), 0);
      store.handle(loaded);
    });

    testWidgets('works while a book that it shows is removed', (tester) async {
      showBooks(library());
      await pumpApp(tester);
      const group = GroupId(GroupKind.genre, 'Essays');
      openGroup(tester.element(find.byType(LibraryPage)), store, group);
      await tester.pump();
      store.handle(
        const GroupOpened(
          group,
          GroupView([
            GroupSection([GroupEntry('1'), GroupEntry('2')]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      // The books of the group only come after this.
      showBooks(library().sublist(1));
      store.handle(BookChanged(one('2', progress: started)));
      await tester.pumpAndSettle();
      expect(shown(tester), {'2'});
    });

    testWidgets('leads from a book to its author and series', (tester) async {
      showBooks(library());
      await pumpApp(tester);
      await tester.tap(tile('Title 1'));
      await tester.pumpAndSettle();
      store.handle(
        const BookOpened(
          BookDetails(isbn: '1', series: 'Tales, book 1', seriesName: 'Tales'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('An Author'));
      await tester.pump();
      const author = GroupId.author('An Author');
      expect((sent.last as OpenGroup).group, author);
      store.handle(
        const GroupOpened(
          author,
          GroupView([
            GroupSection([
              GroupEntry('1', number: 'Book 1'),
              GroupEntry('2', number: 'Book 2'),
            ], series: 'Tales'),
            GroupSection([
              GroupEntry('4'),
              // It was removed from the library a moment ago.
              GroupEntry('5'),
            ]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(shown(tester), {'1', '2', '4'});
      expect(find.text('Other books'), findsOne);
      expect(find.text('Book 2, An Author'), findsOne);
      expect(
        find.text(
          'You have 3 books by this author: 1 finished, 1 in progress, '
          '1 not started',
        ),
        findsOne,
      );

      // It follows the books, and changes of the library.
      store.handle(BookChanged(one('4', progress: finished)));
      await tester.pump();
      expect(find.textContaining('2 finished, 1 in progress'), findsOne);
      final before = sent.length;
      showBooks(library().sublist(1));
      expect(sent.skip(before).whereType<OpenGroup>().single.group, author);

      await tester.tap(find.text('Tales'));
      await tester.pump();
      const series = GroupId.series('Tales');
      expect((sent.last as OpenGroup).group, series);
      store.handle(
        const GroupOpened(
          series,
          GroupView([
            GroupSection([GroupEntry('2', number: 'Book 2')]),
          ]),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Book 2, An Author'), findsOne);
      expect(find.text('You have 1 book in this series: 1 finished'), findsOne);
      // It has an order of its own.
      expect(find.byTooltip('Sort books'), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tales, book 1'));
      await tester.pump();
      expect((sent.last as OpenGroup).group, series);
    });
  });

  group('notifications', () {
    const needed = DownloadJobNeeded(isRequested: true);
    final question = find.text('Show download progress?');

    testWidgets('are explained while the download starts', (tester) async {
      jobs.shouldExplain = true;
      showBooks();
      await pumpApp(tester);
      for (final (answer, asks) in [('Allow', true), ('Not now', false)]) {
        jobs.calls.clear();
        store.handle(needed);
        await tester.pumpAndSettle();
        expect(question, findsOne);
        expect(jobs.calls, ['schedule', 'should explain']);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
        expect(question, findsNothing);
        expect(jobs.calls.contains('ask'), asks, reason: answer);
      }

      // Closing it is a no, and doesn't get in the way of the next time.
      jobs.calls.clear();
      store.handle(needed);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(jobs.calls, isNot(contains('ask')));
      expect(store.explainsNotifications.value, isFalse);
    });

    testWidgets('are not mentioned again, nor when a download goes on by '
        'itself', (tester) async {
      showBooks();
      await pumpApp(tester);
      store.handle(needed);
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      jobs.shouldExplain = true;
      store.handle(const DownloadJobNeeded(isRequested: false));
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(jobs.calls, isNot(contains('ask')));
    });
  });

  testWidgets('downloads a book, and then plays it', (tester) async {
    showBooks();
    await pumpApp(tester);
    await choose(tester, 'Download');
    expect((sent.last as DownloadBook).isbn, '1');

    store
      ..handle(const DownloadJobNeeded(isRequested: true))
      ..handle(BookChanged(book(const DownloadWaiting())));
    await tester.pump();
    expect(jobs.calls, contains('schedule'));
    store.handle(const DownloadJobNeeded(isRequested: false));
    expect(jobs.calls.last, 'schedule');
    expect(find.bySemanticsLabel(RegExp('Waiting to download')), findsOne);

    store.handle(BookChanged(book(const Downloading(42))));
    await tester.pump();
    expect(find.bySemanticsLabel(RegExp('Downloading, 42%')), findsOne);
    await choose(tester, 'Cancel download');
    expect((sent.last as RemoveDownload).isbn, '1');

    store
      ..handle(BookChanged(book(const Downloaded())))
      ..handle(const DownloadJobEnded(3, retry: false));
    await tester.pump();
    expect(jobs.calls.last, 'end 3');
    await choose(tester, 'Play');
    expect((sent.last as PlayBook).isbn, '1');

    store.handle(
      const PlaybackReady(
        PlaybackItem(
          isbn: '1',
          title: 'A Book',
          authors: '',
          path: '/1',
          start: Duration(minutes: 1),
        ),
      ),
    );
    expect(player.calls, ['play 1 0:01:00.000000']);

    store.handle(BookChanged(book(const Downloaded(), progress: started)));
    await tester.pump();
    await choose(tester, 'Resume');
    expect(sent.last, isA<PlayBook>());
  });

  group('bookmarks:', () {
    final bookmarks = [
      BookmarkView(
        id: 'sleep-1',
        chapter: 'Track 3',
        offset: const Duration(minutes: 2),
        time: const Duration(minutes: 12),
        createdAt: clock.now().subtract(const Duration(hours: 8)),
        isSleepStop: true,
      ),
      BookmarkView(
        id: 'a',
        chapter: 'Prologue',
        offset: const Duration(minutes: 1),
        time: const Duration(minutes: 1),
        createdAt: clock.now(),
        note: 'Good',
      ),
      BookmarkView(
        id: 'b',
        chapter: 'Track 129',
        offset: const Duration(seconds: 7),
        createdAt: clock.now(),
      ),
    ];

    Future<void> openList(WidgetTester tester) async {
      await pumpApp(tester);
      await openPage(tester);
      store.handle(BookmarksLoaded('1', bookmarks));
      await tester.pump();
      await tester.tap(find.text('3 bookmarks'));
      await tester.pumpAndSettle();
    }

    testWidgets('lead to their places', (tester) async {
      showBooks([book(const Downloaded())]);
      await openList(tester);
      expect(find.text('Track 3, 12:00, 8 hours ago'), findsOne);
      expect(find.text('Track 129, after 0:07'), findsOne);
      await tester.tap(find.text('Track 129, after 0:07'));
      expect(sent.whereType<PlayBook>(), isEmpty);
      await tester.tap(find.text('Where the sleep timer paused'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, const Duration(minutes: 12));
      expect(find.text('3 bookmarks'), findsOne);
    });

    testWidgets('can be changed and deleted', (tester) async {
      showBooks([book(const Downloaded())]);
      await openList(tester);
      await tester.tap(find.byTooltip('Change the bookmark at Prologue, 1:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit note'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect((sent.last as EditBookmark).note, '');

      await tester.tap(find.byTooltip('Change the bookmark at Track 3, 12:00'));
      await tester.pumpAndSettle();
      expect(find.text('Add note'), findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect((sent.last as DeleteBookmark).id, 'sleep-1');
      store.handle(const BookmarksLoaded('1', []));
      await tester.pump();
      expect(find.text('No bookmarks'), findsOne);
    });

    testWidgets('say on top of the page that a note is not saved', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await openList(tester);
      const edit = EditBookmark('a', 'A long note');
      store.handle(const CommandFailed(edit, 'Full'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("Your note couldn't be saved.").hitTestable(),
        findsOne,
      );
      await tester.tap(find.text('Retry').hitTestable());
      expect(sent.last, same(edit));
    });

    testWidgets('need a download to listen', (tester) async {
      showBooks();
      await openList(tester);
      expect(find.textContaining('Download the book to listen'), findsOne);
      await tester.tap(find.text('Good'));
      await tester.pumpAndSettle();
      expect(sent.whereType<PlayBook>(), isEmpty);
    });
  });

  group('Hardcover', () {
    Future<void> openSettings(WidgetTester tester) async {
      showBooks();
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
    }

    Future<void> connect(WidgetTester tester) async {
      await scrollTo(tester, find.text('Connect Hardcover'));
      await tester.tap(find.text('Connect Hardcover'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Roam sends their ISBNs'), findsOne);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
    }

    testWidgets('is connected in the browser after saying what it gets', (
      tester,
    ) async {
      await openSettings(tester);
      // Not every build can do that.
      expect(find.text('Connect Hardcover'), findsNothing);
      store.handle(const CatalogChanged(CatalogState.disconnected));
      await tester.pump();
      await connect(tester);
      expect(sent.last, isA<ConnectCatalog>());
      expect(find.text('Connecting…'), findsOne);
      store.handle(const CatalogSignInReady('https://hardcover.test'));
      await tester.pumpAndSettle();
      expect(browser.opened, ['https://hardcover.test']);
      // They can close the page, and try again.
      expect(find.text('Connecting…'), findsNothing);

      browser.comeBack('roam:/hardcover?code=a');
      await tester.pump();
      expect((sent.last as FinishCatalogSignIn).redirect, contains('code=a'));
      expect(find.text('Connecting…'), findsOne);
      store.handle(const CatalogChanged(CatalogState.connected));
      await tester.pumpAndSettle();
      expect(find.text('Hardcover is connected.'), findsOne);
      expect(find.text('Connected'), findsOne);
      CatalogCounted count({required bool isRunning}) =>
          CatalogCounted(found: 5, total: 8, isRunning: isRunning);
      store.handle(count(isRunning: true));
      await tester.pump();
      expect(find.textContaining('Looking up your books'), findsOne);
      store.handle(count(isRunning: false));
      await tester.pump();
      expect(find.text('Connected. It knows 5 of 8 books.'), findsOne);

      await scrollTo(tester, find.text('Disconnect Hardcover'));
      await tester.tap(find.text('Disconnect Hardcover'));
      expect(sent.last, isA<DisconnectCatalog>());
      store.handle(CommandFailed(sent.last, 'Full'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("Hardcover couldn't be disconnected."),
        findsOne,
      );
    });

    testWidgets('says why it is not connected, unless they said no', (
      tester,
    ) async {
      await openSettings(tester);
      store.handle(const CatalogChanged(CatalogState.disconnected));
      await tester.pump();
      browser.canOpen = false;
      await connect(tester);
      store.handle(const CatalogSignInReady('https://hardcover.test'));
      await tester.pumpAndSettle();
      expect(find.textContaining('needs a browser'), findsOne);

      for (final (problem, text) in [
        (ConnectProblem.unreachable, "can't be reached"),
        (ConnectProblem.failed, "couldn't be connected"),
      ]) {
        browser.comeBack('');
        store.handle(CatalogConnectFailed(problem));
        await tester.pumpAndSettle();
        expect(find.textContaining(text), findsOne);
        expect(find.text('Connecting…'), findsNothing);
      }
      await tester.pumpAndSettle(const Duration(seconds: 10));
      browser.comeBack('');
      store.handle(const CatalogConnectFailed(ConnectProblem.cancelled));
      await tester.pumpAndSettle();
      expect(find.textContaining("couldn't be connected"), findsNothing);
      expect(find.text('Connecting…'), findsNothing);
    });
  });

  testWidgets('manages the downloads', (tester) async {
    showBooks([
      book(const Downloaded()),
      const BookView(
        isbn: '2',
        title: 'Another',
        authors: '',
        download: DownloadWaiting(),
      ),
    ]);
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Downloads'));
    await tester.pump();
    expect(sent.last, isA<OpenDownloads>());
    store.handle(
      const DownloadsLoaded([
        DownloadView(isbn: '1', size: '336 MB'),
        DownloadView(isbn: '2', size: null),
      ], summary: '336 MB used, 12 GB free'),
    );
    await tester.pumpAndSettle();
    expect(find.text('336 MB used, 12 GB free'), findsOne);
    expect(find.text('336 MB'), findsOne);
    await tester.tap(find.byTooltip('Cancel download of Another'));
    expect((sent.last as RemoveDownload).isbn, '2');

    await tester.tap(find.byTooltip('Remove download of A Book'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect((sent.last as RemoveDownload).isbn, '1');
    store.handle(const DownloadsLoaded([], summary: '0 B used'));
    await tester.pump();
    expect(find.text('No downloads'), findsOne);
  });

  group('while the engine works,', () {
    /// What a page shows until its answer comes, fails, and comes after all.
    Future<void> checkStates(
      WidgetTester tester, {
      required String loading,
      required String failed,
      required String loaded,
      required bool Function(Command) isQuestion,
      required EngineEvent answer,
    }) async {
      // Mostly it is faster than this.
      expect(find.bySemanticsLabel(loading), findsNothing);
      await tester.pump(const Duration(milliseconds: 301));
      expect(find.bySemanticsLabel(loading), findsOne);

      store.handle(CommandFailed(sent.lastWhere(isQuestion), 'Full'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(loading), findsNothing);
      expect(find.text(failed), findsOne);
      final before = sent.length;
      await tester.ensureVisible(find.text('Try again'));
      await tester.tap(find.text('Try again'));
      expect(sent.skip(before).where(isQuestion), hasLength(1));
      await tester.pump();
      expect(find.text(failed), findsNothing);
      store.handle(answer);
      await tester.pumpAndSettle();
      expect(find.text(loaded), findsOne);

      // What is there stays, also if asking for it again fails.
      store.handle(CommandFailed(sent.lastWhere(isQuestion), 'Full'));
      await tester.pumpAndSettle();
      expect(find.text(loaded), findsOne);
    }

    /// Until the page is there, without waiting for what is on it.
    Future<void> settlePage(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
    }

    testWidgets('the page of a book says so', (tester) async {
      showBooks();
      await pumpApp(tester);
      await tester.tap(tile('A Book'));
      await settlePage(tester);
      await checkStates(
        tester,
        loading: 'Loading more about it…',
        failed: "More about this book couldn't be loaded.",
        loaded: 'Good',
        isQuestion: (command) => command is OpenBook,
        answer: const BookOpened(BookDetails(isbn: '1', description: 'Good')),
      );
    });

    testWidgets('the bookmarks say so', (tester) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      store.handle(const CommandFailed(OpenBookmarks('1'), 'Full'));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('Bookmarks'));
      await tester.tap(find.text('Bookmarks'));
      await settlePage(tester);
      await checkStates(
        tester,
        loading: 'Loading bookmarks',
        failed: "The bookmarks couldn't be loaded",
        loaded: 'No bookmarks',
        isQuestion: (command) => command is OpenBookmarks,
        answer: const BookmarksLoaded('1', []),
      );
    });

    testWidgets('a genre says so', (tester) async {
      showBooks();
      await pumpApp(tester);
      const group = GroupId(GroupKind.genre, 'Essays');
      openGroup(tester.element(find.byType(LibraryPage)), store, group);
      await settlePage(tester);
      await checkStates(
        tester,
        loading: 'Loading books',
        failed: "The books couldn't be loaded",
        loaded: 'You have 1 book in this genre: 1 not started',
        isQuestion: (command) => command is OpenGroup,
        answer: const GroupOpened(
          group,
          GroupView([
            GroupSection([GroupEntry('1')]),
          ]),
        ),
      );
    });

    testWidgets('the downloads say so', (tester) async {
      showBooks();
      await pumpApp(tester);
      openDownloads(tester.element(find.byType(LibraryPage)), store);
      await settlePage(tester);
      await checkStates(
        tester,
        loading: 'Loading downloads',
        failed: "The downloads couldn't be loaded",
        loaded: 'No downloads',
        isQuestion: (command) => command is OpenDownloads,
        answer: const DownloadsLoaded([], summary: '0 B used'),
      );
    });

    testWidgets('a page recovers after the engine stopped', (tester) async {
      showBooks();
      await pumpApp(tester);
      openDownloads(tester.element(find.byType(LibraryPage)), store);
      await settlePage(tester);
      store.handle(const EngineFailed('Stopped'));
      await tester.pumpAndSettle();
      expect(find.text("The downloads couldn't be loaded"), findsOne);
      await tester.tap(find.text('Try again'));
      expect(restarts, 1);
      showBooks();
      store.handle(const DownloadsLoaded([], summary: '0 B used'));
      await tester.pumpAndSettle();
      expect(find.text('No downloads'), findsOne);
    });

    testWidgets('a book says that it is starting, or why it cannot', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      await openPage(tester);
      Future<void> tapPlay() async {
        await tester.tap(find.text('Play'));
        await tester.pump();
      }

      await tapPlay();
      expect(find.text('Starting…'), findsNothing);
      await tester.pump(const Duration(milliseconds: 301));
      expect(find.text('Starting…'), findsOne);
      store.handle(PlaybackReady(item()));
      await tester.pump();
      expect(find.text('Starting…'), findsNothing);

      await tapPlay();
      store.handle(const AudioMissing('1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('download of this book is gone'), findsOne);

      await tapPlay();
      store.handle(CommandFailed(sent.last, 'Full'));
      await tester.pumpAndSettle();
      expect(find.text("The book couldn't be started."), findsOne);
      final before = sent.length;
      await tester.tap(find.text('Retry'));
      expect(sent.skip(before).whereType<PlayBook>(), hasLength(1));
      // The listener is asked for the place instead.
      store.handle(const PositionLost('1', chapters));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Starting…'), findsNothing);
    });

    testWidgets('what could not be saved can be tried again', (tester) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      const edit = EditBookmark('a', 'A long note');
      store.handle(const CommandFailed(edit, 'Full'));
      await tester.pumpAndSettle();
      expect(find.textContaining("Your note couldn't be saved."), findsOne);

      // Other messages don't take it away, since the note is nowhere else.
      await choose(tester, 'Archive');
      expect(find.text('Book archived'), findsOne);
      await tester.pumpAndSettle(const Duration(seconds: 10));
      expect(find.textContaining("Your note couldn't be saved."), findsOne);
      store.handle(CommandFailed(sent.last, 'Full'));
      await tester.pumpAndSettle();
      expect(find.textContaining("2 changes couldn't be saved."), findsOne);

      final before = sent.length;
      await tester.tap(find.text('Retry'));
      expect(sent.skip(before).first, same(edit));
      expect(sent.last, isA<SetArchived>());
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);

      store.handle(const CommandFailed(edit, 'Full'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dismiss'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);

      // Nobody has to know about these.
      store.handle(const CommandFailed(WantCovers([]), 'Full'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('trying again does not undo what was changed since', (
      tester,
    ) async {
      showBooks();
      await pumpApp(tester);
      const failed = ChangeSettings(Settings(speed: 125));
      store.handle(const CommandFailed(failed, 'Full'));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOne);
      store.changeSettings(const Settings(speed: 150));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
      expect(store.failed.value, isEmpty);
    });

    testWidgets('a book starts again from the place that was chosen', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      store
        ..playFrom('1', const Duration(minutes: 7))
        ..handle(CommandFailed(sent.last, 'Full'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      expect((sent.last as PlayBook).from, const Duration(minutes: 7));

      // Another book that starts takes the message away.
      store.handle(CommandFailed(sent.last, 'Full'));
      await tester.pump();
      store.play('2');
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('the book that the listener went back to goes on', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      store
        ..play('2')
        ..play('1');
      expect(player.calls.last, 'resume');
      final before = player.calls.length;
      store.handle(
        const PlaybackReady(
          PlaybackItem(
            isbn: '2',
            title: 'Another',
            authors: '',
            path: '/2',
            start: Duration.zero,
          ),
        ),
      );
      expect(player.calls, hasLength(before));
      await tester.pumpAndSettle();
    });

    testWidgets('pulling down ends also without an engine', (tester) async {
      showBooks();
      await pumpApp(tester);
      store.handle(const EngineFailed('Stopped'));
      var isDone = false;
      final refresh = store.library.refreshNow().then((_) => isDone = true);
      store.handle(const CommandFailed(RefreshLibrary(), 'Stopped'));
      await refresh;
      expect(isDone, isTrue);
    });

    testWidgets('forgets the books of an account that is removed', (
      tester,
    ) async {
      showBooks();
      await pumpApp(tester);
      expect(store.library.find('1'), isNotNull);
      store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(LibraryLoaded(viewId(), const []));
      expect(store.library.find('1'), isNull);
      await tester.pumpAndSettle();
    });
  });

  testWidgets('says why a download failed', (tester) async {
    showBooks([book(const DownloadFailed(DownloadProblem.noSpace))]);
    await pumpApp(tester);
    expect(find.bySemanticsLabel(RegExp('Not enough space')), findsOne);
    await choose(tester, 'Download again');
    expect(sent.last, isA<DownloadBook>());
  });

  group('the card to continue with a book', () {
    final card = find.byKey(ContinueCard.shapeKey);
    Rect page(WidgetTester tester) => tester.getRect(find.byType(PlayerPage));

    Future<void> tapContinue(WidgetTester tester) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      await tester.tap(find.text('Continue'));
      expect((sent.last as PlayBook).isbn, '1');
      await tester.pump();
      await tester.pump();
    }

    /// The player ends where [end] starts.
    Future<void> checkClosing(WidgetTester tester, Rect end) async {
      await tester.pump();
      var last = page(tester);
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(page(tester).top, greaterThan(last.top));
        last = page(tester);
      }
      expect(last.top, closeTo(end.top, 3));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
    }

    testWidgets('turns into the player, which then belongs to the bar', (
      tester,
    ) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      final before = tester.getRect(card);
      final library = tester.getRect(tile('A Book'));
      await tapContinue(tester);
      expect(page(tester).topCenter, before.topCenter);

      // Nothing in the library moves when the book is there before the player is.
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('A Book'), findsWidgets);
      player.tell(playback());
      await tester.pump();
      expect(tester.getRect(card), before);
      expect(tester.getRect(tile('A Book')), library);
      expect(find.byType(PlayerBarControls), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      expect(page(tester).topLeft, Offset.zero);
      expect(find.byTooltip('Pause'), findsOne);
      expect(find.text('1:00'), findsOne);

      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pump();
      await tester.pump();
      expect(card, findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(find.byType(PlayerBarControls), findsOne);

      // Once nothing plays, the card is back, and works again.
      player.tell(null);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsOne);
    });

    testWidgets('shows the book in the player while it takes long to start', (
      tester,
    ) async {
      await tapContinue(tester);
      await tester.pumpAndSettle();
      final inPlayer = find.byType(PlayerPage);
      Finder there(Finder finder) =>
          find.descendant(of: inPlayer, matching: finder);
      expect(there(find.text('A Book')), findsOne);
      expect(there(find.text('An Author')), findsOne);
      // Nothing says yet where in its chapter it will start.
      expect(tester.widget<Slider>(there(find.byType(Slider))).value, 0);
      await tester.pump(const Duration(milliseconds: 300));
      expect(there(find.byTooltip('Starting')), findsOne);
      final cover = tester.getRect(there(find.byType(Cover)));

      // There is nothing to control yet.
      await tester.tap(there(find.byTooltip('Bookmarks')), warnIfMissed: false);
      await tester.tap(
        there(find.byTooltip('Forward 30 seconds')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(player.calls, isEmpty);

      store.handle(PlaybackReady(item(start: const Duration(minutes: 1))));
      expect(player.calls, hasLength(1));
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      // Only what is new appears.
      expect(tester.getRect(there(find.byType(Cover))), cover);
      expect(there(find.text('Prologue')), findsOne);
      await tester.tap(there(find.byTooltip('Forward 30 seconds')));
      expect(player.calls, hasLength(2));
      final bar = tester.view.physicalSize.height - 104;
      await tester.pageBack();
      await checkClosing(tester, Rect.fromLTWH(16, bar, 380, 96));
      expect(card, findsNothing);
    });

    testWidgets('stays when the login expires while the book starts', (
      tester,
    ) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      final before = tester.getRect(card);
      await tapContinue(tester);
      store.handle(signedOut);
      await tester.pumpAndSettle();
      store.handle(const AudioMissing('1'));
      await tester.pump();
      await checkClosing(tester, before);
      expect(card, findsNothing);
      expect(find.text('Sign back in'), findsOne);
    });

    testWidgets('is back if the book cannot be started', (tester) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      final before = tester.getRect(card);
      await tapContinue(tester);
      await tester.pumpAndSettle();
      store.handle(const AudioMissing('1'));
      await tester.pump();
      await checkClosing(tester, before);
      expect(tester.getRect(card), before);
      expect(find.byType(SnackBar), findsOne);

      // Also before the player is all there.
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      store.handle(const AudioMissing('1'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(card, findsOne);
    });

    testWidgets('waits for the listener to say where they were', (
      tester,
    ) async {
      await tapContinue(tester);
      await tester.pumpAndSettle();
      store.handle(const PositionLost('1', chapters));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsOne);
      await tester.tap(find.text('Choose a chapter'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsOne);
      await tester.tap(find.text('Track 2'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, const Duration(minutes: 5));
      expect(find.byType(PlayerPage), findsOne);

      // They can also not say it.
      store.handle(const PositionLost('1', chapters));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(card, findsOne);
    });

    testWidgets('is there when the player is closed before the book starts', (
      tester,
    ) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      final before = tester.getRect(card);
      await tapContinue(tester);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await checkClosing(tester, before);
      expect(card, findsOne);
      player.tell(playback());
      await tester.pump();
      expect(card, findsNothing);
      expect(find.byType(PlayerBarControls), findsOne);
      expect(find.byType(PlayerPage), findsNothing);
    });
  });

  group('the page of a book', () {
    BookView one(String isbn, {String authors = 'An Author'}) => BookView(
      isbn: isbn,
      title: 'Title $isbn',
      authors: authors,
      authorNames: [authors],
      download: const Downloaded(),
    );
    Rect coverOn(WidgetTester tester, String title) => tester.getRect(
      find.descendant(of: tile(title), matching: find.byType(Cover)),
    );
    Rect page(WidgetTester tester) => tester.getRect(find.byType(BookPage));

    /// Where the cover that moves is, by its icon.
    Offset movingCover(WidgetTester tester) =>
        tester.getCenter(find.byIcon(Icons.menu_book_rounded).last);

    /// The page always goes on in the same direction, and ends around the cover.
    Future<void> checkClosing(WidgetTester tester, Rect cover) async {
      await tester.pump();
      var last = page(tester);
      for (var i = 0; i < 14; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        final now = page(tester);
        expect(now.width, lessThan(last.width));
        last = now;
      }
      expect(last.width, closeTo(cover.width, 3));
      expect(last.top, closeTo(cover.top, 3));
      expect(last.center.dx, closeTo(cover.center.dx, 3));
      expect((movingCover(tester) - cover.center).distance, lessThan(3));
      await tester.pumpAndSettle();
      expect(find.byType(BookPage), findsNothing);
    }

    testWidgets('grows out of the cover, and shrinks back into it', (
      tester,
    ) async {
      showBooks([for (var i = 1; i <= 6; i++) one('$i')]);
      await pumpApp(tester);
      final cover = coverOn(tester, 'Title 5');
      await tester.tap(tile('Title 5'));
      await tester.pump();
      await tester.pump();
      expect(page(tester).topCenter, cover.topCenter);
      expect(page(tester).width, cover.width);
      expect((movingCover(tester) - cover.center).distance, lessThan(0.1));
      await tester.pump(const Duration(milliseconds: 40));
      expect(coverOn(tester, 'Title 1').left, 16);
      final Size(:width, :height) = tester.getSize(
        find
            .ancestor(
              of: find.byIcon(Icons.menu_book_rounded).last,
              matching: find.byType(ClipRRect),
            )
            .first,
      );
      expect(width, closeTo(height, 0.1));
      await tester.pumpAndSettle();
      expect(page(tester), Offset.zero & const Size(412, 915));

      await tester.pageBack();
      await checkClosing(tester, cover);
    });

    testWidgets('shrinks into the cover where it is by then', (tester) async {
      showBooks([for (var i = 1; i <= 6; i++) one('$i')]);
      await pumpApp(tester);
      final first = coverOn(tester, 'Title 1');
      for (final swipes in [false, true]) {
        final isbn = swipes ? '4' : '5';
        await tester.tap(tile('Title $isbn'));
        await tester.pumpAndSettle();
        store.handle(
          LibraryChanged(
            viewId(),
            isbns: [
              isbn,
              for (var i = 1; i <= 6; i++)
                if ('$i' != isbn) '$i',
            ],
          ),
        );
        await tester.pumpAndSettle();
        if (swipes) {
          await swipeBack(tester, 'startBackGesture', 0);
          await tester.pump();
          await swipeBack(tester, 'updateBackGestureProgress', 0.5);
          await tester.pump();
          await tester.pump();
          expect(page(tester).width, inExclusiveRange(200, 400));
          await swipeBack(tester, 'commitBackGesture');
        } else {
          await tester.pageBack();
        }
        await checkClosing(tester, first);
      }
    });

    for (final swipes in [false, true]) {
      Future<void> close(WidgetTester tester) async {
        if (swipes) {
          await swipeBack(tester, 'startBackGesture', 0);
          await tester.pump();
          await swipeBack(tester, 'updateBackGestureProgress', 0.5);
          await tester.pump();
          await swipeBack(tester, 'commitBackGesture');
        } else {
          await tester.pageBack();
        }
      }

      testWidgets('fades if its cover is gone, '
          '${swipes ? 'after a swipe' : 'with the button'}', (tester) async {
        showBooks([one('1'), one('2')]);
        await pumpApp(tester);
        await tester.tap(tile('Title 2'));
        await tester.pumpAndSettle();
        store.handle(LibraryChanged(viewId(), isbns: const ['1']));
        await tester.pumpAndSettle();
        await close(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 80));
        expect(page(tester).width, inExclusiveRange(412 * 0.89, 412));
        expect(page(tester).center.dx, closeTo(206, 0.1));
        await tester.pumpAndSettle();
        expect(find.byType(BookPage), findsNothing);
      });

      testWidgets('shrinks into a cover that is only just back, '
          '${swipes ? 'after a swipe' : 'with the button'}', (tester) async {
        showBooks([book(const Downloaded(), progress: started)], '1');
        await pumpApp(tester);
        await tester.tap(find.text('A Book').first);
        await tester.pumpAndSettle();
        // The card to continue isn't there while something plays.
        player.tell(playback(isPlaying: false));
        await tester.pumpAndSettle();
        player.tell(null);
        await tester.pumpAndSettle();
        await close(tester);
        await tester.pumpAndSettle();
        expect(find.byType(BookPage), findsNothing);
        await tester.tap(find.text('Continue'));
        expect((sent.last as PlayBook).isbn, '1');
      });
    }

    testWidgets('stays where it is while another page closes over it', (
      tester,
    ) async {
      showBooks([one('1'), one('2')]);
      await pumpApp(tester);
      await tester.tap(tile('Title 1'));
      await tester.pumpAndSettle();
      Future<void> openAuthor() async {
        await tester.tap(find.text('An Author'));
        await tester.pump();
        const author = GroupId.author('An Author');
        store.handle(
          const GroupOpened(
            author,
            GroupView([
              GroupSection([GroupEntry('1'), GroupEntry('2')]),
            ]),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(GroupPage), findsOne);
      }

      await openAuthor();
      await swipeBack(tester, 'startBackGesture', 0);
      await tester.pump();
      await swipeBack(tester, 'updateBackGestureProgress', 0.5);
      await tester.pump();
      await tester.pump();
      expect(page(tester), Offset.zero & const Size(412, 915));
      // The author's page has the same cover, which doesn't leave that yet.
      expect(
        find.descendant(
          of: find.byType(BookPage),
          matching: find.byIcon(Icons.menu_book_rounded),
        ),
        findsOne,
      );
      await swipeBack(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.byType(GroupPage), findsNothing);

      // The same book can be opened from there, on top of its own page.
      await openAuthor();
      final cover = coverOn(tester, 'Title 1');
      await tester.tap(tile('Title 1'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      expect(
        tester.getRect(find.byType(BookPage).last).top,
        closeTo(cover.top, 3),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GroupPage), findsOne);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(page(tester), Offset.zero & const Size(412, 915));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(BookPage), findsNothing);
    });

    testWidgets('is there before its details', (tester) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      expect(sent.whereType<OpenBook>().single.isbn, '1');
      expect(find.text('An Author'), findsOne);

      store.handle(
        const BookOpened(
          BookDetails(isbn: '1', narrators: ['A Narrator'], year: 2015),
        ),
      );
      await tester.pump();
      expect(find.text('A Narrator'), findsOne);
      expect(find.text('Genres'), findsNothing);
      expect(find.bySemanticsLabel('Published 2015'), findsOne);
      // Libro.fm can say something else, such as the genres after an update of the app.
      final before = sent.whereType<OpenBook>().length;
      store.handle(const RefreshEnded(null));
      expect(sent.whereType<OpenBook>(), hasLength(before + 1));
      await tester.tap(find.text('Download'));
      expect(sent.last, isA<DownloadBook>());
    });

    testWidgets('plays a chapter, once it is downloaded', (tester) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      store.handle(const BookOpened(BookDetails(isbn: '1')));
      final before = sent.whereType<OpenBook>().length;
      store.handle(BookChanged(book(const Downloaded())));
      expect(sent.whereType<OpenBook>(), hasLength(before + 1));
      store.handle(
        const BookOpened(BookDetails(isbn: '1', chapters: chapters)),
      );
      await tester.pump();
      final chaptersButton = find.byTooltip('3 chapters');
      final play = tester.getRect(find.text('Play'));
      final chaptersAt = tester.getRect(chaptersButton);
      expect(chaptersAt.center.dy, closeTo(play.center.dy, 1));
      expect(chaptersAt.left, greaterThan(play.right));
      await tester.tap(chaptersButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Track 3'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, const Duration(minutes: 10));
    });

    testWidgets('has the start of a long description, and all of it', (
      tester,
    ) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      Future<double> show(String description) async {
        store.handle(
          BookOpened(BookDetails(isbn: '1', description: description)),
        );
        await tester.pump();
        return tester.getSize(find.text(description)).height;
      }

      await show('Good.');
      expect(find.text('Read more'), findsNothing);

      final long = 'It is about a lot of things. ' * 30;
      final start = await show(long);
      await tester.ensureVisible(find.text('Read more'));
      await tester.pump();
      await tester.tap(find.text('Read more'));
      await tester.pump();
      expect(tester.getSize(find.text(long)).height, greaterThan(2 * start));
      await tester.ensureVisible(find.text('Read less'));
      await tester.pump();
      await tester.tap(find.text('Read less'));
      await tester.pump();
      expect(tester.getSize(find.text(long)).height, start);
    });

    testWidgets('says how long it takes at its speed too', (tester) async {
      final semantics = tester.ensureSemantics();
      void show({int? ownSpeed}) => showBooks([
        BookView(
          isbn: '1',
          title: 'A Book',
          authors: 'An Author',
          ownSpeed: ownSpeed,
        ),
      ]);
      show();
      await pumpApp(tester);
      await openPage(tester);
      store.handle(
        const BookOpened(
          BookDetails(
            isbn: '1',
            length: Duration(hours: 10, minutes: 30),
            year: 2015,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('10 h 30 min  ·  2015'), findsOne);

      // The speed for all books.
      store.handle(const SettingsChanged(Settings(speed: 150)));
      await tester.pump();
      expect(find.text('10 h 30 min (7 h at 1.5×)  ·  2015'), findsOne);
      expect(
        find.bySemanticsLabel(
          '10 h 30 min, 7 h at 1.5 times the speed, Published 2015',
        ),
        findsOne,
      );

      // Its own counts more.
      show(ownSpeed: 200);
      await tester.pump();
      expect(find.text('10 h 30 min (5 h 15 min at 2×)  ·  2015'), findsOne);
      show(ownSpeed: 100);
      await tester.pump();
      expect(find.text('10 h 30 min  ·  2015'), findsOne);
      semantics.dispose();
    });

    testWidgets('leads to Libro.fm, also without Hardcover', (tester) async {
      showBooks();
      await pumpApp(tester);
      await choose(tester, 'Book on Libro.fm');
      expect(browser.opened, ['https://libro.fm/audiobooks/1']);
      await openPage(tester);
      browser.canOpen = false;
      await chooseOnPage(tester, 'Book on Libro.fm');
      expect(browser.opened, hasLength(2));
      expect(find.text('This needs a browser.'), findsOne);
    });

    testWidgets('has a full cast below the buttons', (tester) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      Future<bool> isBelow(int narrators) async {
        store.handle(
          BookOpened(
            BookDetails(
              isbn: '1',
              narrators: [for (var i = 1; i <= narrators; i++) 'Voice $i'],
            ),
          ),
        );
        await tester.pump();
        return tester.getTopLeft(find.text('Voice 1')).dy >
            tester.getTopLeft(find.text('Download')).dy;
      }

      expect(await isBelow(3), isFalse);
      expect(await isBelow(4), isTrue);
      expect(find.text('Narrators'), findsOne);
    });

    testWidgets('has all of a long name with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      // Each of them wraps at another place.
      for (var length = 5; length < 40; length++) {
        final name = 'Long ${'x' * length} 11';
        store.handle(
          BookOpened(BookDetails(isbn: '1', series: name, seriesName: name)),
        );
        await tester.pump();
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: find.text(name), matching: find.byType(RichText)),
        );
        expect(
          text.size.height,
          text.getMaxIntrinsicHeight(text.size.width),
          reason: name,
        );
      }
    });

    testWidgets('marks a book as finished, and back', (tester) async {
      showBooks([book(const Downloaded(), progress: started)]);
      await pumpApp(tester);
      await openPage(tester);
      await chooseOnPage(tester, 'Mark as finished');
      expect((sent.last as SetFinished).isFinished, isTrue);

      const finished = BookProgress(
        percent: 100,
        text: 'Finished',
        isFinished: true,
      );
      store.handle(BookChanged(book(const Downloaded(), progress: finished)));
      await tester.pump();
      await chooseOnPage(tester, 'Mark as not finished');
      expect((sent.last as SetFinished).isFinished, isFalse);
    });

    testWidgets('cancels a download', (tester) async {
      showBooks([book(const Downloading(42))]);
      await pumpApp(tester);
      await openPage(tester);
      await tester.tap(find.text('Cancel download'));
      expect(sent.last, isA<RemoveDownload>());
    });

    testWidgets('removes a download after asking, and stops playing it', (
      tester,
    ) async {
      showBooks([book(const Downloaded(), progress: started)]);
      await pumpApp(tester);
      await openPage(tester);
      expect(find.text('Resume'), findsOne);
      player.tell(playback(isPlaying: false));

      await chooseOnPage(tester, 'Remove download');
      expect(sent.whereType<RemoveDownload>(), isEmpty);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(sent.last, isA<RemoveDownload>());
      expect(player.calls, ['stop']);
    });

    testWidgets('removes the download when archiving, until that is undone', (
      tester,
    ) async {
      showBooks([book(const Downloaded(), progress: started)]);
      await pumpApp(tester);
      await openPage(tester);
      player.tell(playback(isPlaying: false));

      await chooseOnPage(tester, 'Archive');
      await tester.pumpAndSettle();
      expect(sent.whereType<RemoveDownload>().single.isbn, '1');
      expect((sent.last as SetArchived).isArchived, isTrue);
      expect(player.calls, ['stop']);

      await tester.tap(find.text('Undo'));
      expect(sent.whereType<DownloadBook>().single.isbn, '1');
      expect((sent.last as SetArchived).isArchived, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets(
      'downloads nothing when a book without a download is archived',
      (tester) async {
        showBooks([book(const NotDownloaded())]);
        await pumpApp(tester);
        await openPage(tester);
        await chooseOnPage(tester, 'Archive');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Undo'));
        expect((sent.last as SetArchived).isArchived, isFalse);
        expect(sent.whereType<RemoveDownload>(), isEmpty);
        expect(sent.whereType<DownloadBook>(), isEmpty);
        await tester.pumpAndSettle();
      },
    );
  });

  group('player:', () {
    test('saves where the listener is, except after an error', () {
      player.tell(playback());
      final saved = sent.last as SavePosition;
      expect((saved.isbn, saved.position), ('1', const Duration(minutes: 1)));

      final before = sent.length;
      player
        ..tell(playback(hasFailed: true, position: Duration.zero))
        ..tell(null);
      // Only that it stopped, where it was before.
      final last = sent.skip(before).single as SavePosition;
      expect(last.position, const Duration(minutes: 1));
      expect(last.isPlaying, isFalse);
      expect(store.playback.state.value, isNull);
    });

    test('asks where to continue only after a long pause', () {
      player.tell(playback(isPlaying: false));
      store.play('1');
      expect(player.calls, ['resume']);

      player
        ..calls.clear()
        ..tell(playback(isPlaying: false, ago: const Duration(minutes: 2)));
      store.play('1');
      expect(player.calls, isEmpty);
      expect((sent.last as PlayBook).isbn, '1');
      store.handle(PlaybackReady(item(start: const Duration(minutes: 9))));
      expect(player.calls, ['seek 0:09:00.000000', 'resume']);
    });

    test('follows another device while it is paused', () {
      const moved = PositionMoved('1', Duration(minutes: 9));
      player.tell(playback());
      store.handle(moved);
      expect(player.calls, isEmpty);
      // It was started by a headset a moment ago.
      store.handle(
        const PositionMoved('1', Duration(minutes: 8), evenIfPlaying: true),
      );
      expect(player.calls, ['seek 0:08:00.000000']);
      player
        ..calls.clear()
        ..tell(playback(isPlaying: false));
      store
        ..handle(const PositionMoved('2', Duration(minutes: 3)))
        ..handle(moved);
      expect(player.calls, ['seek 0:09:00.000000']);
    });

    test('continues the last book when Android asks', () async {
      final found = player.findLastPlayed();
      expect(sent.last, isA<FindLastPlayed>());
      store.handle(LastPlayedFound(item()));
      expect((await found)?.isbn, '1');
      player.tell(playback());
      expect(store.playback.chapters, hasLength(3));

      // Android waits for an answer, whatever happens.
      final second = player.findLastPlayed();
      store.handle(const EngineFailed('Stopped'));
      expect(await second, isNull);
      final third = player.findLastPlayed();
      expect(restarts, 1);
      store.handle(const LastPlayedFound(null));
      expect(await third, isNull);
    });

    testWidgets('has the chapters', (tester) async {
      showBooks([book(const Downloaded())]);
      store.handle(PlaybackReady(item()));
      await pumpApp(tester);
      player.calls.clear();
      void at(int minutes, [int seconds = 0]) => player.tell(
        playback(
          isPlaying: false,
          position: Duration(minutes: minutes, seconds: seconds),
        ),
      );
      at(5, 2);
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      expect(find.text('Track 2'), findsOne);

      await tester.tap(find.byTooltip('Next chapter'));
      expect(player.calls.last, 'seek 0:10:00.000000');
      // Just started, so this is about the one before.
      await tester.tap(find.byTooltip('Previous chapter'));
      expect(player.calls.last, 'seek 0:00:00.000000');
      at(5, 4);
      await tester.tap(find.byTooltip('Previous chapter'));
      expect(player.calls.last, 'seek 0:05:00.000000');

      at(11);
      await tester.pump();
      expect(find.text('Track 3'), findsOne);
      final calls = player.calls.length;
      await tester.tap(find.byTooltip('Next chapter'));
      expect(player.calls, hasLength(calls));

      await tester.tap(find.text('Track 3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Prologue'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, Duration.zero);
      store.handle(PlaybackReady(item()));
      expect(player.calls.skip(calls), ['seek 0:00:00.000000', 'resume']);
      expect(find.byTooltip('Next chapter'), findsOne);
    });

    testWidgets('has the times and the seek bar of the chapter', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      showBooks([book(const Downloaded())]);
      store.handle(PlaybackReady(item()));
      await pumpApp(tester);
      void at(Duration position, {int speed = 100}) => player.tell(
        playback(isPlaying: false, position: position, speed: speed),
      );
      at(const Duration(minutes: 6));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      expect(find.text('1:00'), findsOne);
      expect(find.text('-4:00'), findsOne);
      Slider slider() => tester.widget(find.byType(Slider));
      expect(slider().value / slider().max, closeTo(0.2, 0.001));

      // What is left depends on the speed, and what was played doesn't.
      at(const Duration(minutes: 6), speed: 200);
      await tester.pump();
      expect(find.text('1:00'), findsOne);
      expect(find.text('-2:00'), findsOne);

      // The last one ends with the book.
      at(const Duration(minutes: 70));
      await tester.pump();
      expect(find.text('1:00:00'), findsOne);
      expect(find.text('-50:00'), findsOne);

      // Skipping can lead to another chapter.
      at(const Duration(minutes: 5, seconds: 5));
      await tester.pump();
      expect(
        find.semantics.byLabel('Position in the chapter'),
        isSemantics(
          isSlider: true,
          value: '0 minutes 5 seconds',
          increasedValue: '0 minutes 35 seconds',
          decreasedValue: '4 minutes 50 seconds',
        ),
      );
      semantics.dispose();
    });

    testWidgets('stays in the chapter while its seek bar is dragged', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      store.handle(PlaybackReady(item()));
      await pumpApp(tester);
      player.tell(
        playback(isPlaying: false, position: const Duration(minutes: 6)),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      player.calls.clear();

      final bar = tester.getRect(find.byType(Slider));
      final finger = await tester.startGesture(bar.center);
      await tester.pump();
      await finger.moveTo(bar.centerRight);
      await tester.pump();
      // That is also where the next one starts.
      expect(find.text('5:00'), findsOne);
      expect(find.text('Track 2'), findsOne);
      // The book goes on in the meantime.
      player.tell(
        playback(isPlaying: false, position: const Duration(minutes: 11)),
      );
      await tester.pump();
      expect(find.text('Track 2'), findsOne);
      await finger.moveTo(bar.centerLeft);
      await tester.pump();
      expect(find.text('0:00'), findsOne);
      expect(player.calls, isEmpty);
      await finger.up();
      await tester.pump();
      expect(player.calls, ['seek 0:05:00.000000']);
      expect(find.text('Track 3'), findsOne);
    });

    testWidgets('shows the chapter that plays, without space around the list', (
      tester,
    ) async {
      final many = [
        for (var i = 0; i < 100; i++)
          ChapterView(
            title: 'Track ${i + 1}',
            start: Duration(minutes: i),
          ),
      ];
      showBooks();
      await pumpApp(tester);
      for (final (current, first, last) in [
        (0, 1, null),
        (1, 1, null),
        (50, null, null),
        (99, null, 100),
      ]) {
        openChapters(
          tester.element(find.byType(LibraryPage)),
          many,
          current: current,
          onChosen: (_) {},
        );
        await tester.pumpAndSettle();
        expect(find.text('Track ${current + 1}').hitTestable(), findsOne);
        Rect row(int number) =>
            tester.getRect(find.widgetWithText(ListTile, 'Track $number'));
        if (first != null) {
          expect(row(first).top, tester.getRect(find.byType(ChapterList)).top);
        }
        if (last != null) expect(row(last).bottom, 915);
        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('has the chapters next to the page, until they are closed', (
      tester,
    ) async {
      showBooks();
      await pumpApp(tester);
      final list = find.byType(ChapterList);
      final close = <String, Future<void> Function()>{
        'button': () => tester.tap(find.byTooltip('Close')),
        'swipe': () => tester.fling(list, const Offset(200, 0), 1000),
        'tap next to it': () => tester.tapAt(const Offset(20, 400)),
        'back': () => tester.binding.handlePopRoute(),
      };
      for (final MapEntry(key: how, value: close) in close.entries) {
        openChapters(
          tester.element(find.byType(LibraryPage)),
          chapters,
          current: null,
          onChosen: (_) => fail('Nothing was chosen'),
        );
        await tester.pumpAndSettle();
        expect(tester.getTopRight(list).dx, 412);
        expect(tester.getTopLeft(list).dx, greaterThanOrEqualTo(48));
        await close();
        await tester.pumpAndSettle();
        expect(list, findsNothing, reason: how);
        expect(find.byType(LibraryPage).hitTestable(), findsOne, reason: how);
      }
    });

    testWidgets('stops a book whose place is gone, and asks when the app is '
        'opened', (tester) async {
      showBooks([book(const Downloaded())]);
      // By a headset.
      player.tell(playback());
      store
        ..handle(const PositionLost('1', chapters))
        ..handle(const PositionLost('1', chapters));
      expect(player.calls, ['pause', 'pause']);
      player.tell(playback(isPlaying: false));
      await pumpApp(tester);
      await tester.pumpAndSettle();
      expect(find.text('Where were you?'), findsOne);
    });

    testWidgets('asks where to continue when the place is gone', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      store.handle(const PositionLost('1', chapters));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose a chapter'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Track 2'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, const Duration(minutes: 5));

      // Again, and this time they don't want to.
      final before = sent.length;
      store.handle(const PositionLost('1', chapters));
      await tester.pumpAndSettle();
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();
      expect(sent, hasLength(before));

      store.handle(const PositionLost('1', chapters));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start over'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, Duration.zero);
    });

    testWidgets('has all controls on its page, and some below others', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(
        playback(isPlaying: false, position: const Duration(seconds: 10)),
      );
      await tester.pump();
      expect(find.byTooltip('A Book'), findsOne);
      await tester.tap(find.byTooltip('Resume'));

      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      expect(find.text('0:10'), findsOne);
      expect(find.text('-1:59:50'), findsOne);
      await tester.tap(find.byTooltip('Forward 30 seconds'));
      // Not before the start.
      await tester.tap(find.byTooltip('Back 15 seconds'));
      expect(player.calls, [
        'resume',
        'seek 0:00:40.000000',
        'seek 0:00:00.000000',
      ]);

      player.tell(playback());
      await tester.pump();
      await tester.tap(find.byTooltip('Pause'));
      expect(player.calls.last, 'pause');
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
    });

    testWidgets('moves its seek bar by as much as the skip buttons for screen '
        'readers and keyboards', (tester) async {
      final semantics = tester.ensureSemantics();
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      final bar = find.semantics.byLabel('Position');
      expect(
        bar,
        isSemantics(
          isSlider: true,
          value: '1 minute 0 seconds',
          increasedValue: '1 minute 30 seconds',
          decreasedValue: '0 minutes 45 seconds',
        ),
      );
      tester.semantics.increase(bar);
      expect(player.calls.last, 'seek 0:01:30.000000');
      tester.semantics.decrease(bar);
      expect(player.calls.last, 'seek 0:00:45.000000');

      // The keyboard gets there, and doesn't need the slider itself.
      bool isOnBar() =>
          primaryFocus!.context!
              .findAncestorWidgetOfExactType<CallbackShortcuts>() !=
          null;
      for (var i = 0; i < 12 && !isOnBar(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(player.calls.last, 'seek 0:01:30.000000');
      semantics.dispose();
    });

    testWidgets('says when the place cannot be saved, also without it', (
      tester,
    ) async {
      const text = "Your place can't be saved";
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      // Also without a player, such as after marking a book.
      store.handle(const ProgressSaveChanged(isWorking: false));
      await tester.pump();
      expect(find.textContaining(text), findsOne);
      await openPage(tester);
      expect(find.textContaining(text), findsOne);

      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      expect(find.textContaining(text), findsOne);
      store.handle(const ProgressSaveChanged(isWorking: true));
      await tester.pump();
      expect(find.textContaining(text), findsNothing);

      // The next engine finds out by itself.
      store
        ..handle(const ProgressSaveChanged(isWorking: false))
        ..handle(const EngineFailed('Stopped'))
        ..restart();
      await tester.pump();
      expect(find.textContaining(text), findsNothing);
    });

    testWidgets('has its controls on the screen when held sideways', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(915, 412);
      addTearDown(tester.view.reset);
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Resume').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Resume').last);
      expect(player.calls, ['resume']);
    });

    testWidgets('asks once for a cover that does not come', (tester) async {
      showBooks([
        const BookView(
          isbn: '1',
          title: 'A Book',
          authors: '',
          coverUrl: 'https://a.test/1.jpg',
          download: Downloaded(),
        ),
      ]);
      await pumpApp(tester);
      player.tell(playback());
      await tester.pump();
      final before = sent.whereType<WantCovers>().length;
      // Moves every second.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(sent.whereType<WantCovers>(), hasLength(before));
      player.tell(playback(isPlaying: false));
      await tester.pump();
    });

    testWidgets('has a line along the bottom of its bar for how far it is', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      Future<Rect> lineAt(Duration position) async {
        player.tell(playback(isPlaying: false, position: position));
        await tester.pump();
        return tester.getRect(find.byKey(PlayerBarControls.lineKey));
      }

      final start = await lineAt(Duration.zero);
      final bar = tester.getRect(find.byType(PlayerBarControls));
      expect(start.bottomLeft, bar.bottomLeft);
      final middle = await lineAt(const Duration(hours: 1));
      expect(middle.right, bar.center.dx);
      final end = await lineAt(const Duration(hours: 2));
      // The round corners cut off as much of both ends, so all of it can be seen.
      expect(bar.right - end.right, start.right - bar.left);
      expect(start.right, greaterThan(bar.left));
    });

    testWidgets('only moves on the page that is on the screen', (tester) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback());
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      final built = <Element>[];
      debugOnRebuildDirtyWidget = (element, _) => built.add(element);
      await tester.pump(const Duration(seconds: 1));
      debugOnRebuildDirtyWidget = null;
      Iterable<Type> types() =>
          built.map((element) => element.widget.runtimeType);
      expect(types(), contains(PositionBuilder));
      for (final element in built) {
        expect(TickerMode.valuesOf(element).enabled, isTrue);
      }
      // Nor does the cover.
      expect(types(), isNot(contains(Cover)));

      // It is right when the page is there again.
      player.tell(playback(position: const Duration(minutes: 31)));
      final semantics = tester.ensureSemantics();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp(r'^A Book, 1 h 2\d min left$')),
        findsOne,
      );
      player.tell(playback(isPlaying: false));
      await tester.pump();
      semantics.dispose();
    });

    testWidgets('has the most important controls over every page', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false, position: Duration.zero));
      await tester.pump();
      IconButton chapters() => tester.widget(
        find.widgetWithIcon(IconButton, Icons.format_list_bulleted_rounded),
      );
      expect(chapters().onPressed, isNull);

      store.handle(PlaybackReady(item()));
      player.tell(playback(position: const Duration(minutes: 6)));
      await tester.pump();
      player.calls.clear();
      await tester.tap(find.byTooltip('Forward 30 seconds'));
      await tester.tap(find.byTooltip('Back 15 seconds'));
      expect(player.calls, ['seek 0:06:30.000000', 'seek 0:05:45.000000']);
      await tester.tap(find.byTooltip('Pause'));
      expect(player.calls.last, 'pause');

      player.tell(
        playback(isPlaying: false, position: const Duration(minutes: 6)),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('Chapters'));
      await tester.pumpAndSettle();
      expect(tester.widget<ChapterList>(find.byType(ChapterList)).current, 1);
      await tester.tap(find.text('Track 3'));
      await tester.pumpAndSettle();
      expect((sent.last as PlayBook).from, const Duration(minutes: 10));

      player.tell(playback(isPlaying: false, hasFailed: true));
      await tester.pump();
      expect(find.textContaining("can't be played"), findsOne);
    });

    testWidgets(
      'has a bar at the top that pages scroll under, with their title '
      'once that is gone',
      (tester) async {
        final semantics = tester.ensureSemantics();
        showBooks([
          for (var i = 1; i <= 40; i++)
            BookView(isbn: '$i', title: 'Book $i', authors: 'An Author'),
        ]);
        await pumpApp(tester);
        await tester.pumpAndSettle();
        final title = find.text('Library');
        // Only one of them can be read.
        expect(title, findsExactly(2));
        expect(find.bySemanticsLabel('Library'), findsOne);
        final bar = tester.getRect(find.byType(AppBar));

        await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
        await tester.pumpAndSettle();
        expect(find.bySemanticsLabel('Library'), findsOne);
        // Books are behind it, and it has no color to hide them.
        expect(
          tester.widgetList<BookTile>(find.byType(BookTile)).where((tile) {
            final rect = tester.getRect(find.byWidget(tile));
            return rect.top < bar.bottom && rect.bottom > bar.top;
          }),
          isNotEmpty,
        );
        expect(
          tester.widget<AppBar>(find.byType(AppBar)).backgroundColor!.a,
          0,
        );

        // What a keyboard or a screen reader goes to isn't behind it.
        final behind = find.byType(BookTile).first;
        tester.renderObject(behind).showOnScreen();
        await tester.pumpAndSettle();
        expect(tester.getRect(behind).top, greaterThanOrEqualTo(bar.bottom));
        semantics.dispose();
      },
    );

    testWidgets('has a bar that stays where it is while pages change', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      Rect bar() => tester.getRect(find.byTooltip('Resume'));
      final before = bar();

      /// One bar on the screen, at every moment.
      Future<void> checkWhilePagesChange() async {
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          expect(find.byTooltip('Resume'), findsOne);
          expect(bar(), before);
        }
        await tester.pumpAndSettle();
      }

      await tester.tapAt(
        tester.getTopLeft(tile('A Book')) + const Offset(40, 40),
      );
      await checkWhilePagesChange();
      expect(find.byTooltip('More for this book'), findsOne);
      await tester.pageBack();
      await checkWhilePagesChange();

      // The cover still moves to the player.
      await tester.tap(find.byTooltip('A Book'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final moving = tester.getSize(find.byType(Cover).last);
      expect(moving.width, greaterThan(76));
      await tester.pumpAndSettle();
    });

    /// The icon of the topmost one, which can be on its way to another page.
    Finder drawnCover() => find.byIcon(Icons.menu_book_rounded).last;

    for (final reducesMotion in [false, true]) {
      testWidgets('has a whole bar on a page that was covered when it started, '
          '${reducesMotion ? 'without' : 'with'} animations', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reducesMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        showBooks([book(const Downloaded())]);
        await pumpApp(tester);
        Rect button() => tester.getRect(find.byTooltip('Resume').last);

        /// The cover is in the bar, not left behind.
        void checkCover() => expect(
          button().center.dy - tester.getCenter(drawnCover()).dy,
          closeTo(0, 1),
        );

        for (final swipes in [false, true]) {
          await openPage(tester);
          player.tell(playback(isPlaying: false));
          await tester.pumpAndSettle();
          final before = button();
          if (swipes) {
            await swipeBack(tester, 'startBackGesture', 0);
            await tester.pump();
            await swipeBack(tester, 'updateBackGestureProgress', 0.4);
            await tester.pump();
            await tester.pump();
            if (!reducesMotion) expect(button(), before);
            checkCover();
            await swipeBack(tester, 'commitBackGesture');
          } else {
            await tester.pageBack();
          }
          for (var i = 0; i < 20; i++) {
            await tester.pump(const Duration(milliseconds: 20));
            if (!reducesMotion) expect(button(), before);
            checkCover();
          }
          await tester.pumpAndSettle();
          expect(find.byTooltip('More for this book'), findsNothing);
          expect(button(), before);
          player.tell(null);
          await tester.pumpAndSettle();
        }
      });
    }

    testWidgets('moves its cover back while the listener swipes', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      double place() => tester.getCenter(drawnCover()).dy;
      final before = place();

      await swipeBack(tester, 'startBackGesture', 0);
      await tester.pump();
      await swipeBack(tester, 'updateBackGestureProgress', 0.4);
      await tester.pump();
      await tester.pump();
      expect(place(), greaterThan(before + 20));
      await swipeBack(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(place(), before);
    });

    /// Where the player starts, which is the top of the bar while it is that small.
    double top(WidgetTester tester) =>
        tester.getTopLeft(find.byType(PlayerPage)).dy;

    for (final size in const [Size(412, 915), Size(915, 412)]) {
      testWidgets('grows out of its bar, and shrinks back into it, on $size', (
        tester,
      ) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size
          ..padding = const FakeViewPadding(left: 40, bottom: 24);
        addTearDown(tester.view.reset);
        showBooks([book(const Downloaded())]);
        await pumpApp(tester);
        player.tell(playback(isPlaying: false));
        await tester.pumpAndSettle();
        final bar = tester.getRect(find.byType(PlayerBarControls));
        final library = tester.getRect(tile('A Book'));

        await tester.tap(find.byTooltip('A Book'));
        await tester.pump();
        await tester.pump();
        var last = top(tester);
        expect(last, bar.top);
        expect(tester.getCenter(find.byType(PlayerPage)).dx, bar.center.dx);
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          expect(top(tester), lessThan(last));
          expect(tester.getRect(tile('A Book')), library);
          last = top(tester);
        }
        await tester.pumpAndSettle();
        expect(top(tester), 0);
        // Only the player has buttons now.
        expect(find.byType(PlayerBarControls), findsNothing);

        await tester.pageBack();
        await tester.pump();
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 20));
          expect(top(tester), greaterThan(last));
          expect(tester.getRect(tile('A Book')), library);
          last = top(tester);
        }
        expect(last, closeTo(bar.top, 3));
        await tester.pumpAndSettle();
        expect(find.byType(PlayerPage), findsNothing);
        expect(tester.getRect(find.byType(PlayerBarControls)), bar);
      });
    }

    testWidgets('goes on from where the listener stops swiping back', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      final cover = tester.getCenter(drawnCover()).dy;

      Future<void> swipe() async {
        await swipeBack(tester, 'startBackGesture', 0);
        await tester.pump();
        await swipeBack(tester, 'updateBackGestureProgress', 0.5);
        await tester.pump();
        await tester.pump();
      }

      await swipe();
      final held = (top(tester), tester.getCenter(drawnCover()).dy);
      expect(held.$1, greaterThan(100));
      expect(held.$2, greaterThan(cover));
      final Size(:width, :height) = tester.getSize(
        find.ancestor(of: drawnCover(), matching: find.byType(ClipRRect)).first,
      );
      expect(width, closeTo(height, 0.1));
      await swipeBack(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect((top(tester), tester.getCenter(drawnCover()).dy), (0, cover));
      // The player still works.
      await tester.tap(find.byTooltip('Resume'));
      expect(player.calls, isNotEmpty);

      await swipe();
      await swipeBack(tester, 'commitBackGesture');
      await tester.pump();
      var last = held;
      for (var i = 0; i < 14; i++) {
        final now = (top(tester), tester.getCenter(drawnCover()).dy);
        expect(now.$1, greaterThanOrEqualTo(last.$1));
        expect(now.$2, greaterThanOrEqualTo(last.$2));
        last = now;
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);

      // Swiping is over, so it can be opened again.
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      expect(top(tester), 0);
    });

    testWidgets('closes when there is no bar anymore', (tester) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      player.tell(null);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(PlayerBarControls), findsNothing);
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(tile('A Book'), findsOne);
    });

    testWidgets('has only one bar while a page closes', (tester) async {
      showBooks([book(const Downloaded())]);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 915);
      addTearDown(tester.view.reset);
      const all = ValueKey('all');
      await tester.pumpWidget(RepaintBoundary(key: all, child: RoamApp(store)));
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byTooltip('Resume'));
      await openPage(tester);

      /// Next to the bar, where one that moves away with its page would be.
      Future<int> brightness() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(all),
        );
        return (await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData())!;
          final at = (bar.center.dy.round() * image.width + 406) * 4;
          image.dispose();
          return bytes.getUint8(at) + bytes.getUint8(at + 1);
        }))!;
      }

      final before = await brightness();
      await tester.pageBack();
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        expect(await brightness(), closeTo(before, 3), reason: 'frame $i');
      }
      await tester.pumpAndSettle();
    });

    testWidgets('covers no book at the end of a page', (tester) async {
      showBooks([
        for (var i = 1; i <= 40; i++)
          BookView(isbn: '$i', title: 'Book $i', authors: 'An Author'),
      ]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -9999));
      await tester.pumpAndSettle();
      final last = tester.getBottomLeft(tile('Book 40')).dy;
      final controls = tester.getTopLeft(find.byTooltip('Resume'));
      expect(last, lessThan(controls.dy));
    });

    testWidgets('has the speed of the book', (tester) async {
      showBooks([book(const Downloaded())]);
      store.handle(PlaybackReady(item()));
      await pumpApp(tester);
      player.tell(playback(isPlaying: false, position: Duration.zero));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      // Another speed for all books is for this one too.
      player.calls.clear();
      store.handle(const SettingsChanged(Settings(speed: 125)));
      expect(player.calls, ['skips 15 30', 'speed 125']);

      await tester.tap(find.text('1×'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '1.5×'));
      await tester.tap(find.byTooltip('Faster'));
      expect(player.calls.skip(2), ['speed 150', 'speed 155']);
      expect((sent.last as SetSpeed).speed, 155);
      player.tell(
        playback(isPlaying: false, position: Duration.zero, speed: 160),
      );
      await tester.pump();
      // Of the time, not of the audio: the chapter has 5 minutes.
      expect(find.text('-3:07'), findsOne);

      // From now on, it has its own.
      player.calls.clear();
      store.handle(const SettingsChanged(Settings(speed: 200)));
      expect(player.calls, ['skips 15 30']);
    });

    testWidgets('has a sleep timer', (tester) async {
      showBooks([book(const Downloaded())]);
      store.handle(PlaybackReady(item()));
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      Future<void> choose(String label) async {
        await tester.tap(find.byTooltip('Sleep timer'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await choose('30 min');
      await choose('End of chapter');
      await choose('Other');
      await tester.enterText(find.byType(TextField), '42');
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(player.calls.skip(1), ['timer 30', 'timer null', 'timer 42']);
      expect(find.text('Sleep timer'), findsNothing);

      player.tell(
        playback(
          isPlaying: false,
          timer: const SleepTimer(Duration(minutes: 12, seconds: 5)),
        ),
      );
      await tester.pump();
      expect(find.text('12:05'), findsOne);
      await choose('Add 5 minutes');
      expect(player.calls.last, 'timer 17');
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      expect(player.calls.last, 'no timer');

      player.tell(playback(isPlaying: false, timer: const SleepTimer(null)));
      await tester.pump();
      expect(find.text('Chapter'), findsOne);

      player.onSlept('1', const Duration(minutes: 3));
      expect((sent.last as SaveSleepStop).position, const Duration(minutes: 3));
    });

    testWidgets('has no timer for the end of a chapter without chapters', (
      tester,
    ) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Sleep timer'));
      await tester.pumpAndSettle();
      expect(find.text('5 min'), findsOne);
      expect(find.text('End of chapter'), findsNothing);
    });

    testWidgets('skips as far as the settings say', (tester) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip back'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('45 seconds'));
      await tester.pumpAndSettle();
      final settings = (sent.last as ChangeSettings).settings;
      expect(settings, const Settings(skipBack: Duration(seconds: 45)));
      store.handle(SettingsChanged(settings));
      expect(player.calls, ['skips 45 30']);
      await tester.pump();
      expect(find.text('45 seconds'), findsOne);
      await tester.pageBack();
      await tester.pumpAndSettle();

      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back 45 seconds'));
      expect(player.calls.last, 'seek 0:00:15.000000');
    });

    testWidgets('saves a bookmark, and then its note', (tester) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(playback(isPlaying: false));
      await tester.pump();
      await tester.tap(find.byTooltip('A Book'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add bookmark'));
      await tester.pump();
      final command = sent.last as AddBookmark;
      expect(command.position, const Duration(minutes: 1));
      // Only once it is.
      expect(find.text('Bookmark saved'), findsNothing);
      store.handle(
        BookmarksLoaded('1', [
          BookmarkView(
            id: command.id,
            chapter: 'Prologue',
            offset: const Duration(minutes: 1),
            time: const Duration(minutes: 1),
            createdAt: clock.now(),
          ),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('Bookmark saved'), findsOne);
      await tester.tap(find.text('Add note'));
      await tester.pumpAndSettle();
      expect(find.text('Prologue, 1:00'), findsOne);
      await tester.enterText(find.byType(TextField), ' Good ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final edit = sent.last as EditBookmark;
      expect((edit.id, edit.note), (command.id, 'Good'));

      for (final failure in [
        (String id) => BookmarkNotSaved(id),
        (String _) => const EngineFailed('Stopped'),
      ]) {
        await tester.tap(find.byTooltip('Add bookmark'));
        store.handle(failure((sent.last as AddBookmark).id));
        await tester.pumpAndSettle();
        expect(find.textContaining("couldn't be saved"), findsOne);
        await tester.pumpAndSettle(const Duration(seconds: 5));
      }
    });

    test('knows where it is between updates', () {
      final state = playback();
      Duration after(Duration time) => state.positionAt(state.time.add(time));
      expect(
        after(const Duration(seconds: 3)),
        const Duration(minutes: 1, seconds: 3),
      );
      expect(after(const Duration(days: 1)), const Duration(hours: 2));
      final fast = playback(
        speed: 150,
        timer: const SleepTimer(Duration(minutes: 1)),
      );
      final later = fast.time.add(const Duration(seconds: 20));
      expect(fast.positionAt(later), const Duration(minutes: 1, seconds: 30));
      // A timer is about time, not about audio.
      expect(fast.timerAt(later), const Duration(seconds: 40));
      expect(after(const Duration(days: -1)), const Duration(minutes: 1));
    });
  });

  test('writes speeds without zeros', () {
    expect([50, 100, 105, 125, 150, 300].map(formatSpeed), [
      '0.5×',
      '1×',
      '1.05×',
      '1.25×',
      '1.5×',
      '3×',
    ]);
  });

  test('says times to screen readers', () {
    expect(
      describeTime(const Duration(hours: 1, minutes: 2, seconds: 3)),
      '1 hour 2 minutes',
    );
    expect(describeTime(const Duration(seconds: 61)), '1 minute 1 second');
  });

  test('says how long ago something was', () {
    expect(formatAgo(const Duration(seconds: 59)), 'just now');
    expect(formatAgo(const Duration(minutes: 1)), '1 minute ago');
    expect(formatAgo(const Duration(hours: 25)), '1 day ago');
    // The clock was changed.
    expect(formatAgo(const Duration(hours: -5)), 'just now');
  });

  testWidgets('settings can be opened with a keyboard, and closed', (
    tester,
  ) async {
    showBooks([]);
    await pumpApp(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('affiliated'), findsOne);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('No books yet'), findsOne);
  });

  /// The listener would like to have both of these.
  const wishedSeries = GroupView([
    GroupSection([
      GroupEntry('1', number: 'Book 1'),
      MissingBook(
        id: 2,
        title: 'The Second',
        authors: 'An Author',
        number: 'Book 2',
        wishPage: 'https://libro.test/wish',
        page: 'https://hardcover.test/2',
        storeSearch: 'https://libro.test/search?q=2',
      ),
      MissingBook(
        id: 3,
        title: 'The Third',
        status: MissingStatus.upcoming,
        release: 'Mar 2, 2031',
        wishPage: 'https://libro.test/wish3',
        page: 'https://hardcover.test/3',
        storeSearch: 'https://libro.test/search?q=3',
      ),
    ], part: SeriesPart.main),
  ], whole: Success((name: 'The Tales', page: 'https://hardcover.test/s')));

  /// A series with a book of each kind. The listener has the first one.
  const wholeSeries = GroupView([
    GroupSection([
      GroupEntry('1', number: 'Book 1'),
      MissingBook(
        id: 2,
        title: 'The Second',
        authors: 'An Author',
        number: 'Book 2',
        coverUrl: 'https://a.test/2.jpg',
        page: 'https://hardcover.test/2',
        storeSearch: 'https://libro.test/search?q=2',
      ),
      MissingBook(
        id: 3,
        title: 'The Third',
        number: 'Book 3',
        status: MissingStatus.inCollection,
        page: 'https://hardcover.test/3',
        storeSearch: 'https://libro.test/search?q=3',
      ),
    ], part: SeriesPart.main),
    GroupSection([
      GroupEntry('4', number: 'Book 1.5'),
      MissingBook(
        id: 5,
        title: 'A Story',
        page: 'https://hardcover.test/5',
        storeSearch: 'https://libro.test/search?q=5',
      ),
    ], part: SeriesPart.others),
    GroupSection([
      MissingBook(
        id: 6,
        title: 'The Fourth',
        number: 'Book 4',
        status: MissingStatus.upcoming,
        release: 'Mar 2, 2031',
        page: 'https://hardcover.test/6',
        storeSearch: 'https://libro.test/search?q=6',
      ),
      MissingBook(
        id: 7,
        title: 'The Fifth',
        number: 'Book 5',
        status: MissingStatus.upcoming,
        page: 'https://hardcover.test/7',
        storeSearch: 'https://libro.test/search?q=7',
      ),
    ], part: SeriesPart.upcoming),
  ], whole: Success((name: 'The Tales', page: 'https://hardcover.test/s')));
  const tales = GroupId.series('Tales');

  Future<void> openTales(WidgetTester tester, GroupView view) async {
    showBooks([
      book(const NotDownloaded(), progress: started),
      const BookView(
        isbn: '4',
        title: 'A Novella',
        authors: 'An Author',
        searchText: 'a novella',
      ),
    ]);
    await tester.pump();
    openGroup(tester.element(find.byType(LibraryPage)), store, tales);
    await tester.pump();
    store.handle(GroupOpened(tales, view));
    await tester.pumpAndSettle();
  }

  group('a series', () {
    const own = [
      GroupSection([GroupEntry('1', number: 'Book 1')]),
    ];

    testWidgets('has all books, and says which ones the listener has', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester);
      await openTales(tester, wholeSeries);
      // The collection counts, but not what isn't out.
      expect(
        find.text(
          'You have 2 of 3 main books, and 1 other, in this series: '
          '1 in progress, 1 not started',
        ),
        findsOne,
      );
      expect(find.text('Book 2, not owned'), findsOne);
      expect(find.text('Book 3, in a collection'), findsOne);
      expect(find.text('Not owned'), findsOne);
      expect(
        find.bySemanticsLabel('The Second, Book 2, An Author, Not owned'),
        findsOne,
      );
      await scrollTo(tester, find.text('Book 5, no date yet'));
      expect(find.text('Not out yet'), findsOne);
      expect(find.text('Book 4, Mar 2, 2031'), findsOne);

      await tester.tap(find.text('The Fourth'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Expected: Mar 2, 2031.'), findsOne);
      await tester.tap(find.text('See it on Hardcover'));
      expect(browser.opened, ['https://hardcover.test/6']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await scrollTo(tester, find.text('The Tales'));
      browser.canOpen = false;
      await tester.tap(find.text('From Hardcover'));
      await tester.pumpAndSettle();
      expect(browser.opened.last, 'https://hardcover.test/s');
      expect(find.text('This needs a browser.'), findsOne);
      semantics.dispose();
    });

    testWidgets('downloads all of its books that are not there yet', (
      tester,
    ) async {
      BookView one(
        String isbn,
        DownloadState download, {
        bool isArchived = false,
      }) => BookView(
        isbn: isbn,
        title: 'Title $isbn',
        authors: 'An Author',
        download: download,
        isArchived: isArchived,
      );
      final books = [
        one('1', const NotDownloaded()),
        one('2', const Downloaded()),
        one('3', const DownloadFailed(DownloadProblem.failed)),
        one('4', const DownloadFailed(DownloadProblem.noM4b)),
        one('5', const NotDownloaded(), isArchived: true),
        one('6', const Downloading(42)),
      ];
      showBooks(books);
      await pumpApp(tester);
      Future<void> open(GroupId group) async {
        openGroup(tester.element(find.byType(LibraryPage)), store, group);
        await tester.pump();
        store.handle(
          GroupOpened(
            group,
            GroupView([
              GroupSection([
                for (final book in books.reversed) GroupEntry(book.isbn),
              ]),
            ]),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(const GroupId.author('An Author'));
      expect(find.text('Download all'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      await open(tales);
      store.handle(signedOut);
      await tester.pump();
      await tester.tap(find.text('Download all'));
      await tester.pumpAndSettle();
      expect(sent.whereType<DownloadBook>(), isEmpty);
      expect(find.text('Sign in to Libro.fm to download books.'), findsOne);

      store.handle(signedIn);
      await tester.tap(find.text('Download all'));
      expect(
        [for (final command in sent.whereType<DownloadBook>()) command.isbn],
        ['3', '1'],
      );
      for (final isbn in ['1', '3']) {
        store.handle(BookChanged(one(isbn, const DownloadWaiting())));
      }
      await tester.pumpAndSettle();
      expect(find.text('Download all'), findsNothing);
    });

    testWidgets('only has the books of the listener with a filter', (
      tester,
    ) async {
      await pumpApp(tester);
      await openTales(tester, wholeSeries);
      await tester.tap(find.widgetWithText(FilterChip, 'In progress'));
      await tester.pumpAndSettle();
      expect(find.text('Book 1, An Author'), findsOne);
      expect(find.text('Book 2, not owned'), findsNothing);
      expect(find.text('Not out yet'), findsNothing);
      expect(find.text('1 book'), findsOne);
    });

    testWidgets('has the books of the listener while the others are looked up, '
        'and if that fails', (tester) async {
      await pumpApp(tester);
      await openTales(tester, const GroupView(own, whole: Pending()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Looking up the other books…'), findsOne);
      expect(find.text('Book 1, An Author'), findsOne);

      store.handle(
        const GroupOpened(
          tales,
          GroupView(own, whole: Failure(LoadProblem.unreachable)),
        ),
      );
      await tester.pump();
      expect(find.text('Book 1, An Author'), findsOne);
      expect(find.textContaining("Hardcover can't be reached"), findsOne);
      await tester.tap(find.text('Try again'));
      expect((sent.last as OpenGroup).group, tales);

      // The books that were looked up can say more about it.
      final before = sent.length;
      store.handle(const CatalogCounted(found: 1, total: 1, isRunning: false));
      expect((sent.skip(before).single as OpenGroup).group, tales);
    });
  });

  const matchChoices = MatchChoices(
    [
      CatalogBook(
        id: 7,
        title: 'The Right One',
        authors: 'An Author',
        about: '2006, Tales, book 1, 9120 readers',
        page: 'https://hardcover.test/7',
      ),
      CatalogBook(
        id: 8,
        title: 'A Study Guide',
        about: '1 reader',
        page: 'https://hardcover.test/8',
      ),
    ],
    current: 8,
    isChosen: true,
  );

  /// Not until everything stops, since it searches.
  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> chooseMatch(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More for this book'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Book on Hardcover'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book on Hardcover'));
    await pumpPage(tester);
  }

  /// The page to correct a book, from its menu.
  Future<void> openMatchPage(WidgetTester tester) async {
    showBooks();
    store.handle(const CatalogChanged(CatalogState.connected));
    await tester.pump();
    await openPage(tester);
    await chooseMatch(tester);
  }

  void answerSearch(MatchSearch result) {
    final SearchCatalog(:isbn, :text) = sent.last as SearchCatalog;
    store.handle(CatalogSearched(isbn, text, result));
  }

  const author = GroupId.author('An Author');
  const wholeAuthor = GroupView([
    GroupSection([
      GroupEntry('1', number: 'Book 1'),
      MissingBook(
        id: 2,
        title: 'The Second',
        number: 'Book 2',
        page: 'https://hardcover.test/2',
        storeSearch: 'https://libro.test/search?q=2',
      ),
    ], series: 'Tales'),
    GroupSection([
      MissingBook(
        id: 3,
        title: 'A Song',
        number: 'Book 1',
        page: 'https://hardcover.test/3',
        storeSearch: 'https://libro.test/search?q=3',
      ),
    ], series: 'Songs'),
    GroupSection([
      GroupEntry('4'),
      MissingBook(
        id: 5,
        title: 'Alone',
        page: 'https://hardcover.test/5',
        storeSearch: 'https://libro.test/search?q=5',
      ),
    ]),
    GroupSection([
      MissingBook(
        id: 6,
        title: 'The Next',
        status: MissingStatus.upcoming,
        release: '2031',
        page: 'https://hardcover.test/6',
        storeSearch: 'https://libro.test/search?q=6',
      ),
    ], part: SeriesPart.upcoming),
  ], whole: Success((name: 'Ann Author', page: 'https://hardcover.test/a')));

  Future<void> openAuthor(WidgetTester tester) async {
    showBooks([
      book(const NotDownloaded(), progress: started),
      const BookView(isbn: '4', title: 'A Novella', authors: 'An Author'),
    ]);
    await tester.pump();
    openGroup(tester.element(find.byType(LibraryPage)), store, author);
    await tester.pump();
    store.handle(const GroupOpened(author, wholeAuthor));
    await tester.pumpAndSettle();
  }

  group('an author', () {
    testWidgets('has all books by series, and leads to those', (tester) async {
      await pumpApp(tester);
      await openAuthor(tester);
      // Not of how many, since only some of the others are here.
      expect(
        find.text(
          'You have 2 books by this author: 1 in progress, 1 not started',
        ),
        findsOne,
      );
      expect(find.text('Book 2, not owned'), findsOne);
      expect(find.byTooltip('Sort books'), findsNothing);
      await scrollTo(tester, find.text('Ann Author'));
      expect(find.text('Other books'), findsOne);
      expect(find.text('Not out yet'), findsOne);
      expect(find.text('2031'), findsOne);

      // The listener has none of these.
      await tester.scrollUntilVisible(
        find.text('Songs'),
        -100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Songs'));
      await tester.pump();
      const songs = GroupId.series('Songs');
      expect((sent.last as OpenGroup).group, songs);
      store.handle(
        const GroupOpened(
          songs,
          GroupView([
            GroupSection([
              MissingBook(
                id: 3,
                title: 'A Song',
                number: 'Book 1',
                page: 'https://hardcover.test/3',
                storeSearch: 'https://libro.test/search?q=3',
              ),
            ], part: SeriesPart.main),
          ], whole: Success((name: 'Songs', page: 'https://hardcover.test/s'))),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('You have 0 of 1 books in this series.'), findsOne);
      // There is nothing to filter.
      expect(find.byType(FilterChip), findsNothing);
    });

    testWidgets('only has the books of the listener with a filter', (
      tester,
    ) async {
      await pumpApp(tester);
      await openAuthor(tester);
      await tester.tap(find.widgetWithText(FilterChip, 'In progress'));
      await tester.pumpAndSettle();
      expect(find.text('Book 1, An Author'), findsOne);
      expect(find.text('Alone'), findsNothing);
      expect(find.text('Songs'), findsNothing);
      expect(find.text('Not out yet'), findsNothing);
    });
  });

  group('getting a book that is missing', () {
    Future<void> open(WidgetTester tester, String title) async {
      await pumpApp(tester);
      await openTales(tester, wholeSeries);
      await scrollTo(tester, find.text(title));
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    testWidgets('says that it is on the wishlist, and leads to that one', (
      tester,
    ) async {
      await pumpApp(tester);
      await openTales(tester, wishedSeries);
      expect(find.text('Book 2, on wishlist'), findsOne);
      expect(find.text('On wishlist, Mar 2, 2031'), findsOne);
      await tester.tap(find.text('The Second'));
      await tester.pumpAndSettle();
      expect(find.textContaining('It is on your wishlist.'), findsOne);
      // Another edition.
      store.handle(
        const StoreSearched(
          2,
          StoreLink('https://libro.test/2', otherTitle: 'La segunda'),
        ),
      );
      await tester.pump();
      expect(find.textContaining('“La segunda”'), findsNothing);
      await tester.tap(find.text('Get it on Libro.fm'));
      expect(browser.opened, ['https://libro.test/wish']);
    });

    testWidgets('leads to its page, or else to a search', (tester) async {
      await open(tester, 'The Second');
      expect((sent.last as FindInStore).bookId, 2);
      // Nobody has to wait for the answer.
      await tester.tap(find.text('Search Libro.fm'));
      expect(browser.opened, ['https://libro.test/search?q=2']);

      store.handle(const StoreSearched(2, null));
      await tester.pump();
      expect(find.text('Search Libro.fm'), findsOne);

      store.handle(
        const StoreSearched(
          2,
          StoreLink('https://libro.test/2', otherTitle: 'La segunda'),
        ),
      );
      await tester.pump();
      expect(find.textContaining('“La segunda”'), findsOne);
      await tester.tap(find.text('Get it on Libro.fm'));
      expect(browser.opened.last, 'https://libro.test/2');

      // It can be in the library now.
      store.resume();
      bool onlyIfStale() => sent.whereType<RefreshLibrary>().last.onlyIfStale;
      expect(onlyIfStale(), isFalse);
      store.resume();
      expect(onlyIfStale(), isTrue);
    });

    testWidgets('can be done before it is out', (tester) async {
      await open(tester, 'The Fourth');
      store.handle(
        const StoreSearched(
          6,
          StoreLink('https://libro.test/6', isPreorder: true),
        ),
      );
      await tester.pump();
      expect(find.text('Preorder on Libro.fm'), findsOne);
    });

    testWidgets('works without an answer', (tester) async {
      await open(tester, 'The Second');
      store.handle(const CommandFailed(FindInStore(2), 'Offline'));
      await tester.pumpAndSettle();
      expect(find.text('Search Libro.fm'), findsOne);
      // It isn't something that has to be saved.
      expect(find.text('Retry'), findsNothing);
    });
  });

  group('correcting a book of Hardcover', () {
    testWidgets('is only offered with an account there', (tester) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      await tester.tap(find.byTooltip('More for this book'));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsOne);
      expect(find.text('Book on Hardcover'), findsNothing);
    });

    testWidgets('finds others, and takes the one that is chosen', (
      tester,
    ) async {
      await pumpApp(tester);
      await openMatchPage(tester);
      expect((sent.last as SearchCatalog).text, 'A Book An Author');
      expect(find.bySemanticsLabel('Searching Hardcover'), findsOne);
      answerSearch(const Failure(LoadProblem.unreachable));
      await tester.pump();
      expect(find.text("Hardcover can't be reached"), findsOne);
      await tester.tap(find.text('Try again'));

      // Another search since then. The answer to the first one is late.
      final first = sent.last as SearchCatalog;
      await tester.enterText(find.byType(TextField), 'right');
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      expect((sent.last as SearchCatalog).text, 'right');
      store.handle(
        CatalogSearched(first.isbn, first.text, const Success(matchChoices)),
      );
      await tester.pump();
      expect(find.text('The Right One'), findsNothing);
      answerSearch(const Success(matchChoices));
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp(r'^A Study Guide\n1 reader\nChosen now$')),
        findsOne,
      );
      await tester.tap(find.byTooltip('See The Right One on Hardcover'));
      expect(browser.opened, ['https://hardcover.test/7']);
      // To compare them with the one that the listener has.
      await tester.tap(find.byTooltip('Book on Libro.fm'));
      expect(browser.opened.last, 'https://libro.fm/audiobooks/1');

      await tester.tap(find.text('The Right One'));
      await tester.pumpAndSettle();
      final ChooseMatch(:isbn, :bookId) = sent.whereType<ChooseMatch>().last;
      expect((isbn, bookId), ('1', 7));
      // Back on the page of the book.
      expect(find.byTooltip('More for this book'), findsOne);
      expect(find.text('Saved'), findsOne);

      store.handle(const CommandFailed(ChooseMatch('1', 7), 'Full'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      expect(sent.last, isA<ChooseMatch>());
    });

    testWidgets('can say that it is none, and let Roam find it', (
      tester,
    ) async {
      await pumpApp(tester);
      await openMatchPage(tester);
      answerSearch(const Success(matchChoices));
      await tester.pumpAndSettle();
      await tester.tap(find.text('None of these'));
      await tester.pumpAndSettle();
      expect(sent.whereType<ChooseMatch>().single.bookId, isNull);

      await chooseMatch(tester);
      // Nothing was chosen yet.
      answerSearch(const Success(MatchChoices([])));
      await tester.pumpAndSettle();
      expect(find.text('No books found'), findsOne);
      expect(find.text('Let Roam find it'), findsNothing);
      answerSearch(const Success(matchChoices));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Let Roam find it'));
      await tester.pumpAndSettle();
      expect(sent.whereType<ForgetMatch>().single.isbn, '1');
    });

    testWidgets('starts from a book that seems to be missing', (tester) async {
      await pumpApp(tester);
      await openTales(tester, wholeSeries);
      await tester.tap(find.text('The Second'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I have this book'));
      await tester.pumpAndSettle();
      expect(find.textContaining('“The Second”'), findsOne);
      expect(find.text('A Book'), findsOne);
      await tester.enterText(find.byType(TextField), 'novella');
      await tester.pump();
      expect(find.text('A Book'), findsNothing);
      await tester.tap(find.text('A Novella'));
      await tester.pumpAndSettle();
      final ChooseMatch(:isbn, :bookId) = sent.whereType<ChooseMatch>().single;
      expect((isbn, bookId), ('4', 2));
      // Back on the page of the series.
      expect(find.text('Book 2, not owned'), findsOne);
      expect(find.textContaining('Saved.'), findsOne);
    });

    testWidgets('has the books that were not found', (tester) async {
      await pumpApp(tester);
      showBooks();
      store
        ..handle(const CatalogChanged(CatalogState.connected))
        ..handle(
          const CatalogCounted(
            found: 4,
            total: 5,
            missing: ['1'],
            isRunning: false,
          ),
        );
      await tester.pump();
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      await scrollTo(tester, find.textContaining('It knows 4 of 5 books'));
      await tester.tap(find.textContaining('It knows 4 of 5 books'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A Book'));
      await pumpPage(tester);
      expect((sent.last as SearchCatalog).isbn, '1');
      await tester.pageBack();
      await tester.pumpAndSettle();
      store.handle(const CatalogCounted(found: 5, total: 5, isRunning: false));
      await tester.pumpAndSettle();
      expect(find.text('No books left'), findsOne);
    });
  });

  group('is accessible:', () {
    final pages = <String, Future<void> Function(WidgetTester)>{
      'signing in': (tester) async => store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(LibraryLoaded(viewId(), const []))
        ..account.signIn('a@b.test', 'secret')
        ..handle(const SignInFailed(SignInProblem.otherAccount)),
      'books and player': (tester) async {
        showBooks([
          for (final (index, download) in const [
            NotDownloaded(),
            DownloadWaiting(),
            Downloading(42),
            Downloaded(),
            DownloadFailed(DownloadProblem.noM4b),
          ].indexed)
            BookView(
              isbn: '$index',
              title: 'Book $index',
              authors: 'An Author',
              download: download,
              progress: started,
            ),
        ]);
        store.handle(signedOut);
        player.tell(playback(isPlaying: false));
      },
      'books in progress and their order': (tester) async {
        store
          ..handle(signedIn)
          ..handle(
            LibraryLoaded(
              viewId(),
              [
                for (final isbn in ['1', '2', '3'])
                  BookView(
                    isbn: isbn,
                    title: 'A Book with a Long Title $isbn',
                    authors: 'An Author',
                    download: const Downloaded(),
                    progress: started,
                    color: 0xFF4D4D1A,
                  ),
              ],
              lastPlayed: '1',
              inProgress: const ['1', '2', '3'],
            ),
          )
          ..handle(const RefreshEnded(null));
        await tester.pump();
        await scrollTo(tester, find.byTooltip('Sort books'));
        await tester.tap(find.byTooltip('Sort books'));
      },
      'what can be done with a book': (tester) async {
        showBooks([book(const Downloaded(), progress: started)]);
        await tester.pump();
        await tester.longPress(
          find.byWidgetPredicate((w) => w is BookTile || w is BookRow),
        );
      },
      'downloads of archived books': (tester) async => showBooks([
        const BookView(
          isbn: '1',
          title: 'A Book',
          authors: 'An Author',
          download: Downloaded(),
          isArchived: true,
        ),
      ]),
      'a book to continue': (tester) async =>
          showBooks([book(const Downloaded(), progress: started)], '1'),
      'the page of a book': (tester) async {
        showBooks([
          BookView(
            isbn: '1',
            title: 'A Book',
            authors: 'An Author, B. Author',
            authorNames: const ['An Author', 'B. Author'],
            download: const Downloaded(),
            progress: started,
            ownSpeed: 125,
            // As light as these get.
            color: 0xFF4D4D1A,
          ),
        ]);
        await tester.pump();
        await openPage(tester);
        store.handle(
          BookOpened(
            BookDetails(
              isbn: '1',
              subtitle: 'A Subtitle',
              narrators: const ['A Narrator', 'Another One with a Long Name'],
              genres: const ['Fiction', 'Mystery & Thriller'],
              publisher: 'A Publisher',
              length: const Duration(hours: 10, minutes: 31),
              year: 2015,
              series: 'A Series, book 1',
              seriesName: 'A Series',
              description: 'Good.\n\nVery. ${'It goes on. ' * 40}',
              chapters: chapters,
            ),
          ),
        );
      },
      'the player': (tester) async {
        showBooks([book(const Downloaded())]);
        player.tell(playback(isPlaying: false));
        await tester.pump();
        await tester.tap(find.byTooltip('A Book'));
      },
      'a place that cannot be saved': (tester) async {
        showBooks([book(const Downloaded())]);
        store.handle(const ProgressSaveChanged(isWorking: false));
        player.tell(playback(isPlaying: false));
      },
      'the player when the place cannot be saved': (tester) async {
        showBooks([book(const Downloaded())]);
        store.handle(const ProgressSaveChanged(isWorking: false));
        player.tell(playback(isPlaying: false));
        await tester.pump();
        await tester.tap(find.byTooltip('A Book'));
      },
      'the player with chapters': (tester) async {
        showBooks([book(const Downloaded())]);
        store.handle(PlaybackReady(item()));
        player.tell(playback(isPlaying: false));
        await tester.pump();
        await tester.tap(find.byTooltip('A Book'));
      },
      'the chapters': (tester) async {
        showBooks([book(const Downloaded())]);
        store.handle(PlaybackReady(item()));
        player.tell(playback(isPlaying: false));
        await tester.pump();
        await tester.tap(find.byTooltip('A Book'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Prologue'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Prologue'));
      },
      for (final (name, tooltip) in [
        ('the speed', 'Speed'),
        ('the sleep timer', 'Sleep timer'),
      ])
        name: (tester) async {
          showBooks([book(const Downloaded())]);
          store.handle(PlaybackReady(item()));
          player.tell(
            playback(
              isPlaying: false,
              timer: const SleepTimer(Duration(minutes: 12)),
            ),
          );
          await tester.pump();
          await tester.tap(find.byTooltip('A Book'));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.byTooltip(tooltip));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip(tooltip));
        },
      'the bookmarks': (tester) async {
        showBooks([book(const Downloaded())]);
        await tester.pump();
        await openPage(tester);
        store.handle(
          BookmarksLoaded('1', [
            for (final isSleepStop in [true, false])
              BookmarkView(
                id: '$isSleepStop',
                chapter: 'Track 3',
                offset: Duration.zero,
                time: const Duration(minutes: 10),
                createdAt: clock.now(),
                note: 'A note that is long enough for another line',
                isSleepStop: isSleepStop,
              ),
          ]),
        );
        await tester.pump();
        await tester.ensureVisible(find.text('2 bookmarks'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('2 bookmarks'));
      },
      'how far to skip': (tester) async {
        showBooks([]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Skip back'), 100);
        await tester.tap(find.text('Skip back'));
      },
      'why notifications are useful': (tester) async {
        jobs.shouldExplain = true;
        showBooks();
        store.handle(const DownloadJobNeeded(isRequested: true));
      },
      'choosing where to continue': (tester) async {
        showBooks([book(const Downloaded())]);
        store.handle(const PositionLost('1', chapters));
      },
      'the downloads': (tester) async {
        showBooks([book(const Downloaded())]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Downloads'), 100);
        await tester.tap(find.text('Downloads'));
        await tester.pump();
        store.handle(
          const DownloadsLoaded([
            DownloadView(isbn: '1', size: '336 MB'),
          ], summary: '336 MB used, 12 GB free'),
        );
      },
      'a filter': (tester) async {
        showBooks([book(const Downloaded(), progress: started)]);
        store.library.setFilter((
          isDownloaded: true,
          reading: Reading.inProgress,
          isArchived: false,
        ));
      },
      'the wishlist': (tester) async {
        showBooks([book(const NotDownloaded())]);
        store
          ..handle(const WishlistChanged(wishes))
          ..library.showWishlist();
      },
      'an empty wishlist': (tester) async {
        showBooks([book(const NotDownloaded())]);
        store.library.showWishlist();
      },
      'a series with wishes': (tester) => openTales(tester, wishedSeries),
      'the archived books': (tester) async {
        showBooks([
          const BookView(
            isbn: '1',
            title: 'A Book',
            authors: 'An Author',
            isArchived: true,
          ),
        ]);
        await tester.pump();
        await tester.tap(find.text('Show archived books'));
      },
      'a library with only archived books': (tester) async => showBooks([
        const BookView(
          isbn: '1',
          title: 'A Book',
          authors: 'An Author',
          isArchived: true,
        ),
      ]),
      'a filter without books': (tester) async {
        showBooks([book(const NotDownloaded())]);
        store.library.setFilter((
          isDownloaded: true,
          reading: null,
          isArchived: false,
        ));
      },
      'searching': (tester) async {
        showBooks([
          const BookView(
            isbn: '1',
            title: 'A Book',
            authors: 'An Author',
            searchText: 'a book',
          ),
        ]);
        await tester.pump();
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'book');
      },
      'an author': (tester) async {
        showBooks([
          BookView(
            isbn: '1',
            title: 'A Book',
            authors: 'An Author',
            authorNames: const ['An Author'],
            progress: started,
          ),
        ]);
        await tester.pump();
        await openPage(tester);
        await tester.ensureVisible(find.text('An Author'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('An Author'));
        await tester.pump();
        store.handle(
          const GroupOpened(
            GroupId.author('An Author'),
            GroupView([
              GroupSection([
                GroupEntry('1', number: 'Book 1'),
              ], series: 'A Series with a Long Name'),
            ]),
          ),
        );
      },
      'a genre with an archived book': (tester) async {
        showBooks([
          const BookView(
            isbn: '1',
            title: 'A Book',
            authors: 'An Author',
            isArchived: true,
          ),
          const BookView(isbn: '2', title: 'Another', authors: 'An Author'),
        ]);
        await tester.pump();
        const group = GroupId(GroupKind.genre, 'Mystery & Thriller');
        openGroup(tester.element(find.byType(LibraryPage)), store, group);
        await tester.pump();
        store.handle(
          const GroupOpened(
            group,
            GroupView([
              GroupSection([GroupEntry('1'), GroupEntry('2')]),
            ]),
          ),
        );
      },
      'a whole series': (tester) => openTales(tester, wholeSeries),
      'the end of a whole series': (tester) async {
        await openTales(tester, wholeSeries);
        // Without the button for that, which would be cut off by the bar here.
        for (final isbn in ['1', '4']) {
          store.handle(
            BookChanged(
              BookView(
                isbn: isbn,
                title: 'Title $isbn',
                authors: 'An Author',
                download: const DownloadWaiting(),
              ),
            ),
          );
        }
        await tester.pump();
        await scrollTo(tester, find.text('From Hardcover'));
      },
      'all books of an author': openAuthor,
      'a book that the listener does not have': (tester) async {
        await openTales(tester, wholeSeries);
        await scrollTo(tester, find.text('The Second'));
        await tester.tap(find.text('The Second'));
        store.handle(
          const StoreSearched(
            2,
            StoreLink('https://libro.test/2', otherTitle: 'La segunda'),
          ),
        );
      },
      'a book to correct': (tester) async {
        await openMatchPage(tester);
        answerSearch(const Success(matchChoices));
      },
      'a book to correct without a network': (tester) async {
        await openMatchPage(tester);
        answerSearch(const Failure(LoadProblem.unreachable));
      },
      'the book that seemed to be missing': (tester) async {
        await openTales(tester, wholeSeries);
        await scrollTo(tester, find.text('The Second'));
        await tester.tap(find.text('The Second'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('I have this book'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('I have this book'));
      },
      'a series without the other books': (tester) => openTales(
        tester,
        const GroupView([
          GroupSection([GroupEntry('1', number: 'Book 1')]),
        ], whole: Failure(LoadProblem.unreachable)),
      ),
      'a genre that cannot be loaded': (tester) async {
        showBooks();
        await tester.pump();
        const group = GroupId(GroupKind.genre, 'Essays');
        openGroup(tester.element(find.byType(LibraryPage)), store, group);
        await tester.pump();
        store.handle(const CommandFailed(OpenGroup(group), 'Full'));
      },
      'a book that cannot be loaded': (tester) async {
        showBooks([book(const Downloaded())]);
        await tester.pump();
        await openPage(tester);
        store
          ..handle(const CommandFailed(OpenBook('1'), 'Full'))
          ..handle(const CommandFailed(OpenBookmarks('1'), 'Full'));
      },
      'a change that is not saved': (tester) async {
        showBooks();
        await tester.pump();
        store.handle(const CommandFailed(DownloadBook('1'), 'Full'));
      },
      'no books': (tester) async => showBooks([]),
      'a failure': (tester) async =>
          store.handle(const EngineFailed('Stopped')),
      'settings': (tester) async {
        showBooks([]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
      },
      'connecting Hardcover': (tester) async {
        showBooks([]);
        store.handle(const CatalogChanged(CatalogState.disconnected));
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await scrollTo(tester, find.text('Connect Hardcover'));
        await tester.tap(find.text('Connect Hardcover'));
      },
      'the settings with Hardcover': (tester) async {
        showBooks([]);
        store.handle(const CatalogChanged(CatalogState.connected));
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await scrollTo(tester, find.text('Disconnect Hardcover'));
      },
      'removing the account': (tester) async {
        showBooks([]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Remove account'), 100);
        await tester.tap(find.text('Remove account'));
        store.handle(const UnsyncedCounted(1));
      },
    };

    for (final MapEntry(key: name, value: open) in pages.entries) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpApp(tester);
        await open(tester);
        await tester.pumpAndSettle();

        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        semantics.dispose();
      });

      testWidgets('$name with large text on a small screen', (tester) async {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(320, 480);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        // Overflowing would fail the test.
        await pumpApp(tester);
        await open(tester);
        await tester.pumpAndSettle();
      });
    }
  });
}

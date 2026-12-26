import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/jobs/download_jobs.dart';
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/playback/player.dart';
import 'package:libroam/ui/app.dart';
import 'package:libroam/ui/stores/app_store.dart';

final class _FakePlayer implements Player {
  final calls = <String>[];
  late void Function(PlaybackState) tell;
  var attached = 0;

  @override
  void attach(void Function(PlaybackState) onState) {
    tell = onState;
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
}

final class _FakeJobs implements DownloadJobs {
  final calls = <String>[];
  late void Function(Command) tell;

  @override
  void attach(void Function(Command) send) {
    tell = send;
    calls.add('attach');
  }

  @override
  void schedule() => calls.add('schedule');
  @override
  void showProgress(DownloadJobProgress progress) => calls.add('progress');
  @override
  void end(DownloadJobEnded event) => calls.add('end ${event.jobId}');
  @override
  void abandon() => calls.add('abandon');
}

void main() {
  /// What the UI asked of the engine.
  late List<Command> sent;
  late int restarts;
  late _FakePlayer player;
  late _FakeJobs jobs;
  late AppStore store;

  setUp(() {
    sent = [];
    restarts = 0;
    player = _FakePlayer();
    jobs = _FakeJobs();
    store = AppStore(
      sent.add,
      player: player,
      jobs: jobs,
      restartEngine: () => restarts++,
    )..start();
  });

  Future<void> pumpApp(WidgetTester tester) =>
      tester.pumpWidget(LibroamApp(store));

  const signedIn = AccountChanged(HasAccount('a@b.test', isSignedIn: true));

  int viewId() => sent.whereType<OpenLibrary>().last.viewId;

  BookView book(DownloadState download) => BookView(
    isbn: '1',
    title: 'A Book',
    authors: 'An Author',
    download: download,
  );

  void showBooks([List<BookView>? books]) => store
    ..handle(signedIn)
    ..handle(LibraryLoaded(viewId(), books ?? [book(const NotDownloaded())]))
    ..handle(const RefreshEnded(null));

  PlaybackState playback({
    bool isPlaying = true,
    bool hasFailed = false,
    Duration position = const Duration(minutes: 1),
  }) => PlaybackState(
    isbn: '1',
    title: 'A Book',
    isPlaying: isPlaying,
    position: position,
    duration: const Duration(hours: 2),
    time: DateTime.now(),
    hasFailed: hasFailed,
  );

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

    testWidgets('keeps showing its books when it cannot be updated', (
      tester,
    ) async {
      showBooks();
      store.handle(const RefreshEnded(LoadProblem.unreachable));
      await pumpApp(tester);
      expect(find.text('A Book'), findsOne);
      expect(find.text("Libro.fm can't be reached."), findsOne);
    });

    testWidgets(
      'restarts an engine that failed, and ignores its late answers',
      (tester) async {
        await pumpApp(tester);
        final before = viewId();
        store.handle(const EngineFailed('Stopped'));
        await tester.pump();
        expect(find.text('LibroAM stopped working'), findsOne);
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

  group('signing in:', () {
    Future<void> submit(WidgetTester tester) async {
      await tester.enterText(find.bySemanticsLabel('Password'), 'secret');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
    }

    testWidgets('is asked for without an account', (tester) async {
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

    testWidgets('does not close the library after going back', (tester) async {
      showBooks();
      store.handle(
        const AccountChanged(HasAccount('a@b.test', isSignedIn: false)),
      );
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

    testWidgets('again is offered when the login expired', (tester) async {
      // Such as while downloading, long after the library was updated.
      showBooks();
      store.handle(
        const AccountChanged(HasAccount('a@b.test', isSignedIn: false)),
      );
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
  });

  testWidgets('downloads a book, and then plays it', (tester) async {
    showBooks();
    await pumpApp(tester);
    await tester.tap(find.byTooltip('Download A Book'));
    expect((sent.last as DownloadBook).isbn, '1');

    store
      ..handle(const DownloadJobNeeded())
      ..handle(BookChanged(book(const DownloadWaiting())));
    await tester.pump();
    expect(jobs.calls.last, 'schedule');
    expect(find.textContaining('Waiting to download'), findsOne);

    store.handle(BookChanged(book(const Downloading(42))));
    await tester.pump();
    expect(find.textContaining('Downloading, 42%'), findsOne);

    store
      ..handle(BookChanged(book(const Downloaded())))
      ..handle(const DownloadJobEnded(3, retry: false));
    await tester.pump();
    expect(jobs.calls.last, 'end 3');
    await tester.tap(find.byTooltip('Play A Book'));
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
  });

  testWidgets('says why a download failed', (tester) async {
    showBooks([book(const DownloadFailed(DownloadProblem.noSpace))]);
    await pumpApp(tester);
    expect(find.textContaining('Not enough space'), findsOne);
    await tester.tap(find.byTooltip('Download A Book again'));
    expect(sent.last, isA<DownloadBook>());
  });

  group('player:', () {
    test('saves where the listener is, except after an error', () {
      player.tell(playback());
      final saved = sent.last as SavePosition;
      expect((saved.isbn, saved.position), ('1', const Duration(minutes: 1)));

      final before = sent.length;
      player.tell(playback(hasFailed: true, position: Duration.zero));
      expect(sent, hasLength(before));
    });

    testWidgets('has controls', (tester) async {
      showBooks([book(const Downloaded())]);
      await pumpApp(tester);
      player.tell(
        playback(isPlaying: false, position: const Duration(seconds: 10)),
      );
      await tester.pump();
      expect(find.text('0:10 / 2:00:00'), findsOne);

      await tester.tap(find.byTooltip('Resume'));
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
      await tester.pump();
    });

    test('knows where it is between updates', () {
      final state = playback();
      Duration after(Duration time) => state.positionAt(state.time.add(time));
      expect(
        after(const Duration(seconds: 3)),
        const Duration(minutes: 1, seconds: 3),
      );
      expect(after(const Duration(days: 1)), const Duration(hours: 2));
      expect(after(const Duration(days: -1)), const Duration(minutes: 1));
    });
  });

  testWidgets('settings can be opened with a keyboard, and closed', (
    tester,
  ) async {
    showBooks([]);
    await pumpApp(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('not affiliated'), findsOne);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('No books yet'), findsOne);
  });

  group('is accessible:', () {
    final pages = <String, Future<void> Function(WidgetTester)>{
      'signing in': (tester) async => store
        ..handle(const AccountChanged(NoAccount()))
        ..handle(LibraryLoaded(viewId(), const []))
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
            ),
        ]);
        store.handle(const RefreshEnded(LoadProblem.signedOut));
        player.tell(playback(isPlaying: false));
      },
      'no books': (tester) async => showBooks([]),
      'a failure': (tester) async =>
          store.handle(const EngineFailed('Stopped')),
      'settings': (tester) async {
        showBooks([]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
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

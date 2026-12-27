import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libroam/jobs/download_jobs.dart';
import 'package:libroam/jobs/refresh_jobs.dart';
import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/messages.dart';
import 'package:libroam/model/playback.dart';
import 'package:libroam/playback/player.dart';
import 'package:libroam/ui/app.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/time.dart';

final class _FakePlayer implements Player {
  final calls = <String>[];
  late void Function(PlaybackState?) tell;
  var attached = 0;

  @override
  void attach(void Function(PlaybackState?) onState) {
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
  @override
  void stop() => calls.add('stop');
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

void main() {
  /// What the UI asked of the engine.
  late List<Command> sent;
  late int restarts;
  late _FakePlayer player;
  late _FakeJobs jobs;
  late _FakeRefreshJobs refreshJobs;
  late AppStore store;

  setUp(() {
    sent = [];
    restarts = 0;
    player = _FakePlayer();
    jobs = _FakeJobs();
    refreshJobs = _FakeRefreshJobs();
    store = AppStore(
      sent.add,
      player: player,
      jobs: jobs,
      refreshJobs: refreshJobs,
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
    return tester.pumpWidget(LibroamApp(store));
  }

  const signedIn = AccountChanged(HasAccount('a@b.test', isSignedIn: true));
  const signedOut = AccountChanged(HasAccount('a@b.test', isSignedIn: false));
  const started = BookProgress(percent: 40, text: '3 h 12 min left');

  int viewId() => sent.whereType<OpenLibrary>().last.viewId;

  BookView book(DownloadState download, {BookProgress? progress}) => BookView(
    isbn: '1',
    title: 'A Book',
    authors: 'An Author',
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
  }) => PlaybackState(
    isbn: '1',
    title: 'A Book',
    isPlaying: isPlaying,
    position: position,
    duration: const Duration(hours: 2),
    time: DateTime.now(),
    hasFailed: hasFailed,
  );

  Future<void> openPage(WidgetTester tester) async {
    await tester.tap(find.text('A Book'));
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
          updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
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
      await tester.fling(find.text('A Book'), const Offset(0, 400), 1000);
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
      expect((sent.last as RefreshLibrary).onlyIfStale, isTrue);
    });

    testWidgets('offers to continue the last book until something plays', (
      tester,
    ) async {
      showBooks([book(const Downloaded(), progress: started)], '1');
      await pumpApp(tester);
      await tester.tap(find.text('Continue'));
      expect((sent.last as PlayBook).isbn, '1');

      player.tell(playback(isPlaying: false));
      await tester.pump();
      expect(find.text('Continue'), findsNothing);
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
      await tester.tap(find.byTooltip('Download A Book'));
      await tester.pumpAndSettle();
      // Only once, however often it is tried.
      await tester.tap(find.byTooltip('Download A Book'));
      await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();
      expect(find.textContaining('will be lost'), findsOne);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sent.whereType<RemoveAccount>(), isEmpty);

      await tester.tap(find.text('Remove account'));
      await tester.pumpAndSettle();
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
    expect(find.text('Waiting to download'), findsOne);

    store.handle(BookChanged(book(const Downloading(42))));
    await tester.pump();
    expect(find.text('Downloading, 42%'), findsOne);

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

    store.handle(BookChanged(book(const Downloaded(), progress: started)));
    await tester.pump();
    expect(find.text('3 h 12 min left'), findsOne);
    expect(find.byTooltip('Resume A Book'), findsOne);
  });

  testWidgets('says why a download failed', (tester) async {
    showBooks([book(const DownloadFailed(DownloadProblem.noSpace))]);
    await pumpApp(tester);
    expect(find.textContaining('Not enough space'), findsOne);
    await tester.tap(find.byTooltip('Download A Book again'));
    expect(sent.last, isA<DownloadBook>());
  });

  group('the page of a book', () {
    testWidgets('is there before its details', (tester) async {
      showBooks();
      await pumpApp(tester);
      await openPage(tester);
      expect((sent.last as OpenBook).isbn, '1');
      expect(find.text('An Author'), findsOne);

      store.handle(
        const BookOpened(
          BookDetails(isbn: '1', narrators: 'A Narrator', description: 'Good'),
        ),
      );
      await tester.pump();
      expect(find.text('Narrated by A Narrator'), findsOne);
      expect(find.text('Good'), findsOne);
      await tester.tap(find.text('Download'));
      expect(sent.last, isA<DownloadBook>());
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

      await tester.ensureVisible(find.text('Remove download'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove download'));
      await tester.pumpAndSettle();
      expect(sent.whereType<RemoveDownload>(), isEmpty);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(sent.last, isA<RemoveDownload>());
      expect(player.calls, ['stop']);
    });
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
      expect(sent, hasLength(before));
      expect(store.playback.state.value, isNull);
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
      expect(find.text('1 h 59 min left'), findsOne);
      await tester.tap(find.byTooltip('Resume'));

      await tester.tap(find.text('1 h 59 min left'));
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
      await tester.tap(find.text('1 h 59 min left'));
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
      'a book to continue': (tester) async =>
          showBooks([book(const Downloaded(), progress: started)], '1'),
      'the page of a book': (tester) async {
        showBooks([
          BookView(
            isbn: '1',
            title: 'A Book',
            authors: 'An Author',
            download: const Downloaded(),
            progress: started,
            // As light as these get.
            color: 0xFF4D4D1A,
          ),
        ]);
        await tester.pump();
        await openPage(tester);
        store.handle(
          const BookOpened(
            BookDetails(
              isbn: '1',
              subtitle: 'A Subtitle',
              narrators: 'A Narrator',
              series: 'A Series, book 1',
              description: 'Good.\n\nVery.',
            ),
          ),
        );
      },
      'the player': (tester) async {
        showBooks([book(const Downloaded())]);
        player.tell(playback(isPlaying: false));
        await tester.pump();
        await tester.tap(find.text('1 h 59 min left'));
      },
      'no books': (tester) async => showBooks([]),
      'a failure': (tester) async =>
          store.handle(const EngineFailed('Stopped')),
      'settings': (tester) async {
        showBooks([]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
      },
      'removing the account': (tester) async {
        showBooks([]);
        await tester.pump();
        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(find.text('Remove account'), 100);
        await tester.tap(find.text('Remove account'));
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

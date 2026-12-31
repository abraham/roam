import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/book_grid.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/message.dart';
import 'package:roam/ui/next_action.dart';
import 'package:roam/ui/page_bar.dart';
import 'package:roam/ui/player_bar.dart';
import 'package:roam/ui/search_page.dart';
import 'package:roam/ui/settings_page.dart';
import 'package:roam/ui/sign_in_form.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/library_store.dart';
import 'package:roam/ui/theme.dart';
import 'package:roam/ui/time.dart';

/// The home page.
class LibraryPage extends StatelessWidget {
  const LibraryPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: PageBar(
      title: const Text('Library'),
      isTitleInPage: true,
      actions: [
        ValueListenableBuilder(
          valueListenable: store.library.state,
          builder: (context, state, _) => switch (state) {
            Success(data: [_, ...]) => IconButton(
              icon: const Icon(Icons.search_rounded),
              tooltip: 'Search',
              onPressed: () => openSearch(context, store),
            ),
            _ => const SizedBox.shrink(),
          },
        ),
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Settings',
          onPressed: () => openSettings(context, store),
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      bottom: false,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          store.account.account,
          store.library.state,
          store.library.refreshState,
          store.library.filter,
          store.library.shown,
          store.library.hasArchived,
        ]),
        builder: (context, _) => RefreshIndicator(
          onRefresh: store.library.refreshNow,
          edgeOffset: MediaQuery.paddingOf(context).top,
          notificationPredicate: (notification) =>
              store.account.account.value is HasAccount &&
              notification.depth == 0,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              const PageStart(),
              const PageTitle('Library'),
              ..._content(context),
            ],
          ),
        ),
      ),
    ),
    extendBody: true,
    bottomNavigationBar: PlayerBar(store),
  );

  List<Widget> _content(BuildContext context) => switch ((
    store.library.state.value,
    store.account.account.value,
  )) {
    (Failure(:final error), _) => [
      WholePage(
        Message(
          Icons.error_outline,
          'Roam stopped working',
          'Restart it to see your library. (${error.reason})',
          action: FilledButton(
            onPressed: store.restart,
            child: const Text('Restart'),
          ),
        ),
      ),
    ],
    (_, NoAccount()) => [WholePage(SignInForm(store.account))],
    (Success(data: []), HasAccount()) => [WholePage(_empty(context))],
    (Success(), HasAccount()) => _books(context),
    (Initial() || Pending() || Success(), _) => const [WholePage(_Loading())],
  };

  /// A login can also be rejected by something else than refreshing.
  RefreshState get _refreshState => switch (store.account.account.value) {
    HasAccount(isSignedIn: false) => const Failure(LoadProblem.signedOut),
    _ => store.library.refreshState.value,
  };

  /// Without books, only Libro.fm can say whether there are any.
  Widget _empty(BuildContext context) => switch (_refreshState) {
    Initial() || Pending() => const _Loading(),
    Success() => const Message(
      Icons.menu_book_outlined,
      'No books yet',
      'Your Libro.fm audiobooks will be here.',
    ),
    Failure(:final error) => Message(
      Icons.cloud_off_outlined,
      'No books yet',
      _describe(error),
      action: _action(context, error),
    ),
  };

  List<Widget> _books(BuildContext context) {
    final isbns = store.library.shown.value;
    final isFiltered = store.library.filter.value != LibraryStore.everything;
    return [
      if (_refreshState case Failure(:final error))
        SliverToBoxAdapter(
          child: _Banner(_describe(error), action: _action(context, error)),
        ),
      SliverToBoxAdapter(
        child: BookFilters(
          store.library.filter.value,
          hasArchived: store.library.hasArchived.value,
          onChanged: store.library.setFilter,
        ),
      ),
      if (!isFiltered) ...[
        SliverToBoxAdapter(child: NextActionSection(store)),
        SliverToBoxAdapter(child: _InProgress(store)),
      ],
      if (isFiltered || isbns.isNotEmpty)
        SliverToBoxAdapter(
          child: BookGridHeader(
            store,
            isFiltered
                ? BookCount(isbns.length)
                : const SectionTitle('All books'),
          ),
        ),
      if (isbns.isEmpty && !isFiltered)
        WholePage(
          Message(
            Icons.archive_outlined,
            'All of your books are archived',
            'You can bring them back at any time.',
            action: FilledButton.tonal(
              onPressed: () => store.library.setFilter((
                isDownloaded: false,
                reading: null,
                isArchived: true,
              )),
              child: const Text('Show archived books'),
            ),
          ),
        )
      else if (isbns.isEmpty)
        NoSuchBooks(
          onShowAll: () => store.library.setFilter(LibraryStore.everything),
        )
      else
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
          sliver: BookGrid(store, [for (final isbn in isbns) GroupEntry(isbn)]),
        ),
    ];
  }

  String _describe(LoadProblem problem) {
    final updatedAt = store.library.updatedAt.value;
    return [
      switch (problem) {
        LoadProblem.unreachable => "Libro.fm can't be reached.",
        LoadProblem.signedOut =>
          'You are signed out of Libro.fm. Your library and progress '
              'are not updated.',
        LoadProblem.refused =>
          "Libro.fm doesn't accept this version of Roam. Look for an "
              'update.',
        LoadProblem.failed => "The library couldn't be updated.",
      },
      if (updatedAt != null)
        'Last updated ${formatAgo(clock.now().difference(updatedAt))}.',
    ].join(' ');
  }

  Widget _action(BuildContext context, LoadProblem problem) =>
      switch (problem) {
        LoadProblem.signedOut => TextButton(
          onPressed: () => openSignIn(Navigator.of(context), store),
          child: const Text('Sign back in'),
        ),
        _ => TextButton(
          onPressed: store.library.refresh,
          child: const Text('Try again'),
        ),
      };
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) =>
      const Center(child: LoadingIndicator(semanticsLabel: 'Loading library'));
}

class _Banner extends StatelessWidget {
  const _Banner(this.text, {required this.action});

  final String text;
  final Widget action;

  @override
  Widget build(BuildContext context) => _Card(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(liveRegion: true, child: Text(text)),
          Align(alignment: AlignmentDirectional.centerEnd, child: action),
        ],
      ),
    ),
  );
}

/// The books that the listener is likely to want, next to each other.
class _InProgress extends StatelessWidget {
  const _InProgress(this.store);

  final AppStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.library.inProgress,
      NextAction.changesOf(store),
    ]),
    builder: (context, _) {
      // That one is right above.
      final shown = switch (NextAction.of(store)) {
        ContinueBook(:final book) => book.value.isbn,
        null => null,
      };
      final isbns = [
        for (final isbn in store.library.inProgress.value)
          if (isbn != shown && store.library.find(isbn) != null) isbn,
      ];
      if (isbns.isEmpty) return const SizedBox.shrink();
      final size = (112 * textScaleOf(context)).clamp(112.0, 176.0);
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: pageMargin),
              child: SectionTitle('In progress'),
            ),
            SizedBox(
              height: CoverTile.heightOf(context, size),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: pageMargin),
                itemCount: isbns.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) => BookTile(
                  store,
                  store.library.find(isbns[index])!,
                  size: size,
                  showsStatus: true,
                  // The same book is also in the grid.
                  heroTag: 'progress-${isbns[index]}',
                  key: ValueKey(isbns[index]),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 12),
    child: Material(
      color: color,
      borderRadius: BorderRadius.circular(28),
      clipBehavior: Clip.antiAlias,
      child: child,
    ),
  );
}

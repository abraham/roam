import 'package:material_ui/material_ui.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/remote_data.dart';
import 'package:roam/ui/book_grid.dart';
import 'package:roam/ui/book_tile.dart';
import 'package:roam/ui/load_problem_card.dart';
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
          store.library.filterChanges,
          store.library.wishlist,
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
    (Success(data: []), HasAccount()) when !store.library.showsWishlist.value =>
      [
        if (store.library.wishlist.value.isNotEmpty)
          SliverToBoxAdapter(child: _filters()),
        WholePage(_empty(context)),
      ],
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
      describeLoadProblem(store, error),
      action: loadProblemAction(context, store, error),
    ),
  };

  Widget _filters() {
    final library = store.library;
    final isWishlist = library.showsWishlist.value;
    return BookFilters(
      library.filter.value,
      hasArchived: library.hasArchived.value,
      onChanged: library.setFilter,
      // It stays when nothing is left, so it can be turned off.
      wishlist: isWishlist || library.wishlist.value.isNotEmpty
          ? (
              isShown: isWishlist,
              onChanged: (isShown) => isShown
                  ? library.showWishlist()
                  : library.setFilter(LibraryStore.everything),
            )
          : null,
    );
  }

  List<Widget> _books(BuildContext context) => [
    // Signing back in is a NextAction.
    if (_refreshState case Failure(:final error)
        when error != LoadProblem.signedOut)
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 12),
          child: LoadProblemCard(store, error),
        ),
      ),
    SliverToBoxAdapter(child: _filters()),
    SliverToBoxAdapter(child: NextActionSection(store)),
    if (store.library.showsWishlist.value)
      ..._wishlist(context)
    else
      ..._ownBooks(context),
  ];

  List<Widget> _wishlist(BuildContext context) {
    final books = store.library.wishlist.value;
    if (books.isEmpty) {
      return [
        WholePage(
          Message(
            Icons.favorite_border_rounded,
            'Nothing on your wishlist',
            'Books that you add to it on Libro.fm will be here.',
            action: FilledButton.tonal(
              onPressed: () => store.library.setFilter(LibraryStore.everything),
              child: const Text('Show all books'),
            ),
          ),
        ),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(pageMargin, 4, pageMargin, 16),
          child: BookCount(books.length),
        ),
      ),
      _grid(context, books),
    ];
  }

  Widget _grid(BuildContext context, List<GroupEntry> entries) => SliverPadding(
    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
    sliver: BookGrid(store, entries),
  );

  List<Widget> _ownBooks(BuildContext context) {
    final isbns = store.library.shown.value;
    final isFiltered = store.library.isFiltered;
    return [
      if (!isFiltered) SliverToBoxAdapter(child: _InProgress(store)),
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
        _grid(context, [for (final isbn in isbns) GroupEntry(isbn)]),
    ];
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) =>
      const Center(child: LoadingIndicator(semanticsLabel: 'Loading library'));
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
        SignBackIn() || RemoveArchivedDownloads() || null => null,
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

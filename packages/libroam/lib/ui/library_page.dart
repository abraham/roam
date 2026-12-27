import 'dart:math';

import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/model/settings.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/book_tile.dart';
import 'package:libroam/ui/continue_card.dart';
import 'package:libroam/ui/message.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/search_page.dart';
import 'package:libroam/ui/settings_page.dart';
import 'package:libroam/ui/sign_in_form.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/stores/library_store.dart';
import 'package:libroam/ui/theme.dart';
import 'package:libroam/ui/time.dart';
import 'package:material_ui/material_ui.dart';

/// The home page.
class LibraryPage extends StatelessWidget {
  const LibraryPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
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
          notificationPredicate: (notification) =>
              store.account.account.value is HasAccount &&
              notification.depth == 0,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverAppBar.medium(
                title: const Text('Library'),
                actions: [
                  if (store.library.state.value case Success(data: [_, ...]))
                    IconButton(
                      icon: const Icon(Icons.search_rounded),
                      tooltip: 'Search',
                      onPressed: () => openSearch(context, store),
                    ),
                  IconButton(
                    icon: const Icon(Icons.settings_outlined),
                    tooltip: 'Settings',
                    onPressed: () => openSettings(context, store),
                  ),
                ],
              ),
              ..._content(context),
            ],
          ),
        ),
      ),
    ),
    bottomNavigationBar: PlayerBar(store),
  );

  List<Widget> _content(BuildContext context) =>
      switch ((store.library.state.value, store.account.account.value)) {
        (Failure(:final error), _) => [
          _Whole(
            Message(
              Icons.error_outline,
              'LibroAM stopped working',
              'Restart it to see your library. (${error.reason})',
              action: FilledButton(
                onPressed: store.restart,
                child: const Text('Restart'),
              ),
            ),
          ),
        ],
        (_, NoAccount()) => [_Whole(SignInForm(store.account))],
        (Success(data: []), HasAccount()) => [_Whole(_empty(context))],
        (Success(), HasAccount()) => _books(context),
        (Initial() || Pending() || Success(), _) => const [_Whole(_Loading())],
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
      SliverToBoxAdapter(child: _Filters(store.library)),
      if (!isFiltered) ...[
        SliverToBoxAdapter(child: ContinueCard(store)),
        SliverToBoxAdapter(child: _InProgress(store)),
      ],
      if (isFiltered || isbns.isNotEmpty)
        SliverToBoxAdapter(
          child: _Header(
            store,
            isFiltered ? BookCount(isbns.length) : const _Title('All books'),
          ),
        ),
      if (isbns.isEmpty && !isFiltered)
        _Whole(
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
        _Whole(
          Message(
            Icons.filter_alt_off_outlined,
            'No such books',
            'None of your books are like this now.',
            action: FilledButton.tonal(
              onPressed: () => store.library.setFilter(LibraryStore.everything),
              child: const Text('Show all books'),
            ),
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom + 16,
          ),
          sliver: _Grid(store, isbns),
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
          "Libro.fm doesn't accept this version of LibroAM. Look for an "
              'update.',
        LoadProblem.failed => "The library couldn't be updated.",
      },
      if (updatedAt != null)
        'Last updated ${formatAgo(DateTime.now().difference(updatedAt))}.',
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

/// Chooses which books to show. Those that are downloaded can also be, for example, in
/// progress, but a book is only one of the others. The archived ones are apart from all
/// that, so they can be filtered in the same way.
class _Filters extends StatelessWidget {
  const _Filters(this.library);

  final LibraryStore library;

  @override
  Widget build(BuildContext context) {
    final (:isDownloaded, :reading, :isArchived) = library.filter.value;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 12),
      child: Row(
        spacing: 8,
        children: [
          FilterChip(
            label: const Text('Downloaded'),
            selected: isDownloaded,
            onSelected: (isSelected) => library.setFilter((
              isDownloaded: isSelected,
              reading: reading,
              isArchived: isArchived,
            )),
          ),
          for (final (choice, text) in const [
            (Reading.inProgress, 'In progress'),
            (Reading.notStarted, 'Not started'),
            (Reading.finished, 'Finished'),
          ])
            FilterChip(
              label: Text(text),
              selected: reading == choice,
              onSelected: (isSelected) => library.setFilter((
                isDownloaded: isDownloaded,
                reading: isSelected ? choice : null,
                isArchived: isArchived,
              )),
            ),
          // It stays after the last one was brought back, so it can be turned off.
          if (isArchived || library.hasArchived.value)
            FilterChip(
              label: const Text('Archived'),
              selected: isArchived,
              onSelected: (isSelected) => library.setFilter((
                isDownloaded: isDownloaded,
                reading: reading,
                isArchived: isSelected,
              )),
            ),
        ],
      ),
    );
  }
}

/// Something that takes the whole page.
class _Whole extends StatelessWidget {
  const _Whole(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SliverFillRemaining(hasScrollBody: false, child: child);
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

/// The books by their covers. With large text, there is no space for that below a cover,
/// so it is a list.
class _Grid extends StatelessWidget {
  const _Grid(this.store, this.isbns);

  final AppStore store;
  final List<String> isbns;

  static const _space = 12.0;

  @override
  Widget build(BuildContext context) {
    if (textScaleOf(context) > 1.5) {
      return SliverList.builder(
        itemCount: isbns.length,
        itemBuilder: (context, index) => BookRow(
          store,
          store.library.book(isbns[index]),
          key: ValueKey(isbns[index]),
        ),
      );
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: pageMargin),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          // Three on a phone, and larger ones where there is more space.
          final wanted = width < 600 ? 100.0 : 144.0;
          final columns = max(2, (width + _space) ~/ (wanted + _space));
          final size = (width - _space * (columns - 1)) / columns;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: _space,
              mainAxisSpacing: 16,
              mainAxisExtent: BookTile.heightOf(context, size),
            ),
            itemCount: isbns.length,
            itemBuilder: (context, index) => BookTile(
              store,
              store.library.book(isbns[index]),
              size: size,
              key: ValueKey(isbns[index]),
            ),
          );
        },
      ),
    );
  }
}

/// The books that the listener is likely to want, next to each other.
class _InProgress extends StatelessWidget {
  const _InProgress(this.store);

  final AppStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.library.inProgress,
      store.library.lastPlayed,
      store.playback.state,
    ]),
    builder: (context, _) {
      // That one is right above.
      final shown = ContinueCard.isbnOf(store);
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
              child: _Title('In progress'),
            ),
            SizedBox(
              height: BookTile.heightOf(context, size),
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

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(text, style: Theme.of(context).textTheme.titleMediumEmphasized),
  );
}

/// What the grid below has, and its order.
class _Header extends StatelessWidget {
  const _Header(this.store, this.title);

  final AppStore store;
  final Widget title;

  static String _describe(LibrarySort sort) => switch (sort) {
    LibrarySort.newest => 'Newest',
    LibrarySort.title => 'Title',
    LibrarySort.author => 'Author',
    LibrarySort.recentlyPlayed => 'Recently played',
  };

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(pageMargin, 0, 4, 4),
    child: ValueListenableBuilder(
      valueListenable: store.settings,
      builder: (context, settings, _) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // As wide as there is space, so the button is at the end.
          const SizedBox(width: double.infinity),
          title,
          PopupMenuButton<LibrarySort>(
            tooltip: 'Sort books',
            initialValue: settings.sort,
            onSelected: (sort) =>
                store.changeSettings(store.settings.value.copyWith(sort: sort)),
            itemBuilder: (context) => [
              for (final sort in LibrarySort.values)
                CheckedPopupMenuItem(
                  value: sort,
                  checked: sort == settings.sort,
                  child: Text(_describe(sort)),
                ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    const Icon(Icons.sort_rounded, size: 20),
                    Text(
                      _describe(settings.sort),
                      semanticsLabel:
                          'Sorted by ${_describe(settings.sort).toLowerCase()}',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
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

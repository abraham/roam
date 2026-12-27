import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/book_actions.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/cover.dart';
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
      SliverToBoxAdapter(
        child: isFiltered ? BookCount(isbns.length) : _Continue(store),
      ),
      if (isbns.isEmpty)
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
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverList.builder(
            itemCount: isbns.length,
            itemBuilder: (context, index) => BookRow(
              store,
              store.library.book(isbns[index]),
              key: ValueKey(isbns[index]),
            ),
          ),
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
/// progress, but a book is only one of the others.
class _Filters extends StatelessWidget {
  const _Filters(this.library);

  final LibraryStore library;

  @override
  Widget build(BuildContext context) {
    final (:isDownloaded, :reading) = library.filter.value;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 4),
      child: Row(
        spacing: 8,
        children: [
          FilterChip(
            label: const Text('Downloaded'),
            selected: isDownloaded,
            onSelected: (isSelected) =>
                library.setFilter((isDownloaded: isSelected, reading: reading)),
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

/// The book to continue with, until something is played.
class _Continue extends StatelessWidget {
  const _Continue(this.store);

  final AppStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      store.library.lastPlayed,
      store.playback.state,
    ]),
    builder: (context, _) {
      final isbn = store.library.lastPlayed.value;
      final book = isbn == null ? null : store.library.find(isbn);
      if (book == null || store.playback.state.value != null) {
        return const SizedBox.shrink();
      }
      return ValueListenableBuilder(
        valueListenable: book,
        builder: (context, book, _) {
          final ThemeData(:textTheme, colorScheme: colors) = Theme.of(context);
          return _Card(
            color: switch (book.color) {
              final color? => Color(color),
              null => colors.surfaceContainerHigh,
            },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                spacing: 16,
                children: [
                  Cover(store.covers, book, size: 96),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        Text(
                          book.title,
                          style: textTheme.titleMediumEmphasized,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (book.progress case final progress?)
                          Text(progress.text, style: textTheme.bodySmall),
                        const SizedBox(height: 4),
                        FilledButton.icon(
                          onPressed: () => store.play(book.isbn),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text('Continue'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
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

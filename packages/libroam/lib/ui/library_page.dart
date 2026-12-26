import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/remote_data.dart';
import 'package:libroam/ui/book_row.dart';
import 'package:libroam/ui/message.dart';
import 'package:libroam/ui/player_bar.dart';
import 'package:libroam/ui/settings_page.dart';
import 'package:libroam/ui/sign_in_form.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:libroam/ui/stores/library_store.dart';
import 'package:material_ui/material_ui.dart';

/// The home page.
class LibraryPage extends StatelessWidget {
  const LibraryPage(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Library'),
      actions: [
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Settings',
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (context) => const SettingsPage()),
          ),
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
        ]),
        builder: (context, _) =>
            switch ((store.library.state.value, store.account.account.value)) {
              (Failure(:final error), _) => Message(
                Icons.error_outline,
                'LibroAM stopped working',
                'Restart it to see your library. (${error.reason})',
                action: FilledButton(
                  onPressed: store.restart,
                  child: const Text('Restart'),
                ),
              ),
              (_, NoAccount()) => SignInForm(store.account),
              (Success(data: []), HasAccount()) => _empty(context),
              (Success(:final data), HasAccount()) => _books(context, data),
              (Initial() || Pending() || Success(), _) => const _Loading(),
            },
      ),
    ),
    bottomNavigationBar: PlayerBar(store),
  );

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

  Widget _books(BuildContext context, List<String> isbns) => CustomScrollView(
    slivers: [
      if (_refreshState case Failure(:final error))
        SliverToBoxAdapter(
          child: _Banner(_describe(error), action: _action(context, error)),
        ),
      SliverPadding(
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        sliver: SliverList.builder(
          itemCount: isbns.length,
          itemBuilder: (context, index) => BookRow(
            store.library.book(isbns[index]),
            key: ValueKey(isbns[index]),
            onPlay: store.play,
            onDownload: store.library.download,
          ),
        ),
      ),
    ],
  );

  static String _describe(LoadProblem problem) => switch (problem) {
    LoadProblem.unreachable => "Libro.fm can't be reached.",
    LoadProblem.signedOut => 'You are signed out of Libro.fm.',
    LoadProblem.refused =>
      "Libro.fm doesn't accept this version of LibroAM. Look for an update.",
    LoadProblem.failed => "The library couldn't be updated.",
  };

  Widget _action(BuildContext context, LoadProblem problem) =>
      switch (problem) {
        LoadProblem.signedOut => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => SignInPage(store.account),
            ),
          ),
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
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(liveRegion: true, child: Text(text)),
          action,
        ],
      ),
    ),
  );
}

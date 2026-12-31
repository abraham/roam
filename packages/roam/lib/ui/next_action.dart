import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/ui/book_actions.dart';
import 'package:roam/ui/continue_card.dart';
import 'package:roam/ui/load_problem_card.dart';
import 'package:roam/ui/notice_card.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/stores/library_store.dart';
import 'package:roam/ui/theme.dart';

/// Something that the library suggests to do. There is at most one at a time.
sealed class NextAction {
  const NextAction();

  /// The most important one, or null if there is nothing to do.
  ///
  /// Add others in the order of how important they are, and what they depend on to
  /// [changesOf].
  static NextAction? of(AppStore store) {
    // Its card is turning into the player, which can close into the card again.
    if (_continue(store, store.playback.continuing.value) case final action?) {
      return action;
    }
    if (store.account.account.value case HasAccount(isSignedIn: false)) {
      return const SignBackIn();
    }
    if (store.library.filter.value != LibraryStore.everything) return null;
    if (store.archivedDownloads case final isbns when isbns.isNotEmpty) {
      return RemoveArchivedDownloads(isbns);
    }
    if (store.playback.state.value != null) return null;
    return _continue(store, store.library.lastPlayed.value);
  }

  /// Tells when [of] can be different.
  static Listenable changesOf(AppStore store) => Listenable.merge([
    store.account.account,
    store.library.filter,
    store.library.archivedDownloads,
    store.library.lastPlayed,
    store.playback.state,
    store.playback.continuing,
  ]);

  static ContinueBook? _continue(AppStore store, String? isbn) {
    final book = isbn == null ? null : store.library.find(isbn);
    return book == null ? null : ContinueBook(book);
  }
}

/// Libro.fm doesn't accept the login anymore, so nothing is updated.
final class SignBackIn extends NextAction {
  const SignBackIn();
}

/// They take space, but the listener is done with them.
final class RemoveArchivedDownloads extends NextAction {
  const RemoveArchivedDownloads(this.isbns);

  final List<String> isbns;
}

/// The last book, until something is played.
final class ContinueBook extends NextAction {
  const ContinueBook(this.book);

  final ValueListenable<BookView> book;
}

/// Shows the [NextAction], or nothing.
class NextActionSection extends StatelessWidget {
  const NextActionSection(this.store, {super.key});

  final AppStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: NextAction.changesOf(store),
    builder: (context, _) {
      final action = NextAction.of(store);
      if (action == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(pageMargin, 0, pageMargin, 16),
        child: switch (action) {
          SignBackIn() => LoadProblemCard(store, LoadProblem.signedOut),
          RemoveArchivedDownloads(:final isbns) => NoticeCard(
            text: Text(switch (isbns.length) {
              1 => '1 archived book is still downloaded.',
              final count => '$count archived books are still downloaded.',
            }),
            action: TextButton(
              onPressed: () => confirmRemoveArchived(context, store, isbns),
              child: Text(
                isbns.length == 1 ? 'Remove download' : 'Remove downloads',
              ),
            ),
          ),
          ContinueBook(:final book) => ContinueCard(store, book),
        },
      );
    },
  );
}

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/ui/continue_card.dart';
import 'package:roam/ui/stores/app_store.dart';
import 'package:roam/ui/theme.dart';

/// Something that the library suggests to do. There is at most one at a time.
sealed class NextAction {
  const NextAction();

  /// The most important one, or null if there is nothing to do.
  ///
  /// Add others with `??`, in the order of how important they are, and what they depend
  /// on to [changesOf].
  static NextAction? of(AppStore store) => _continueBook(store);

  /// Tells when [of] can be different.
  static Listenable changesOf(AppStore store) => Listenable.merge([
    store.library.lastPlayed,
    store.playback.state,
    store.playback.continuing,
  ]);

  /// The last book, until something is played. It stays while its card turns into the
  /// player, which can close into the card again.
  static ContinueBook? _continueBook(AppStore store) {
    final isbn =
        store.playback.continuing.value ??
        (store.playback.state.value == null
            ? store.library.lastPlayed.value
            : null);
    final book = isbn == null ? null : store.library.find(isbn);
    return book == null ? null : ContinueBook(book);
  }
}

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
          ContinueBook(:final book) => ContinueCard(store, book),
        },
      );
    },
  );
}

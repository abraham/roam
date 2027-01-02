import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/download_state.dart';
import 'package:roam/ui/confirm.dart';
import 'package:roam/ui/match_page.dart';
import 'package:roam/ui/page_route.dart';
import 'package:roam/ui/sheet.dart';
import 'package:roam/ui/sign_in_form.dart';
import 'package:roam/ui/start_builder.dart';
import 'package:roam/ui/stores/app_store.dart';

void startDownload(BuildContext context, AppStore store, String isbn) =>
    startDownloads(context, store, [isbn]);

/// Downloads books in this order, or says that this needs a login.
void startDownloads(BuildContext context, AppStore store, List<String> isbns) {
  if (store.account.account.value case HasAccount(isSignedIn: false)) {
    final navigator = Navigator.of(context);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('Sign in to Libro.fm to download books.'),
          action: SnackBarAction(
            label: 'Sign in',
            onPressed: () => openSignIn(navigator, store),
          ),
        ),
      );
    return;
  }
  isbns.forEach(store.library.download);
}

void openSignIn(NavigatorState navigator, AppStore store) {
  // It has been followed, or isn't needed anymore.
  ScaffoldMessenger.of(navigator.context).clearSnackBars();
  openPage(navigator.context, (context) => SignInPage(store.account));
}

Future<void> confirmRemoveDownload(
  BuildContext context,
  AppStore store,
  String isbn,
) async {
  final isSure = await confirm(
    context,
    title: 'Remove download?',
    text:
        'The book and your place in it stay. To listen again, you have to '
        'download it again.',
    action: 'Remove',
  );
  if (isSure) store.removeDownload(isbn);
}

/// Removes the downloads of archived books.
Future<void> confirmRemoveArchived(
  BuildContext context,
  AppStore store,
  List<String> isbns,
) async {
  final isSure = await confirm(
    context,
    title: 'Remove downloads of archived books?',
    text:
        'The books and your place in them stay. To listen again, you have to '
        'download them again.',
    action: 'Remove',
  );
  if (!isSure) return;
  // They can have changed while this was open, such as by playing one of them.
  final left = store.archivedDownloads.toSet();
  isbns.where(left.contains).forEach(store.removeDownload);
}

/// Archives a book and removes its download, or brings it back. It can be gone from the
/// page then, so this can be undone, which downloads it again.
void setArchived(
  BuildContext context,
  AppStore store,
  BookView book, {
  required bool isArchived,
}) {
  final isbn = book.isbn;
  final removesDownload = isArchived && book.download is! NotDownloaded;
  if (removesDownload) store.removeDownload(isbn);
  store.library.setArchived(isbn, isArchived: isArchived);
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        persist: false,
        content: Text(isArchived ? 'Book archived' : 'Back in your library'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (removesDownload) store.library.download(isbn);
            store.library.setArchived(isbn, isArchived: !isArchived);
          },
        ),
      ),
    );
}

/// The most useful thing to do with a book.
({IconData icon, String label, VoidCallback run}) mainAction(
  BuildContext context,
  AppStore store,
  BookView book,
) {
  final BookView(:isbn, :download, :reading) = book;
  return switch (download) {
    NotDownloaded() => (
      icon: Icons.download_rounded,
      label: 'Download',
      run: () => startDownload(context, store, isbn),
    ),
    DownloadFailed() => (
      icon: Icons.refresh_rounded,
      label: 'Download again',
      run: () => startDownload(context, store, isbn),
    ),
    DownloadWaiting() || Downloading() => (
      icon: Icons.close_rounded,
      label: 'Cancel download',
      run: () => store.removeDownload(isbn),
    ),
    Downloaded() => (
      icon: Icons.play_arrow_rounded,
      label: reading == Reading.inProgress ? 'Resume' : 'Play',
      run: () => store.play(isbn),
    ),
  };
}

/// What can be done with a book. [hasMain] is false where the most useful of it is a
/// button already.
void openActions(
  BuildContext context,
  AppStore store,
  ValueListenable<BookView> book, {
  bool hasMain = true,
}) {
  // The book can be gone from where it was by the time that something is chosen.
  final page = Navigator.of(context).context;
  openSheet(
    context,
    title: book.value.title,
    builder: (sheet) => ValueListenableBuilder(
      valueListenable: book,
      builder: (sheet, book, _) {
        final (:icon, :label, :run) = mainAction(page, store, book);
        final isFinished = book.reading == Reading.finished;
        Widget action(IconData icon, String label, VoidCallback run) =>
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () {
                Navigator.of(sheet).pop();
                run();
              },
            );
        return Column(
          children: [
            if (hasMain) action(icon, label, run),
            action(
              isFinished ? Icons.remove_done_rounded : Icons.done_rounded,
              isFinished ? 'Mark as not finished' : 'Mark as finished',
              () =>
                  store.library.setFinished(book.isbn, isFinished: !isFinished),
            ),
            action(
              book.isArchived
                  ? Icons.unarchive_outlined
                  : Icons.archive_outlined,
              book.isArchived ? 'Unarchive' : 'Archive',
              () =>
                  setArchived(page, store, book, isArchived: !book.isArchived),
            ),
            if (store.catalog.state.value == CatalogState.connected)
              action(
                Icons.auto_stories_outlined,
                'Book on Hardcover',
                () => openMatch(page, store, book.isbn),
              ),
            action(
              Icons.open_in_new_rounded,
              'Book on Libro.fm',
              () => openOwnOnLibroFm(page, store, book),
            ),
            if (book.download is Downloaded)
              action(
                Icons.delete_outline_rounded,
                'Remove download',
                () => confirmRemoveDownload(page, store, book.isbn),
              ),
          ],
        );
      },
    ),
  );
}

/// What is worth knowing about a download that isn't done, or null.
String? describeDownload(DownloadState download) => switch (download) {
  NotDownloaded() || Downloaded() => null,
  DownloadWaiting() => 'Waiting to download',
  Downloading(:final percent) => 'Downloading, $percent%',
  DownloadFailed(:final problem) => switch (problem) {
    DownloadProblem.signedOut => 'Sign in to download this book',
    DownloadProblem.noM4b => "This book can't be downloaded by Roam yet",
    DownloadProblem.noSpace => 'Not enough space to download this book',
    DownloadProblem.failed => 'The download failed',
  },
};

/// The most useful thing to do with a book, as a button in the library.
class BookButton extends StatelessWidget {
  const BookButton(this.store, this.book, {super.key});

  final AppStore store;
  final BookView book;

  @override
  Widget build(BuildContext context) {
    final BookView(:isbn, :title, :download, :progress) = book;
    return switch (download) {
      NotDownloaded() => IconButton(
        icon: const Icon(Icons.download_rounded),
        tooltip: 'Download $title',
        onPressed: () => startDownload(context, store, isbn),
      ),
      DownloadFailed() => IconButton(
        icon: const Icon(Icons.refresh_rounded),
        tooltip: 'Download $title again',
        onPressed: () => startDownload(context, store, isbn),
      ),
      Downloaded() => StartBuilder(
        store.playback,
        isbn,
        builder: (context, isStarting) => IconButton.filledTonal(
          icon: Icon(isStarting ? startingIcon : Icons.play_arrow_rounded),
          tooltip: isStarting
              ? 'Starting $title'
              : progress == null || progress.isFinished
              ? 'Play $title'
              : 'Resume $title',
          onPressed: () => store.play(isbn),
        ),
      ),
      DownloadWaiting() => const DownloadProgress(0),
      Downloading(:final percent) => DownloadProgress(percent),
    };
  }
}

/// As large as a button. The text next to it says the same to screen readers.
class DownloadProgress extends StatelessWidget {
  const DownloadProgress(this.percent, {super.key});

  final int percent;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: 48,
      child: Padding(
        padding: const EdgeInsets.all(12),
        // Never one that spins, which would redraw for as long as there is no
        // network.
        child: CircularProgressIndicator(strokeWidth: 3, value: percent / 100),
      ),
    ),
  );
}

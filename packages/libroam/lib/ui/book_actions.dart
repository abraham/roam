import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/ui/confirm.dart';
import 'package:libroam/ui/sign_in_form.dart';
import 'package:libroam/ui/stores/app_store.dart';
import 'package:material_ui/material_ui.dart';

/// Downloads a book, or says that this needs a login.
void startDownload(BuildContext context, AppStore store, String isbn) {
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
  store.library.download(isbn);
}

void openSignIn(NavigatorState navigator, AppStore store) {
  // It has been followed, or isn't needed anymore.
  ScaffoldMessenger.of(navigator.context).clearSnackBars();
  navigator.push(
    MaterialPageRoute<void>(builder: (context) => SignInPage(store.account)),
  );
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

/// What is worth knowing about a download that isn't done, or null.
String? describeDownload(DownloadState download) => switch (download) {
  NotDownloaded() || Downloaded() => null,
  DownloadWaiting() => 'Waiting to download',
  Downloading(:final percent) => 'Downloading, $percent%',
  DownloadFailed(:final problem) => switch (problem) {
    DownloadProblem.signedOut => 'Sign in to download this book',
    DownloadProblem.noM4b => "This book can't be downloaded by LibroAM yet",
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
      Downloaded() => IconButton.filledTonal(
        icon: const Icon(Icons.play_arrow_rounded),
        tooltip: progress == null || progress.isFinished
            ? 'Play $title'
            : 'Resume $title',
        onPressed: () => store.play(isbn),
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

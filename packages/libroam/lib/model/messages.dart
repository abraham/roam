import 'package:libroam/model/account_state.dart';
import 'package:libroam/model/book_view.dart';
import 'package:libroam/model/load_problem.dart';
import 'package:libroam/model/playback.dart';

/// Sent from the UI isolate to the engine isolate.
sealed class Command {
  const Command();
}

/// Asks for the books to show. Every request has a higher [viewId] than the one
/// before, and events for earlier ones are ignored.
final class OpenLibrary extends Command {
  const OpenLibrary(this.viewId);

  final int viewId;
}

/// Asks Libro.fm for changes to the library.
final class RefreshLibrary extends Command {
  const RefreshLibrary({this.onlyIfStale = false});

  /// Does nothing if that was done a short while ago.
  final bool onlyIfStale;
}

/// Asks for what the page of a book shows.
final class OpenBook extends Command {
  const OpenBook(this.isbn);

  final String isbn;
}

/// Asks for covers, most urgent first. Repeating a request is harmless.
final class WantCovers extends Command {
  const WantCovers(this.urls, {this.used = const []});

  final List<String> urls;

  /// The covers that were shown again since the last request, so they are kept.
  final List<String> used;
}

final class SignIn extends Command {
  const SignIn(this.email, this.password);

  final String email;
  final String password;
}

/// Forgets the login. Everything else on this device stays.
final class SignOut extends Command {
  const SignOut();
}

/// Deletes the account and everything that belongs to it from this device.
final class RemoveAccount extends Command {
  const RemoveAccount();
}

final class DownloadBook extends Command {
  const DownloadBook(this.isbn);

  final String isbn;
}

/// Deletes the audio of a book, or stops downloading it. The book and the
/// listener's position stay.
final class RemoveDownload extends Command {
  const RemoveDownload(this.isbn);

  final String isbn;
}

/// Android gave the app time to download everything that waits.
final class DownloadJobStarted extends Command {
  const DownloadJobStarted(this.jobId);

  /// Higher for each job.
  final int jobId;
}

/// Android took that time back.
final class DownloadJobStopped extends Command {
  const DownloadJobStopped(this.jobId);

  final int jobId;
}

/// Asks for what is needed to play a downloaded book.
final class PlayBook extends Command {
  const PlayBook(this.isbn);

  final String isbn;
}

final class SavePosition extends Command {
  const SavePosition(
    this.isbn, {
    required this.position,
    required this.fileDuration,
    required this.time,
  });

  final String isbn;

  /// Time in the file.
  final Duration position;

  /// Null until the player knows it.
  final Duration? fileDuration;

  /// When the listener was there.
  final DateTime time;
}

/// Sent from the engine isolate to the UI isolate.
sealed class EngineEvent {
  const EngineEvent();
}

final class AccountChanged extends EngineEvent {
  const AccountChanged(this.account);

  final AccountState account;
}

/// Answers [SignIn] when it didn't lead to an [AccountChanged].
final class SignInFailed extends EngineEvent {
  const SignInFailed(this.problem);

  final SignInProblem problem;
}

/// Answers [OpenLibrary], and is sent again when the library changes.
final class LibraryLoaded extends EngineEvent {
  const LibraryLoaded(
    this.viewId,
    this.books, {
    this.lastPlayed,
    this.updatedAt,
  });

  final int viewId;

  /// In the order to show them.
  final List<BookView> books;

  /// The ISBN of the downloaded book to continue with, if there is one.
  final String? lastPlayed;

  /// When Libro.fm last said what is in the library.
  final DateTime? updatedAt;
}

/// Answers [OpenBook].
final class BookOpened extends EngineEvent {
  const BookOpened(this.details);

  final BookDetails details;
}

/// Answers [WantCovers], once for each cover that is there.
final class CoverReady extends EngineEvent {
  const CoverReady(this.url, this.path);

  final String url;
  final String path;
}

final class BookChanged extends EngineEvent {
  const BookChanged(this.book);

  final BookView book;
}

final class RefreshStarted extends EngineEvent {
  const RefreshStarted();
}

final class RefreshEnded extends EngineEvent {
  const RefreshEnded(this.problem, {this.updatedAt});

  /// Null if it worked.
  final LoadProblem? problem;

  /// When it last worked.
  final DateTime? updatedAt;
}

/// Something waits to be downloaded, so Android has to be asked for time.
final class DownloadJobNeeded extends EngineEvent {
  const DownloadJobNeeded();
}

final class DownloadJobProgress extends EngineEvent {
  const DownloadJobProgress(this.title, this.percent);

  final String title;
  final int percent;
}

/// A job has nothing left to do, unless Android should [retry] it later.
final class DownloadJobEnded extends EngineEvent {
  const DownloadJobEnded(this.jobId, {required this.retry});

  final int jobId;
  final bool retry;
}

/// Answers [PlayBook], unless the book has to be downloaded again.
final class PlaybackReady extends EngineEvent {
  const PlaybackReady(this.item);

  final PlaybackItem item;
}

/// The engine can't start, or stopped. It does nothing until it is restarted.
final class EngineFailed extends EngineEvent {
  const EngineFailed(this.reason);

  /// The kind of error, without anything private.
  final String reason;
}

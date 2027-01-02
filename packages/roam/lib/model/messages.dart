import 'package:roam/model/account_state.dart';
import 'package:roam/model/book_view.dart';
import 'package:roam/model/bookmark_view.dart';
import 'package:roam/model/catalog_book.dart';
import 'package:roam/model/catalog_state.dart';
import 'package:roam/model/chapter_view.dart';
import 'package:roam/model/download_view.dart';
import 'package:roam/model/group_view.dart';
import 'package:roam/model/load_problem.dart';
import 'package:roam/model/playback.dart';
import 'package:roam/model/settings.dart';
import 'package:roam/model/store_link.dart';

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

/// Asks for the books of a group, such as an author.
final class OpenGroup extends Command {
  const OpenGroup(this.group);

  final GroupId group;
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

/// Starts connecting an account of Hardcover. Answered by [CatalogSignInReady] or
/// [CatalogConnectFailed].
final class ConnectCatalog extends Command {
  const ConnectCatalog();
}

/// The browser came back from Hardcover, or something else opened the same URI. Answered
/// by [CatalogChanged] or [CatalogConnectFailed].
final class FinishCatalogSignIn extends Command {
  const FinishCatalogSignIn(this.redirect);

  final String redirect;
}

/// Forgets the account of Hardcover.
final class DisconnectCatalog extends Command {
  const DisconnectCatalog();
}

/// Asks which books of Hardcover match [text], to choose which one a book is. Answered by
/// [CatalogSearched], unless another search came after it.
final class SearchCatalog extends Command {
  const SearchCatalog(this.isbn, this.text);

  final String isbn;
  final String text;
}

/// Asks whether Libro.fm sells a book of Hardcover that is in a series.
final class FindInStore extends Command {
  const FindInStore(this.bookId);

  final int bookId;
}

/// The listener knows which book of Hardcover one in the library is.
final class ChooseMatch extends Command {
  const ChooseMatch(this.isbn, this.bookId);

  final String isbn;

  /// Null if it is none of them.
  final int? bookId;
}

/// Forgets what the listener chose, and finds the book again.
final class ForgetMatch extends Command {
  const ForgetMatch(this.isbn);

  final String isbn;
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

/// The app is on the screen, which is when Android allows downloads to start.
final class ResumeDownloads extends Command {
  const ResumeDownloads();
}

/// Asks for the downloads to manage, now and whenever they change.
final class OpenDownloads extends Command {
  const OpenDownloads();
}

/// Asks for what is needed to play a downloaded book.
final class PlayBook extends Command {
  const PlayBook(this.isbn, {this.from});

  final String isbn;

  /// Where to start. Null to continue where the listener was, on any device.
  final Duration? from;
}

/// Asks for what was played last, for Android.
final class FindLastPlayed extends Command {
  const FindLastPlayed();
}

/// Marks a book as finished or not, whatever its position is.
final class SetFinished extends Command {
  const SetFinished(this.isbn, {required this.isFinished});

  final String isbn;
  final bool isFinished;
}

/// Puts a book away, or back into the library. Its download and position stay.
final class SetArchived extends Command {
  const SetArchived(this.isbn, {required this.isArchived});

  final String isbn;
  final bool isArchived;
}

/// Remembers how fast to play a book.
final class SetSpeed extends Command {
  const SetSpeed(this.isbn, this.speed);

  final String isbn;

  /// In percent.
  final int speed;
}

final class ChangeSettings extends Command {
  const ChangeSettings(this.settings);

  final Settings settings;
}

/// Asks for the bookmarks of a book.
final class OpenBookmarks extends Command {
  const OpenBookmarks(this.isbn);

  final String isbn;
}

/// Saves a place in the book that is playing. Answered by [BookmarksLoaded] or
/// [BookmarkNotSaved].
final class AddBookmark extends Command {
  const AddBookmark(this.id, this.isbn, this.position);

  final String id;
  final String isbn;

  /// Time in the file.
  final Duration position;
}

/// Replaces the note of a bookmark. Empty for none.
final class EditBookmark extends Command {
  const EditBookmark(this.id, this.note);

  final String id;
  final String note;
}

final class DeleteBookmark extends Command {
  const DeleteBookmark(this.id);

  final String id;
}

/// The sleep timer paused a book, so the listener may want to return there.
final class SaveSleepStop extends Command {
  const SaveSleepStop(this.isbn, this.position);

  final String isbn;

  /// Time in the file.
  final Duration position;
}

/// Asks what Libro.fm doesn't have, and would be lost with the account.
final class CountUnsynced extends Command {
  const CountUnsynced();
}

final class SavePosition extends Command {
  const SavePosition(
    this.isbn, {
    required this.position,
    required this.fileDuration,
    required this.time,
    required this.isPlaying,
  });

  final String isbn;

  /// Time in the file.
  final Duration position;

  /// Null until the player knows it.
  final Duration? fileDuration;

  /// When the listener was there.
  final DateTime time;
  final bool isPlaying;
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

/// Doesn't come if this build can't connect an account of Hardcover.
final class CatalogChanged extends EngineEvent {
  const CatalogChanged(this.state);

  final CatalogState state;
}

/// How many books of the library Hardcover knows. Comes while they are looked up, after
/// that, and when the listener corrected one.
final class CatalogCounted extends EngineEvent {
  const CatalogCounted({
    required this.found,
    required this.total,
    required this.isRunning,
    this.missing = const [],
  });

  final int found;
  final int total;

  /// The ISBNs of those that weren't found, or not yet.
  final List<String> missing;

  /// Whether some are still looked up.
  final bool isRunning;
}

/// Answers [FindInStore].
final class StoreSearched extends EngineEvent {
  const StoreSearched(this.bookId, this.link);

  final int bookId;

  /// Null if it wasn't found.
  final StoreLink? link;
}

/// Answers [SearchCatalog].
final class CatalogSearched extends EngineEvent {
  const CatalogSearched(this.isbn, this.text, this.result);

  final String isbn;
  final String text;

  /// Never pending.
  final MatchSearch result;
}

/// Answers [ConnectCatalog] with the page to open in the browser.
final class CatalogSignInReady extends EngineEvent {
  const CatalogSignInReady(this.url);

  final String url;
}

/// Answers [ConnectCatalog] and [FinishCatalogSignIn] when they didn't work.
final class CatalogConnectFailed extends EngineEvent {
  const CatalogConnectFailed(this.problem);

  final ConnectProblem problem;
}

/// Answers [OpenLibrary] with all books. Only [LibraryChanged] and [BookChanged] come
/// after that, unless the account is removed.
final class LibraryLoaded extends EngineEvent {
  const LibraryLoaded(
    this.viewId,
    this.books, {
    this.lastPlayed,
    this.inProgress = const [],
    this.updatedAt,
  });

  final int viewId;

  /// In the order to show them.
  final List<BookView> books;

  /// The ISBN of the downloaded book to continue with, if there is one.
  final String? lastPlayed;

  /// The books that were started and not finished, the one that was played last first.
  /// Only the first ones if there are many.
  final List<String> inProgress;

  /// When Libro.fm last said what is in the library.
  final DateTime? updatedAt;
}

/// What is different since the library was sent.
final class LibraryChanged extends EngineEvent {
  const LibraryChanged(
    this.viewId, {
    this.books = const [],
    this.isbns,
    this.lastPlayed,
    this.inProgress = const [],
  });

  final int viewId;

  /// The ones that are new or look different.
  final List<BookView> books;

  /// All books in the order to show them, or null if that is the same.
  final List<String>? isbns;

  /// The same as [LibraryLoaded.lastPlayed], also if that didn't change.
  final String? lastPlayed;

  /// The same as [LibraryLoaded.inProgress], also if that didn't change.
  final List<String> inProgress;
}

/// The wishlist of the listener at Libro.fm, without what they have. Comes before
/// [LibraryLoaded], and when it is different.
final class WishlistChanged extends EngineEvent {
  const WishlistChanged(this.books);

  /// In Libro.fm's order.
  final List<WishedBook> books;
}

/// Answers [OpenBook].
final class BookOpened extends EngineEvent {
  const BookOpened(this.details);

  final BookDetails details;
}

/// Answers [OpenGroup]. Comes again for a series or an author when Hardcover said which
/// other books there are.
final class GroupOpened extends EngineEvent {
  const GroupOpened(this.group, this.view);

  final GroupId group;
  final GroupView view;
}

/// Answers [WantCovers], once for each cover that is there.
final class CoverReady extends EngineEvent {
  const CoverReady(this.url, this.path);

  final String url;
  final String path;
}

/// Answers [WantCovers] for a cover that couldn't be downloaded.
final class CoverFailed extends EngineEvent {
  const CoverFailed(this.url);

  final String url;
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
  const DownloadJobNeeded({required this.isRequested});

  /// Whether the listener asked for it right now.
  final bool isRequested;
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

/// Answers [OpenDownloads].
final class DownloadsLoaded extends EngineEvent {
  const DownloadsLoaded(this.downloads, {required this.summary});

  final List<DownloadView> downloads;

  /// Such as `1.2 GB used, 34 GB free`.
  final String summary;
}

/// The listener was somewhere else on another device since, so the player has to go
/// there.
final class PositionMoved extends EngineEvent {
  const PositionMoved(this.isbn, this.position, {this.evenIfPlaying = false});

  final String isbn;
  final Duration position;

  /// The book only just started to play from the old position.
  final bool evenIfPlaying;
}

/// Positions can't be saved on this device, such as when its storage is full, or can
/// be again. What is missing is saved then.
final class ProgressSaveChanged extends EngineEvent {
  const ProgressSaveChanged({required this.isWorking});

  final bool isWorking;
}

/// Libro.fm couldn't be told about a position, so that has to be tried again.
final class PositionsNotSaved extends EngineEvent {
  const PositionsNotSaved();
}

/// Answers [CountUnsynced].
final class UnsyncedCounted extends EngineEvent {
  const UnsyncedCounted(this.positions, {this.bookmarks = 0});

  /// These can still be sent.
  final int positions;

  /// Bookmarks can't be sent to Libro.fm.
  final int bookmarks;
}

/// Answers [FindLastPlayed]. Null if there is nothing to continue with.
final class LastPlayedFound extends EngineEvent {
  const LastPlayedFound(this.item);

  final PlaybackItem? item;
}

/// Answers [PlayBook] when the audio was replaced and doesn't have the listener's
/// position anymore, so they have to choose one.
final class PositionLost extends EngineEvent {
  const PositionLost(this.isbn, this.chapters);

  final String isbn;
  final List<ChapterView> chapters;
}

/// Answers [PlayBook], unless the book has to be downloaded again.
final class PlaybackReady extends EngineEvent {
  const PlaybackReady(this.item);

  final PlaybackItem item;
}

/// Answers [PlayBook] when its audio is gone, so it has to be downloaded again.
final class AudioMissing extends EngineEvent {
  const AudioMissing(this.isbn);

  final String isbn;
}

/// Sent when the engine starts, and after [ChangeSettings].
final class SettingsChanged extends EngineEvent {
  const SettingsChanged(this.settings);

  final Settings settings;
}

final class BookmarkNotSaved extends EngineEvent {
  const BookmarkNotSaved(this.id);

  final String id;
}

/// Answers [OpenBookmarks], and is sent again when they change.
final class BookmarksLoaded extends EngineEvent {
  const BookmarksLoaded(this.isbn, this.bookmarks);

  final String isbn;

  /// In the order of the book, after the place where the sleep timer paused.
  final List<BookmarkView> bookmarks;
}

/// Something that nothing expected went wrong with a command, such as when the storage is
/// full. The engine goes on.
final class CommandFailed extends EngineEvent {
  const CommandFailed(this.command, this.reason);

  /// To try it again.
  final Command command;

  /// The kind of error, without anything private.
  final String reason;
}

/// The engine can't start, or stopped. It does nothing until it is restarted.
final class EngineFailed extends EngineEvent {
  const EngineFailed(this.reason);

  /// The kind of error, without anything private.
  final String reason;
}

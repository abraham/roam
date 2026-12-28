import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:roam/engine/accounts/accounts.dart';
import 'package:roam/engine/artwork/artwork.dart';
import 'package:roam/engine/bookmarks/bookmarks.dart';
import 'package:roam/engine/catalog/catalog.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/downloads/downloads.dart';
import 'package:roam/engine/library/library.dart';
import 'package:roam/engine/progress/progress.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/engine/sync/sync.dart';
import 'package:roam/model/account_state.dart';
import 'package:roam/model/messages.dart';

/// Passes each command to the domain that handles it, and does what takes several
/// of them.
final class Engine {
  /// Keeps audio and its covers in [folder], and other covers in [coverCache].
  /// Uses [dio] for Libro.fm, and [fileDio] for everything else.
  /// [hardcoverId] can be empty, and then no account of Hardcover can be connected.
  /// [freeSpace] says how many bytes are free, or null.
  Engine(
    this._emit, {
    required this._database,
    required TokenStore tokens,
    required String hardcoverId,
    required TokenStore hardcoverTokens,
    required TokenStore hardcoverSignIn,
    required Dio dio,
    required Dio fileDio,
    required Directory folder,
    required Directory coverCache,
    required Future<int?> Function() freeSpace,
  }) {
    _accounts = Accounts(
      _emit,
      database: _database,
      tokens: tokens,
      dio: dio,
      onSignedIn: () {
        _downloads.resume();
        _library.sendChanges();
        unawaited(_library.refresh());
      },
      onSignedOut: () {
        _downloads.pause();
        _sync.cancel();
        _library
          ..cancelRefresh()
          ..sendChanges();
      },
    );
    _catalog = Catalog(
      _emit,
      database: _database,
      clientId: hardcoverId,
      tokens: hardcoverTokens,
      signIn: hardcoverSignIn,
      dio: fileDio,
    );
    _artwork = Artwork(
      _emit,
      database: _database,
      dio: fileDio,
      cache: coverCache,
      kept: Directory('${folder.path}/covers'),
      onColor: (isbn) => _library.update(isbn),
    );
    _downloads = Downloads(
      _emit,
      database: _database,
      accounts: _accounts,
      dio: fileDio,
      folder: folder,
      freeSpace: freeSpace,
      onChanged: (isbn) => _library.update(isbn),
      onDownloaded: (isbn, coverUrl) {
        if (coverUrl != null) _artwork.keep(coverUrl);
        _progress.locate(isbn);
        _bookmarks.locate(isbn);
      },
      onRemoved: _artwork.release,
    );
    _sync = PositionSync(
      _emit,
      database: _database,
      accounts: _accounts,
      saveUnsaved: () => _progress.saveUnsaved(),
      onNotSaved: (progress) => _progress.receive(progress),
      onChanged: (isbn) => _library.update(isbn),
    );
    _bookmarks = Bookmarks(_emit, database: _database);
    _library = Library(
      _emit,
      database: _database,
      accounts: _accounts,
      sync: _sync,
      bookmarks: _bookmarks,
      catalog: _catalog,
      percentOf: _downloads.percentOf,
      onUpdated: () => unawaited(_catalog.lookUp()),
    );
    _progress = Progress(
      _emit,
      database: _database,
      library: _library,
      sync: _sync,
      folder: folder,
      coverPathOf: _artwork.pathOf,
    );
  }

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  late final Accounts _accounts;
  late final Artwork _artwork;
  late final Catalog _catalog;
  late final Library _library;
  late final Downloads _downloads;
  late final Progress _progress;
  late final PositionSync _sync;
  late final Bookmarks _bookmarks;

  void start() {
    _emit(SettingsChanged(_database.readSettings()));
    _accounts.start();
    _catalog.start();
    unawaited(_library.refresh());
    _downloads.start();
    unawaited(_artwork.open());
  }

  Future<void> _removeAccount() async {
    // Also stops whatever still waits for an answer from writing it.
    await _accounts.signOut();
    _database.deleteAccount();
    _emit(const AccountChanged(NoAccount()));
    _library.sendAll();
    try {
      await _downloads.clear();
      await _artwork.clear();
    } on FileSystemException catch (error, stack) {
      report(error, stack);
    }
    await _catalog.disconnect();
  }

  /// Every command is done or fails, so the UI never waits for an answer in vain.
  void handle(Command command) => unawaited(_try(command));

  Future<void> _try(Command command) async {
    try {
      await _handle(command);
    } catch (error, stack) {
      report(error, stack);
      _emit(CommandFailed(command, describe(error)));
    }
  }

  /// Returns what takes longer.
  Future<void>? _handle(Command command) {
    switch (command) {
      case OpenLibrary(:final viewId):
        _library.open(viewId);
      case RefreshLibrary(:final onlyIfStale):
        return _library.refresh(onlyIfStale: onlyIfStale);
      case OpenBook(:final isbn):
        _library.openBook(isbn);
      case OpenGroup(:final group):
        return _library.openGroup(group);
      case WantCovers():
        _artwork.want(command);
      case SignIn(:final email, :final password):
        return _accounts.signIn(email, password);
      case SignOut():
        return _accounts.signOut();
      case RemoveAccount():
        return _removeAccount();
      case ConnectCatalog():
        return _catalog.connect();
      case FinishCatalogSignIn(:final redirect):
        return _catalog.finish(redirect);
      case DisconnectCatalog():
        return _catalog.disconnect();
      case SearchCatalog(:final isbn, :final text):
        return _catalog.search(isbn, text);
      case FindInStore(:final bookId):
        return _catalog.findInStore(bookId);
      case ChooseMatch(:final isbn, :final bookId):
        _catalog.choose(isbn, bookId);
      case ForgetMatch(:final isbn):
        _catalog.forget(isbn);
      case DownloadBook(:final isbn):
        _downloads.add(isbn);
      case RemoveDownload(:final isbn):
        _downloads.remove(isbn);
        // It can have been the last played one, or only shown for its download.
        _library.sendChanges();
      case DownloadJobStarted(:final jobId):
        _downloads.startJob(jobId);
      case DownloadJobStopped(:final jobId):
        _downloads.stopJob(jobId);
      case ResumeDownloads():
        _downloads.askForJob();
      case OpenDownloads():
        return _downloads.open();
      case PlayBook():
        return _progress.play(command);
      case FindLastPlayed():
        return _progress.findLastPlayed();
      case SavePosition():
        _progress.save(command);
      case SetFinished(:final isbn, :final isFinished):
        _progress.setFinished(isbn, isFinished: isFinished);
      case SetArchived(:final isbn, :final isArchived):
        _progress.setArchived(isbn, isArchived: isArchived);
      case CountUnsynced():
        _emit(
          UnsyncedCounted(
            _progress.countUnsynced(),
            bookmarks: _database.countOwnBookmarks(),
          ),
        );
      case SetSpeed(:final isbn, :final speed):
        _database.writeSpeed(isbn, speed);
        _library.update(isbn);
      case ChangeSettings(:final settings):
        final before = _database.readSettings();
        _database.writeSettings(settings);
        _emit(SettingsChanged(settings));
        // Books say how long they take at their speed.
        if (settings.speed != before.speed || settings.sort != before.sort) {
          _library.sendChanges();
        }
      case OpenBookmarks(:final isbn):
        _bookmarks.open(isbn);
      case AddBookmark():
        _bookmarks.add(command);
      case EditBookmark():
        _bookmarks.edit(command);
      case DeleteBookmark(:final id):
        _bookmarks.delete(id);
      case SaveSleepStop():
        _bookmarks.addSleepStop(command);
    }
    return null;
  }
}

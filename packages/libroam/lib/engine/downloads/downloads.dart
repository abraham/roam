import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:dio/dio.dart';
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/downloads/file_download.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/model/download_state.dart';
import 'package:libroam/model/download_view.dart';
import 'package:libroam/model/messages.dart';
import 'package:librofm/librofm.dart';

/// Downloads books one at a time, during the jobs that Android gives time for.
///
/// The queue is in the database, so it outlives the app.
final class Downloads {
  Downloads(
    this._emit, {
    required this._database,
    required this._accounts,
    required this._dio,
    required this._folder,
    required this._freeSpace,
    required this._onChanged,
    required this._onDownloaded,
    required this._onRemoved,
  });

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;
  final Accounts _accounts;

  /// Never sends the access token, since the files are on another server.
  final Dio _dio;
  final Directory _folder;

  /// How many bytes are free, or null if that isn't known.
  final Future<int?> Function() _freeSpace;

  /// What to leave for the rest of the device, which gets into trouble without.
  static const _reserve = 200 * 1000 * 1000;

  /// Whether the UI shows the downloads.
  var _isOpen = false;

  /// Called with the ISBN of a book after its download changed.
  final void Function(String isbn) _onChanged;

  /// Called with a book, and the address of its cover, which is kept with it.
  final void Function(String isbn, String? coverUrl) _onDownloaded;
  final void Function(String coverUrl) _onRemoved;

  /// The book that is being downloaded.
  ({String isbn, int percent})? _current;

  /// Completes when the last job has ended.
  Future<void> _jobs = Future.value();
  int? _runningJob;
  int? _lastStoppedJob;

  /// Of the current book.
  var _cancelToken = CancelToken();

  int? percentOf(String isbn) =>
      _current?.isbn == isbn ? _current!.percent : null;

  /// Continues what was left when the app stopped.
  void start() {
    askForJob();
    unawaited(_cleanUp());
  }

  /// Makes the folder and the database agree, after the app was stopped between
  /// changing one and the other.
  Future<void> _cleanUp() async {
    try {
      if (!await _folder.exists()) return;
      final downloads = _database.readDownloads();
      final names = {
        for (final (:isbn, file: _, bytes: _) in downloads) _fileName(isbn),
      };
      await for (final file in _folder.list()) {
        if (file is! File) continue;
        final name = file.uri.pathSegments.last;
        final book = name.substring(0, max(0, name.lastIndexOf('.')));
        // It can have been asked for since.
        if (!names.contains(book) &&
            _database.readBook(Uri.decodeComponent(book))?.download == null) {
          _delete(file);
        }
      }
      for (final (:isbn, :file, :bytes) in downloads) {
        if (file == null) continue;
        final stat = await File('${_folder.path}/$file').stat();
        if (stat.type == FileSystemEntityType.notFound) {
          // It can have been removed and asked for again since.
          if (_database.readBook(isbn)?.download?.file != file) continue;
          _database.forgetDownload(isbn);
          _onChanged(isbn);
        } else if (bytes == null) {
          _database.writeBytes(isbn, stat.size);
        }
      }
      if (_isOpen) await open();
    } catch (error, stack) {
      report(error, stack);
    }
  }

  /// Sends what there is to manage, now and after every change.
  Future<void> open() async {
    _isOpen = true;
    final free = await _freeSpace();
    final downloads = _database.readDownloads();
    final used = downloads.fold(0, (sum, d) => sum + (d.bytes ?? 0));
    _emit(
      DownloadsLoaded(
        [
          for (final (:isbn, :bytes, file: _) in downloads)
            DownloadView(
              isbn: isbn,
              size: bytes == null ? null : formatSize(bytes),
            ),
        ],
        summary: [
          '${formatSize(used)} used',
          if (free != null) '${formatSize(free)} free',
        ].join(', '),
      ),
    );
  }

  void _update(String isbn) {
    _onChanged(isbn);
    if (_isOpen) unawaited(open());
  }

  /// Keeps what was downloaded so far, until there is a login again.
  void pause() {
    _database.pauseDownloads();
    _cancelToken.cancel();
  }

  void resume() {
    _database.continueDownloads();
    askForJob();
  }

  void add(String isbn) {
    _database.queueDownload(isbn, clock.now());
    if (!_accounts.isSignedIn) _database.pauseDownloads();
    _update(isbn);
    askForJob(isRequested: true);
  }

  /// Deletes the audio of a book, or stops downloading it.
  void remove(String isbn) {
    if (_current?.isbn == isbn) _cancelToken.cancel();
    final book = _database.readBook(isbn);
    // First, since that can make the space that the database needs.
    for (final file in [
      _partialFile(isbn),
      if (book?.download?.file case final name?) File('${_folder.path}/$name'),
    ]) {
      _delete(file);
    }
    _database.forgetDownload(isbn);
    if (book?.coverUrl case final url?) _onRemoved(url);
    _update(isbn);
  }

  /// Deletes everything, after the account was removed from the database.
  Future<void> clear() async {
    _cancelToken.cancel();
    await _jobs;
    if (await _folder.exists()) await _folder.delete(recursive: true);
  }

  /// Android refuses jobs while the app isn't on the screen, so this has to be called
  /// when it is.
  void askForJob({bool isRequested = false}) {
    // A running job downloads everything in the queue.
    if (_runningJob == null && _database.nextDownload() != null) {
      _emit(DownloadJobNeeded(isRequested: isRequested));
    }
  }

  void startJob(int jobId) => _jobs = _jobs.then((_) => _runJob(jobId));

  void stopJob(int jobId) {
    _lastStoppedJob = jobId;
    if (_runningJob == jobId) _cancelToken.cancel();
  }

  Future<void> _runJob(int jobId) async {
    // It can have been stopped while it waited for the one before.
    if (_lastStoppedJob case final stopped? when jobId <= stopped) return;
    _runningJob = jobId;
    var retry = false;
    try {
      while (!retry && _lastStoppedJob != jobId) {
        final isbn = _database.nextDownload();
        if (isbn == null) break;
        _cancelToken = CancelToken();
        retry = !await _download(isbn);
      }
    } catch (error, stack) {
      report(error, stack);
      retry = true;
    } finally {
      _runningJob = null;
      final isStopped = _lastStoppedJob == jobId;
      _emit(DownloadJobEnded(jobId, retry: retry || isStopped));
    }
  }

  /// Returns false if the book stays in the queue for another job.
  Future<bool> _download(String isbn) async {
    DownloadProblem? problem;
    var isDone = true;
    try {
      problem = await _tryDownload(isbn);
    } on FileDownloadException catch (error) {
      switch (error) {
        case ConnectionLost():
          isDone = false;
        case DownloadCancelled():
          // Whoever cancelled it has changed the queue, or stopped the job.
          break;
        case NotEnoughSpace():
          problem = DownloadProblem.noSpace;
        case LinkRefused() || UnexpectedAnswer():
          problem = DownloadProblem.failed;
      }
    } on LibroFmException catch (error) {
      switch (error) {
        case LibroFmNetworkException():
          isDone = false;
        case LibroFmCancelledException():
          break;
        default:
          problem = DownloadProblem.failed;
      }
    } on FileSystemException catch (error, stack) {
      report(error, stack);
      problem = DownloadProblem.failed;
      const noSpaceLeft = 28;
      if (error.osError?.errorCode == noSpaceLeft) {
        problem = DownloadProblem.noSpace;
        // The rest of the device needs the space too.
        _delete(_partialFile(isbn));
      }
    } catch (error, stack) {
      report(error, stack);
      problem = DownloadProblem.failed;
    }
    _current = null;
    if (problem != null) _database.failDownload(isbn, problem);
    _update(isbn);
    return isDone;
  }

  Future<DownloadProblem?> _tryDownload(String isbn) async {
    final book = _database.readBook(isbn)!;
    _setPercent(isbn, book.title, 0);

    final client = await _accounts.client();
    if (client == null) return DownloadProblem.signedOut;
    try {
      var manifest = await client.m4bManifest(isbn, cancelToken: _cancelToken);
      if (manifest == null) return DownloadProblem.noM4b;

      await _folder.create(recursive: true);
      final name = '${_fileName(isbn)}.m4b';
      final finished = File('${_folder.path}/$name');
      if (await finished.exists()) {
        // The app was stopped right before the database heard about it.
        final bytes = await finished.length();
        if (bytes == manifest.parts.single.sizeInBytes) {
          _finish(book, name, bytes, manifest);
          return null;
        }
        _delete(finished);
      }
      final download = FileDownload(
        _dio,
        file: _partialFile(isbn),
        validator: book.download?.validator,
        onValidator: (validator) => _database.writeValidator(isbn, validator),
        onProgress: (received, total) {
          if (total != null && total > 0) {
            _setPercent(isbn, book.title, received * 100 ~/ total);
          }
        },
        hasSpaceFor: (bytes) async {
          final free = await _freeSpace();
          return free == null || free - bytes > _reserve;
        },
      );
      try {
        await download.run(manifest.parts.single.url, _cancelToken);
      } on LinkRefused {
        // Links expire. A new one continues with the same file.
        manifest = await client.m4bManifest(isbn, cancelToken: _cancelToken);
        if (manifest == null) return DownloadProblem.noM4b;
        await download.run(manifest.parts.single.url, _cancelToken);
      }

      final file = await download.file.rename('${_folder.path}/$name');
      if (_cancelToken.isCancelled) {
        // Too late to stop, but it isn't wanted anymore.
        _delete(file);
        throw const DownloadCancelled();
      }
      _finish(book, name, await file.length(), manifest);
      return null;
    } on LibroFmUnauthorizedException {
      await _accounts.reject(client);
      return DownloadProblem.signedOut;
    }
  }

  void _finish(
    StoredBook book,
    String name,
    int bytes,
    DownloadManifest manifest,
  ) {
    _database.finishDownload(
      book.isbn,
      file: name,
      bytes: bytes,
      tracks: [
        for (final Track(:duration, :chapterTitle) in manifest.tracks)
          (duration: duration ?? Duration.zero, chapterTitle: chapterTitle),
      ],
    );
    _onDownloaded(book.isbn, book.coverUrl);
  }

  void _setPercent(String isbn, String title, int percent) {
    if (_current == (isbn: isbn, percent: percent)) return;
    _current = (isbn: isbn, percent: percent);
    _onChanged(isbn);
    _emit(DownloadJobProgress(title, percent));
  }

  static void _delete(File file) {
    try {
      file.deleteSync();
    } on PathNotFoundException {
      // It is gone already.
    } on FileSystemException catch (error, stack) {
      report(error, stack);
    }
  }

  File _partialFile(String isbn) =>
      File('${_folder.path}/${_fileName(isbn)}.part');

  /// ISBNs come from the server, so they can't be trusted to be file names.
  static String _fileName(String isbn) => Uri.encodeComponent(isbn);
}

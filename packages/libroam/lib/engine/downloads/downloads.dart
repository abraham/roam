import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/downloads/file_download.dart';
import 'package:libroam/engine/report.dart';
import 'package:libroam/model/download_state.dart';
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

  /// Called with the ISBN of a book after its download changed.
  final void Function(String isbn) _onChanged;

  /// Called with the address of the cover of a book, which is kept with it.
  final void Function(String coverUrl) _onDownloaded;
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
  void start() => _askForJob();

  /// Keeps what was downloaded so far, until there is a login again.
  void pause() {
    _database.pauseDownloads();
    _cancelToken.cancel();
  }

  void resume() {
    _database.continueDownloads();
    _askForJob();
  }

  void add(String isbn) {
    _database.queueDownload(isbn, DateTime.now());
    if (!_accounts.isSignedIn) _database.pauseDownloads();
    _onChanged(isbn);
    _askForJob();
  }

  /// Deletes the audio of a book, or stops downloading it.
  void remove(String isbn) {
    if (_current?.isbn == isbn) _cancelToken.cancel();
    final book = _database.readBook(isbn);
    _database.forgetDownload(isbn);
    for (final file in [
      _partialFile(isbn),
      if (book?.download?.file case final name?) File('${_folder.path}/$name'),
    ]) {
      _delete(file);
    }
    if (book?.coverUrl case final url?) _onRemoved(url);
    _onChanged(isbn);
  }

  /// Deletes everything, after the account was removed from the database.
  Future<void> clear() async {
    _cancelToken.cancel();
    await _jobs;
    if (await _folder.exists()) await _folder.delete(recursive: true);
  }

  void _askForJob() {
    // A running job downloads everything in the queue.
    if (_runningJob == null && _database.nextDownload() != null) {
      _emit(const DownloadJobNeeded());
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
    _onChanged(isbn);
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
      );
      try {
        await download.run(manifest.parts.single.url, _cancelToken);
      } on LinkRefused {
        // Links expire. A new one continues with the same file.
        manifest = await client.m4bManifest(isbn, cancelToken: _cancelToken);
        if (manifest == null) return DownloadProblem.noM4b;
        await download.run(manifest.parts.single.url, _cancelToken);
      }

      final name = '${_fileName(isbn)}.m4b';
      final file = await download.file.rename('${_folder.path}/$name');
      if (_cancelToken.isCancelled) {
        // Too late to stop, but it isn't wanted anymore.
        _delete(file);
        throw const DownloadCancelled();
      }
      _database.finishDownload(
        isbn,
        file: name,
        tracks: [
          for (final Track(:duration, :chapterTitle) in manifest.tracks)
            (duration: duration ?? Duration.zero, chapterTitle: chapterTitle),
        ],
      );
      if (book.coverUrl case final url?) _onDownloaded(url);
      return null;
    } on LibroFmUnauthorizedException {
      await _accounts.reject(client);
      return DownloadProblem.signedOut;
    }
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

import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:libroam/engine/accounts/accounts.dart';
import 'package:libroam/engine/database/database.dart';
import 'package:libroam/engine/downloads/downloads.dart';
import 'package:libroam/engine/library/library.dart';
import 'package:libroam/engine/progress/progress.dart';
import 'package:libroam/model/messages.dart';

/// Passes each command to the domain that handles it.
final class Engine {
  /// Keeps audio in [folder]. Uses [dio] for Libro.fm, and [fileDio] for files on
  /// other servers.
  Engine(
    void Function(EngineEvent) emit, {
    required AppDatabase database,
    required TokenStore tokens,
    required Dio dio,
    required Dio fileDio,
    required Directory folder,
  }) {
    _accounts = Accounts(
      emit,
      database: database,
      tokens: tokens,
      dio: dio,
      onSignedIn: () {
        _downloads.continueSignedIn();
        _library.resend();
        unawaited(_library.refresh());
      },
    );
    _downloads = Downloads(
      emit,
      database: database,
      accounts: _accounts,
      dio: fileDio,
      folder: folder,
      onChanged: (isbn) => _library.update(isbn),
    );
    _library = Library(
      emit,
      database: database,
      accounts: _accounts,
      percentOf: _downloads.percentOf,
    );
    _progress = Progress(
      emit,
      database: database,
      folder: folder,
      onChanged: _library.update,
    );
  }

  late final Accounts _accounts;
  late final Library _library;
  late final Downloads _downloads;
  late final Progress _progress;

  void start() {
    _accounts.start();
    unawaited(_library.refresh());
    _downloads.start();
  }

  void handle(Command command) {
    switch (command) {
      case OpenLibrary(:final viewId):
        _library.open(viewId);
      case RefreshLibrary():
        unawaited(_library.refresh());
      case SignIn(:final email, :final password):
        unawaited(_accounts.signIn(email, password));
      case DownloadBook(:final isbn):
        _downloads.add(isbn);
      case DownloadJobStarted(:final jobId):
        _downloads.startJob(jobId);
      case DownloadJobStopped(:final jobId):
        _downloads.stopJob(jobId);
      case PlayBook(:final isbn):
        _progress.play(isbn);
      case SavePosition():
        _progress.save(command);
    }
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:roam/engine/artwork/cover_color.dart';
import 'package:roam/engine/database/database.dart';
import 'package:roam/engine/report.dart';
import 'package:roam/model/messages.dart';

/// Downloads covers to files, says where they are, and finds their colors.
///
/// Covers of downloaded books are kept with the books. The others are a cache with
/// a limit: once it is full, the ones that were used the longest ago are deleted.
/// The date of a file is when it was last used, so this also works after a
/// restart.
final class Artwork {
  Artwork(
    this._emit, {
    required this._database,
    required this._dio,
    required this._cache,
    required this._kept,
    required this._onColor,
    this._maxBytes = 200 << 20,
  });

  static const _atOnce = 8;
  static const _maxWaiting = 60;
  static const _partial = '.partial';

  final void Function(EngineEvent) _emit;
  final AppDatabase _database;

  /// Never sends the access token, since covers are on another server.
  final Dio _dio;

  /// Android can delete these files too.
  final Directory _cache;
  final Directory _kept;

  /// Called with the ISBN of a book after the color of its cover was found.
  final void Function(String isbn) _onColor;
  final int _maxBytes;

  /// The most urgent is last.
  final _waiting = <String>[];
  final _loading = <String>{};
  var _cancelToken = CancelToken();

  /// Completes when the last color was found. One at a time is enough, and
  /// leaves the rest of the phone alone.
  Future<void> _colors = Future.value();

  /// The size of each cached file by its path, from the one that was used the
  /// longest ago to the latest. Until [open] is done, only has the ones used
  /// since.
  var _sizes = <String, int>{};
  var _bytes = 0;
  var _isOpen = false;

  /// Finds the files from earlier. Covers can be asked for before that.
  Future<void> open() async {
    final earlier = <(String, FileStat)>[];
    if (await _cache.exists()) {
      await for (final file in _cache.list()) {
        if (file is! File) continue;
        if (file.path.endsWith(_partial)) {
          // Left over from a download that was cut off, unless it just started.
          if (!_isLoading(file.path)) _delete(file.path);
          continue;
        }
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.file) {
          earlier.add((file.path, stat));
        }
      }
    }
    earlier.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    final used = _sizes;
    _sizes = {
      for (final (path, stat) in earlier)
        if (!used.containsKey(path)) path: stat.size,
      ...used,
    };
    _bytes = _sizes.values.fold(0, (sum, size) => sum + size);
    _isOpen = true;
    _trim();
  }

  void want(WantCovers command) {
    for (final url in command.used) {
      _use(_cachePath(url));
    }
    for (final url in command.urls.reversed) {
      if (_loading.contains(url)) continue;
      if (_find(url) case final path?) {
        _emit(CoverReady(url, path));
        // Finding the color can have been interrupted.
        _findColor(url);
        continue;
      }
      _waiting
        ..remove(url)
        ..add(url);
    }
    // These scrolled past long ago. Their rows ask again if they come back.
    if (_waiting.length > _maxWaiting) {
      _waiting.removeRange(0, _waiting.length - _maxWaiting);
    }
    _startNext();
  }

  /// Where a cover is, if it is there.
  String? pathOf(String url) => _find(url);

  /// Keeps the cover of a book that was just downloaded, for as long as the book.
  void keep(String url) {
    final path = _cachePath(url);
    if (!_use(path)) return want(WantCovers([url]));
    _move(path, _keptPath(url));
    _bytes -= _sizes.remove(path)!;
    // The one that is shown was moved.
    if (_find(url) case final path?) _emit(CoverReady(url, path));
  }

  /// Turns the cover of a book that isn't downloaded anymore into a cached one.
  void release(String url) {
    if (!File(_keptPath(url)).existsSync()) return;
    _move(_keptPath(url), _cachePath(url));
    if (_find(url) case final path?) _emit(CoverReady(url, path));
    _trim();
  }

  /// Deletes all covers.
  Future<void> clear() async {
    _waiting.clear();
    _cancelToken.cancel();
    _cancelToken = CancelToken();
    _sizes.clear();
    _bytes = 0;
    for (final folder in [_cache, _kept]) {
      if (await folder.exists()) await folder.delete(recursive: true);
    }
  }

  String? _find(String url) {
    final kept = _keptPath(url);
    if (File(kept).existsSync()) return kept;
    final cached = _cachePath(url);
    return _use(cached) ? cached : null;
  }

  /// Makes a cached file the last one to be deleted. Returns false if it isn't
  /// there, which can also be because Android made space.
  bool _use(String path) {
    final known = _sizes.remove(path);
    try {
      final file = File(path)..setLastModifiedSync(clock.now());
      final size = known ?? file.lengthSync();
      _sizes[path] = size;
      if (known == null) _bytes += size;
      return true;
    } on FileSystemException {
      _bytes -= known ?? 0;
      return false;
    }
  }

  void _trim() {
    if (!_isOpen) return;
    // The last one was just asked for, however large it is.
    while (_bytes > _maxBytes && _sizes.length > 1) {
      final path = _sizes.keys.first;
      _bytes -= _sizes.remove(path)!;
      _delete(path);
    }
  }

  void _startNext() {
    while (_loading.length < _atOnce && _waiting.isNotEmpty) {
      unawaited(_download(_waiting.removeLast()));
    }
  }

  Future<void> _download(String url) async {
    _loading.add(url);
    final partial = '${_cachePath(url)}$_partial';
    try {
      await _dio.download(url, partial, cancelToken: _cancelToken);
      final isKept = _database.isDownloadedCover(url);
      _move(partial, isKept ? _keptPath(url) : _cachePath(url));
      if (_find(url) case final path?) {
        _emit(CoverReady(url, path));
        _findColor(url);
      }
      _trim();
    } on DioException catch (error) {
      // The row asks again the next time it is built.
      if (!CancelToken.isCancel(error)) _emit(CoverFailed(url));
    } on IOException {
      // The same, such as when the disk is full.
      _emit(CoverFailed(url));
    } finally {
      _loading.remove(url);
      _startNext();
    }
  }

  void _findColor(String url) {
    if (_database.hasColor(url)) return;
    _colors = _colors.then((_) async {
      try {
        if (_database.hasColor(url)) return;
        // Not where it was before, since it can have been moved.
        final path = _find(url);
        if (path == null) return;
        // Books that the listener doesn't have need none.
        if (_database.readIsbnsOf(url).isEmpty) return;
        final color = await _colorInWorker(await File(path).readAsBytes());
        // The account can have been removed since.
        final isbns = _database.readIsbnsOf(url);
        if (isbns.isEmpty) return;
        _database.writeColor(url, color);
        isbns.forEach(_onColor);
      } on PathNotFoundException {
        // It was deleted. The color is found when it is downloaded again.
      } catch (error, stack) {
        report(error, stack);
      }
    });
  }

  /// Decoding would hold up the engine. A static method, so nothing else is sent
  /// to the worker.
  static Future<int> _colorInWorker(Uint8List bytes) =>
      Isolate.run(() => coverColor(bytes));

  bool _isLoading(String partial) =>
      _loading.any((url) => partial == '${_cachePath(url)}$_partial');

  static void _move(String from, String to) {
    try {
      Directory(File(to).parent.path).createSync(recursive: true);
      File(from).renameSync(to);
    } on FileSystemException catch (error, stack) {
      report(error, stack);
    }
  }

  static void _delete(String path) {
    try {
      File(path).deleteSync();
    } on FileSystemException {
      // It is gone already.
    }
  }

  String _cachePath(String url) => '${_cache.path}/${_name(url)}';
  String _keptPath(String url) => '${_kept.path}/${_name(url)}';

  static String _name(String url) => '${sha1.convert(utf8.encode(url))}';
}

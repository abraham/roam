import 'dart:io';

import 'package:dio/dio.dart';

/// Why a file wasn't downloaded completely. What arrived is kept.
sealed class FileDownloadException implements Exception {
  const FileDownloadException();
}

/// The connection failed, or ended too early.
final class ConnectionLost extends FileDownloadException {
  const ConnectionLost();
}

final class DownloadCancelled extends FileDownloadException {
  const DownloadCancelled();
}

/// The server doesn't accept the link, most likely because it is too old.
final class LinkRefused extends FileDownloadException {
  const LinkRefused();
}

final class UnexpectedAnswer extends FileDownloadException {
  const UnexpectedAnswer(this.statusCode);

  final int statusCode;
}

/// The file wouldn't fit on the device.
final class NotEnoughSpace extends FileDownloadException {
  const NotEnoughSpace();
}

/// Downloads a file, and continues a partial one if the server still has the
/// same.
///
/// Streams it to disk, so its size doesn't matter.
final class FileDownload {
  FileDownload(
    this._dio, {
    required this.file,
    required this.validator,
    required this.onValidator,
    required this.onProgress,
    required this.hasSpaceFor,
  });

  final Dio _dio;
  final File file;

  /// Of what is in [file] so far. Without it, there is no way to continue.
  String? validator;

  /// Has to save the new [validator], before anything is written to [file].
  final void Function(String?) onValidator;
  final void Function(int received, int? total) onProgress;

  /// Asked before anything is written.
  final Future<bool> Function(int bytes) hasSpaceFor;

  Future<void> run(Uri url, CancelToken cancelToken) async {
    final length = await file.exists() ? await file.length() : 0;
    final canContinue = length > 0 && validator != null;
    try {
      if (canContinue) {
        final isDone = await _run(url, cancelToken, from: length);
        if (isDone) return;
      }
      await _run(url, cancelToken, from: 0);
    } on DioException catch (e) {
      // The link is in the DioException, and mustn't get into logs.
      throw e.type == DioExceptionType.cancel
          ? const DownloadCancelled()
          : const ConnectionLost();
    } on HttpException {
      throw const ConnectionLost();
    } on SocketException {
      throw const ConnectionLost();
    }
  }

  /// Returns false if it has to start over.
  Future<bool> _run(
    Uri url,
    CancelToken cancelToken, {
    required int from,
  }) async {
    final response = await _dio.getUri<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        validateStatus: (_) => true,
        headers: {
          // Ranges are of the bytes that are sent, so they can't be compressed.
          HttpHeaders.acceptEncodingHeader: 'identity',
          if (from > 0) ...{
            HttpHeaders.rangeHeader: 'bytes=$from-',
            HttpHeaders.ifRangeHeader: validator,
          },
        },
      ),
    );
    final headers = response.headers;
    final int start;
    final int? total;
    switch (response.statusCode) {
      case HttpStatus.ok:
        start = 0;
        total = int.tryParse(
          headers.value(HttpHeaders.contentLengthHeader) ?? '',
        );
        validator = _validatorOf(headers);
        onValidator(validator);
      case HttpStatus.partialContent when from > 0:
        final range = RegExp(r'^bytes (\d+)-\d+/(\d+)$')
            .firstMatch(headers.value(HttpHeaders.contentRangeHeader) ?? '');
        if (range == null || int.parse(range[1]!) != from) {
          await _discard(response);
          return false;
        }
        start = from;
        total = int.parse(range[2]!);
      case HttpStatus.requestedRangeNotSatisfiable when from > 0:
        await _discard(response);
        return false;
      case HttpStatus.unauthorized ||
          HttpStatus.forbidden ||
          HttpStatus.notFound ||
          HttpStatus.gone:
        await _discard(response);
        throw const LinkRefused();
      case final status:
        await _discard(response);
        throw UnexpectedAnswer(status ?? 0);
    }

    if (total != null && !await hasSpaceFor(total - start)) {
      await _discard(response);
      throw const NotEnoughSpace();
    }

    var received = start;
    final output = await file.open(
      mode: start == 0 ? FileMode.writeOnly : FileMode.writeOnlyAppend,
    );
    try {
      onProgress(received, total);
      await for (final bytes in response.data!.stream) {
        // The stream only ends after everything that arrived already.
        if (cancelToken.isCancelled) throw const DownloadCancelled();
        await output.writeFrom(bytes);
        received += bytes.length;
        onProgress(received, total);
      }
      await output.flush();
    } finally {
      await output.close();
    }
    // Not every way of losing the connection is an error.
    if (total != null && received != total) throw const ConnectionLost();
    return true;
  }

  static Future<void> _discard(Response<ResponseBody> response) async =>
      response.data?.stream.listen((_) {}, onError: (_) {}).cancel();

  /// Weak ones don't promise that every byte is the same.
  static String? _validatorOf(Headers headers) {
    final etag = headers.value(HttpHeaders.etagHeader);
    if (etag != null && !etag.startsWith('W/')) return etag;
    return headers.value(HttpHeaders.lastModifiedHeader);
  }
}

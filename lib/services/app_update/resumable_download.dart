import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mangayomi/utils/error_toast.dart';

/// Backwards-compatible alias kept for existing Android APK download callers
/// and tests.
typedef ApkDownload = ResumableFileDownload;

/// Downloads an update file into [file] as it arrives, through `<file>.part`
/// beside it, so nothing but a complete file ever takes its name.
///
/// Resumes interrupted downloads when the server honours `Range` requests, or
/// restarts cleanly when it does not.
class ResumableFileDownload {
  ResumableFileDownload({
    required this.client,
    required this.url,
    required this.file,
  });

  final http.Client client;
  final Uri url;
  final File file;

  File get part => File('${file.path}.part');

  StreamSubscription<List<int>>? _subscription;
  Completer<bool>? _done;
  bool _cancelled = false;

  /// Completes with `true` once [file] is whole, and `false` when [cancel]
  /// stopped it. Throws an [HttpException] when the server refuses the
  /// request, a [FileSystemException] when the part cannot be written, and
  /// whatever the connection threw when it drops (the part is kept for retry).
  Future<bool> run(void Function(int received, int total) onProgress) async {
    await file.parent.create(recursive: true);
    var offset = await part.exists() ? await part.length() : 0;
    final request = http.Request('GET', url);
    if (offset > 0) request.headers[HttpHeaders.rangeHeader] = 'bytes=$offset-';
    final response = await client.send(request);
    if (_cancelled) {
      await response.stream.listen(null).cancel();
      await _deletePart();
      return false;
    }
    final resumed =
        offset > 0 &&
        response.statusCode == HttpStatus.partialContent &&
        _rangeStart(response.headers[HttpHeaders.contentRangeHeader]) == offset;
    if (!resumed) {
      if (response.statusCode != HttpStatus.ok) {
        // A part this server will not continue is no use to the next run
        // either: that one starts again.
        if (offset > 0) await _deletePart();
        await response.stream.listen(null).cancel();
        // The body of an error page is not an update package.
        throw HttpException('HTTP ${response.statusCode}', uri: url);
      }
      offset = 0;
    }
    final length = response.contentLength;
    final total = length != null && length > 0 ? offset + length : 0;
    var received = offset;
    onProgress(received, total);

    final sink = part.openWrite(
      mode: resumed ? FileMode.writeOnlyAppend : FileMode.writeOnly,
    );
    final done = _done = Completer<bool>();
    bool complete;
    try {
      _subscription = response.stream.listen(
        (chunk) {
          sink.add(chunk);
          received += chunk.length;
          onProgress(received, total);
        },
        onError: (Object e, StackTrace stackTrace) {
          if (!done.isCompleted) done.completeError(e, stackTrace);
        },
        onDone: () {
          if (!done.isCompleted) done.complete(true);
        },
        cancelOnError: true,
      );
      complete = await done.future;
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (!complete) {
      await _deletePart();
      return false;
    }
    final written = await part.length();
    if (total > 0 && written != total) {
      // More than the server announced is not this asset; less is continued.
      if (written > total) await _deletePart();
      throw http.ClientException('Received $written of $total bytes', url);
    }
    await part.rename(file.path);
    return true;
  }

  /// Stops the download and drops what it got.
  Future<void> cancel() async {
    _cancelled = true;
    await _subscription?.cancel();
    final done = _done;
    if (done != null && !done.isCompleted) done.complete(false);
  }

  Future<void> _deletePart() async {
    try {
      if (await part.exists()) await part.delete();
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'resumable_download');
    }
  }

  /// Where a `Content-Range: bytes <start>-<end>/<size>` answer starts.
  static int? _rangeStart(String? contentRange) {
    final match = RegExp(r'^bytes (\d+)-').firstMatch(contentRange ?? '');
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  /// Checks whether an already-downloaded [file] matches the server's
  /// `Content-Length` (or [expectedSize] fallback when offline). Deletes
  /// corrupted/partial files so the caller can download cleanly.
  static Future<bool> reuseExistingFile({
    required http.Client client,
    required Uri url,
    required File file,
    int expectedSize = 0,
  }) async {
    if (!await file.exists()) return false;
    final localSize = await file.length();
    if (localSize <= 0) {
      try {
        await file.delete();
      } catch (_) {}
      return false;
    }
    var valid = false;
    try {
      final headResponse = await client.head(url);
      final contentLength = int.tryParse(
        headResponse.headers['content-length'] ?? '',
      );
      if (contentLength != null && contentLength > 0) {
        valid = localSize == contentLength;
      } else if (expectedSize > 0) {
        valid = localSize == expectedSize;
      } else {
        valid = true;
      }
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'resumable_download');
      valid = expectedSize <= 0 || localSize == expectedSize;
    }

    if (valid) return true;
    try {
      await file.delete();
    } catch (error, stackTrace) {
      recordError(error, stack: stackTrace, source: 'resumable_download');
    }
    return false;
  }
}

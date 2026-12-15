import 'dart:convert';
import 'dart:developer';
import 'dart:io';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/http/rhttp/src/model/settings.dart';
import 'package:mangayomi/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi/services/download_manager/download_retry.dart';
import 'package:mangayomi/services/download_manager/m3u8/models/download.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:path/path.dart' as path;

/// The file [track] is kept in, inside an episode's subtitles folder. The
/// label comes from the site: a `/` in it made a folder the player never
/// looks in, or with `..` a file outside the downloads, and a `:` is no name
/// on Windows.
String subtitleFileName(Track track) =>
    '${'${track.label}'.replaceForbiddenCharacters('_')}.srt';

/// Map to allow cancellation of downloads
final isolateChapsSendPorts = <String?, dynamic>{};

class MDownloader {
  List<PageUrl> pageUrls;
  final int concurrentDownloads;
  final Chapter chapter;
  final List<Track>? subtitles;
  final String? subDownloadDir;

  static var httpClient = MClient.httpClient(
    settings: const ClientSettings(
      throwOnStatusCode: false,
      tlsSettings: TlsSettings(verifyCertificates: false),
    ),
  );

  MDownloader({
    required this.chapter,
    required this.pageUrls,
    required this.subtitles,
    required this.subDownloadDir,
    this.concurrentDownloads = 1,
  });

  void _log(String message) {
    if (kDebugMode) {
      log('[MDownloader] $message');
    }
  }

  /// Initialize the Isolate pool (call once at app startup)
  /// poolSize = 6 workers allows 6 chapters to download in parallel
  static Future<void> initializeIsolatePool({int poolSize = 6}) async {
    DownloadIsolatePool.configure(poolSize: poolSize);
    await DownloadIsolatePool.instance.initialize();
  }

  void close() {
    // Cancel the task in the pool
    DownloadIsolatePool.instance.cancelTask('${chapter.id}');
    isolateChapsSendPorts.remove('${chapter.id}');
  }

  static Future<T> _withRetryStatic<T>(
    Future<T> Function() operation,
    int maxRetries,
  ) async {
    int attempts = 0;
    while (true) {
      try {
        attempts++;
        return await operation().timeout(const Duration(seconds: 30));
      } catch (e) {
        if (attempts >= maxRetries) {
          throw MDownloaderException(
            'Operation failed after $maxRetries attempts',
            e,
          );
        }
        // Not at once: a server that refused was refused again a moment
        // later.
        await Future.delayed(retryDelay(attempts));
      }
    }
  }

  Future<void> download(void Function(DownloadProgress) onProgress) async {
    try {
      await _downloadFilesWithProgress(pageUrls, onProgress);

      // Download subtitles (on the main isolate, no need for pool)
      for (var element in subtitles ?? <Track>[]) {
        final subtitleFile = File(
          path.join('${subDownloadDir}_subtitles', subtitleFileName(element)),
        );
        if (subtitleFile.existsSync()) {
          _log('Subtitle file already exists: ${element.label}');
          continue;
        }
        _log('Downloading subtitle file: ${element.label}');
        final file = element.file;
        if (file == null || file.trim().isEmpty) {
          _log('Warning: No subtitle file: ${element.label}');
          continue;
        }
        // The video is complete by now: a subtitle that cannot be had is a
        // warning, not a failed download. And it is written only once it is
        // in hand, so that a later attempt does not find an empty one and
        // skip it. As in M3u8Downloader, text that is no link is the
        // subtitle itself.
        try {
          final List<int> bytes;
          if (file.startsWith('http')) {
            final response = await _withRetryStatic(
              () => httpClient.get(Uri.parse(file)),
              3,
            );
            if (response.statusCode != 200) {
              _log(
                'Warning: Failed to download subtitle file: ${element.label}',
              );
              continue;
            }
            bytes = response.bodyBytes;
          } else {
            bytes = utf8.encode(file);
          }
          subtitleFile.parent.createSync(recursive: true);
          await subtitleFile.writeAsBytes(bytes, flush: true);
          _log('Subtitle file downloaded: ${element.label}');
        } catch (e) {
          _log('Warning: Failed to save subtitle file ${element.label}: $e');
          try {
            if (subtitleFile.existsSync()) subtitleFile.deleteSync();
          } catch (_) {}
        }
      }
    } catch (e) {
      throw MDownloaderException('Download failed', e);
    } finally {
      close();
    }
  }

  Future<void> _downloadFilesWithProgress(
    List<PageUrl> pageUrls,
    void Function(DownloadProgress) onProgress,
  ) async {
    final completer = Completer<void>();
    final taskId = '${chapter.id}';

    // Mark as active for compatibility with cancelDownloads()
    isolateChapsSendPorts[taskId] = true;

    await DownloadIsolatePool.instance.submitFileDownload(
      taskId: taskId,
      pageUrls: pageUrls,
      concurrentDownloads: concurrentDownloads,
      itemType: chapter.manga.value!.itemType,
      onProgress: (progress) {
        onProgress(progress);
      },
      onComplete: () {
        onProgress(
          DownloadProgress(
            1,
            1,
            chapter.manga.value!.itemType,
            isCompleted: true,
          ),
        );
        if (!completer.isCompleted) {
          completer.complete();
        }
      },
      onError: (error) {
        if (!completer.isCompleted) {
          completer.completeError(error);
        }
      },
    );

    return completer.future;
  }
}

class MDownloaderException implements Exception {
  final String message;
  final dynamic originalError;

  MDownloaderException(this.message, [this.originalError]);

  @override
  String toString() =>
      'MDownloaderException: $message${originalError != null ? ' ($originalError)' : ''}';
}

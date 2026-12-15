import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/mihon/service.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/services/http/image_load_failures.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/utils.dart';

/// Recovers library covers stored as loopback extension-server proxy URLs
/// (`http://127.0.0.1:<port>/image/<token>`) when their disk cache file is
/// missing and the server that issued the token has since restarted.
///
/// The extension server holds poster proxy tokens in memory on an ephemeral
/// port. Once cached on disk in `cacheimagecover`, a cover survives restarts;
/// if it was never cached (for example after a background library update or
/// backup restore) or the OS purged caches, re-fetching `getDetails` on the
/// running extension server re-registers the token and lets us cache the
/// cover permanently.
class LoopbackCoverRecovery {
  LoopbackCoverRecovery._();

  static const _maxTracked = 2000;
  static const _maxConcurrency = 2;

  /// Maps normalized loopback URL (`http://127.0.0.1/image/<token>`) -> mangaId.
  static final LinkedHashMap<String, int> _mangaIdByNormalizedUrl =
      LinkedHashMap<String, int>();

  static final Set<int> _attempted = <int>{};
  static final Queue<int> _queued = Queue<int>();
  static final Set<int> _queuedSet = <int>{};
  static int _activeWorkers = 0;
  static bool _listeningToPhase = false;

  /// Injectable recovery function for unit tests.
  @visibleForTesting
  static Future<void> Function(int mangaId)? recoverOverride;

  /// Injectable server-ready check for unit tests.
  @visibleForTesting
  static bool Function()? isServerReadyOverride;

  /// Records that [mangaId]'s cover is the loopback proxy [url], so a load
  /// failure on that URL knows which entry to recover.
  static void track(int? mangaId, String? url) {
    if (mangaId == null || url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !isLoopbackProxyUrl(uri)) return;
    final key = CustomExtendedNetworkImageProvider.normalizeCacheUrl(url);
    _mangaIdByNormalizedUrl.remove(key);
    _mangaIdByNormalizedUrl[key] = mangaId;
    while (_mangaIdByNormalizedUrl.length > _maxTracked) {
      _mangaIdByNormalizedUrl.remove(_mangaIdByNormalizedUrl.keys.first);
    }
  }

  /// Called when loading a loopback proxy [url] failed (cache miss plus dead
  /// port or HTTP 404). Enqueues the tracked manga for one best-effort
  /// recovery attempt in this session.
  static void onLoopbackLoadFailed(String url) {
    final key = CustomExtendedNetworkImageProvider.normalizeCacheUrl(url);
    final mangaId = _mangaIdByNormalizedUrl[key];
    if (mangaId == null) return;
    if (_attempted.contains(mangaId) || !_queuedSet.add(mangaId)) return;
    _queued.addLast(mangaId);
    _scheduleDrain();
  }

  /// Pre-caches a freshly issued loopback cover [url] into `cacheimagecover`
  /// while its token is live on the running extension server.
  static void precacheCoverIfLoopback(
    String? url, {
    Map<String, String>? headers,
  }) {
    if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !isLoopbackProxyUrl(uri)) return;
    unawaited(
      CustomExtendedNetworkImageProvider(
        url,
        headers: headers,
        cache: true,
        cacheMaxAge: null,
        retries: 1,
        timeLimit: const Duration(seconds: 20),
      ).getNetworkImageData().catchError((Object _) => null),
    );
  }

  static bool _isServerReady() {
    if (isServerReadyOverride != null) return isServerReadyOverride!();
    if (!isDesktop) return true;
    return MExtensionServerPlatform.phase.value == ExtensionServerPhase.running;
  }

  static void _scheduleDrain() {
    if (!_isServerReady()) {
      if (isDesktop && !_listeningToPhase) {
        _listeningToPhase = true;
        MExtensionServerPlatform.phase.addListener(_onPhaseChanged);
      }
      return;
    }
    while (_activeWorkers < _maxConcurrency && _queued.isNotEmpty) {
      final mangaId = _queued.removeFirst();
      _queuedSet.remove(mangaId);
      if (!_attempted.add(mangaId)) continue;
      _activeWorkers++;
      unawaited(
        _runRecovery(mangaId).whenComplete(() {
          _activeWorkers--;
          _scheduleDrain();
        }),
      );
    }
  }

  static void _onPhaseChanged() {
    if (_isServerReady()) {
      MExtensionServerPlatform.phase.removeListener(_onPhaseChanged);
      _listeningToPhase = false;
      _scheduleDrain();
    }
  }

  static Future<void> _runRecovery(int mangaId) async {
    try {
      if (recoverOverride != null) {
        await recoverOverride!(mangaId);
        return;
      }
      await _recoverManga(mangaId);
    } catch (e, st) {
      AppLogger.log(
        'LoopbackCoverRecovery: failed for manga $mangaId: $e\n$st',
        logLevel: LogLevel.warning,
      );
    }
  }

  static Future<void> _recoverManga(int mangaId) async {
    if (Isar.instanceNames.isEmpty) return;
    final manga = mangaRepository.findById(mangaId);
    if (manga == null ||
        manga.customCoverImage != null ||
        manga.customCoverFromTracker != null) {
      return;
    }
    final oldUrl = manga.imageUrl;
    final oldUri = oldUrl == null ? null : Uri.tryParse(oldUrl);
    if (oldUrl == null || oldUri == null || !isLoopbackProxyUrl(oldUri)) return;

    final link = manga.link;
    final sourceName = manga.source;
    final lang = manga.lang;
    if (link == null ||
        link.isEmpty ||
        sourceName == null ||
        lang == null) {
      return;
    }

    final source = getSource(
      lang,
      sourceName,
      manga.sourceId,
      installedOnly: true,
    );
    if (source == null ||
        source.sourceCodeLanguage != SourceCodeLanguage.mihon) {
      return;
    }

    final proxyServer =
        settingsRepository.currentIfReady?.androidProxyServer?.trim() ?? '';
    if (proxyServer.isEmpty) return;

    final service = MihonExtensionService(source, proxyServer);
    try {
      final freshUrl = await service.fetchThumbnailUrl(link);
      if (freshUrl == null || freshUrl.isEmpty) return;

      final bytes = await CustomExtendedNetworkImageProvider(
        freshUrl,
        headers: service.getHeaders(),
        cache: true,
        cacheMaxAge: null,
        retries: 1,
        timeLimit: const Duration(seconds: 20),
      ).getNetworkImageData();
      if (bytes == null || bytes.isEmpty) return;

      CustomExtendedNetworkImageProvider.clearFailureMemo(oldUrl);
      CustomExtendedNetworkImageProvider.clearFailureMemo(freshUrl);
      track(mangaId, freshUrl);

      if (freshUrl != oldUrl) {
        await mangaRepository.writeTransactionAsync(() async {
          final current = await mangaRepository.findByIdAsync(mangaId);
          if (current == null || current.imageUrl != oldUrl) return;
          // Leave updatedAt untouched so a local loopback-port refresh does
          // not override synced library state from another device.
          current.imageUrl = freshUrl;
          await mangaRepository.putAsync(current);
        });
      }
    } finally {
      service.dispose();
    }
  }

  @visibleForTesting
  static void resetForTest() {
    if (_listeningToPhase) {
      MExtensionServerPlatform.phase.removeListener(_onPhaseChanged);
      _listeningToPhase = false;
    }
    _mangaIdByNormalizedUrl.clear();
    _attempted.clear();
    _queued.clear();
    _queuedSet.clear();
    _activeWorkers = 0;
    recoverOverride = null;
    isServerReadyOverride = null;
  }
}

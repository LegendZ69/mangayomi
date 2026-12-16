import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/db.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_font_loader.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_page_renderer.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Materializes `.khr` project pages into a per-page epoch-cached directory so they
/// open directly in Mangayomi's native [MangaReaderView] with full native reader
/// modes, zoom, shortcuts, crop borders, bookmarks, and reading progress.
///
/// Performance guarantees:
/// - Untranslated/uncleaned pages extract their original image bytes with zero re-encode.
/// - Translated/cleaned pages are cached per `(documentId, pageId, epoch, fontsHash)`
///   so reopening is instant and editing 1 page in Koharu only re-renders that 1 page.
class KoharuNativeReaderService {
  const KoharuNativeReaderService({
    this.native = const KoharuNativeBridge(),
    this.renderer = const KoharuPageRenderer(),
  });

  final KoharuNativeBridge native;
  final KoharuPageRenderer renderer;

  static const String koharuSourceName = 'koharu';

  /// Bumped whenever text layout / scene extraction changes so stale cached
  /// PNGs in `mangayomi_koharu_pages` are automatically re-rendered.
  static const String rendererCacheVersion = 'v3';

  Future<Directory> _projectCacheDir(String documentId) async {
    final temp = await getTemporaryDirectory();
    final safeDocId = documentId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return Directory(p.join(temp.path, 'mangayomi_koharu_pages', safeDocId));
  }

  static Future<String> _fontsKey(List<String> fonts) async {
    final joined = fonts
        .map((f) => f.trim())
        .where((f) => f.isNotEmpty)
        .join(',');
    final fontFilesSig = await KoharuFontLoader.cachedFontFilesSignature(fonts);
    final payload = '$rendererCacheVersion|$joined|$fontFilesSig';
    var hash = 0x811c9dc5;
    for (final unit in payload.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return '${rendererCacheVersion}_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  static String _cachedPageFileName(
    KoharuPageOverview page,
    String fontsKey,
    String ext,
  ) {
    final idx = page.index.toString().padLeft(4, '0');
    final safeId = page.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '${idx}_${safeId}_e${page.epoch}_$fontsKey$ext';
  }

  static bool _canUseRawBlob(KoharuPageOverview page) {
    return !page.hasInpainting &&
        !page.hasTranslation &&
        page.sourceBlobPath != null &&
        File(page.sourceBlobPath!).existsSync();
  }

  /// Counts how many pages in [project] are not yet cached and need rendering.
  /// Lets the UI skip showing a loading modal when everything is already cached.
  Future<int> countUncachedPages(
    KoharuProjectInfo project,
    List<String> fallbackFonts,
  ) async {
    if (project.pages.isEmpty) return 0;
    final cacheDir = await _projectCacheDir(project.documentId);
    final fontsKey = await _fontsKey(fallbackFonts);
    final exists = await cacheDir.exists();
    var uncached = 0;

    for (final page in project.pages) {
      if (_canUseRawBlob(page)) continue;
      if (!exists) {
        uncached++;
        continue;
      }
      final pngFile = File(
        p.join(cacheDir.path, _cachedPageFileName(page, fontsKey, '.png')),
      );
      if (await pngFile.exists()) continue;
      final jpgFile = File(
        p.join(cacheDir.path, _cachedPageFileName(page, fontsKey, '.jpg')),
      );
      if (await jpgFile.exists()) continue;
      final webpFile = File(
        p.join(cacheDir.path, _cachedPageFileName(page, fontsKey, '.webp')),
      );
      if (await webpFile.exists()) continue;
      uncached++;
    }
    return uncached;
  }

  /// Ensures every page of the `.khr` project at [projectPath] is materialized as an on-disk
  /// image path in reading order, reusing epoch-cached files whenever unchanged.
  Future<List<String>> materializeProjectPages({
    required String projectPath,
    required List<String> fallbackFonts,
    void Function(int done, int total)? onProgress,
  }) async {
    final project = await native.inspectProject(projectPath);
    if (project.pages.isEmpty) return const [];

    final cacheDir = await _projectCacheDir(project.documentId);
    await cacheDir.create(recursive: true);
    final fontsKey = await _fontsKey(fallbackFonts);
    final total = project.pages.length;
    final paths = <String>[];

    for (var i = 0; i < total; i++) {
      final page = project.pages[i];
      if (_canUseRawBlob(page)) {
        paths.add(page.sourceBlobPath!);
        onProgress?.call(i + 1, total);
        continue;
      }

      // Check existing cache hit for this exact (pageId, epoch, fontsKey).
      String? hitPath;
      for (final ext in const ['.png', '.jpg', '.webp']) {
        final candidate = File(
          p.join(cacheDir.path, _cachedPageFileName(page, fontsKey, ext)),
        );
        if (await candidate.exists() && await candidate.length() > 0) {
          hitPath = candidate.path;
          break;
        }
      }
      if (hitPath != null) {
        paths.add(hitPath);
        onProgress?.call(i + 1, total);
        continue;
      }

      // Cache miss: composite raster overlays + flatten translated text layers.
      final scene = await native.getPageScene(project.path, i);
      final rasterBytes = await native.compositePageRaster(
        project.path,
        i,
        includeOverlays: true,
      );
      final hasVisibleTranslatedText = scene.textLayers.any(
        (t) => t.visible && t.opacity > 0 && t.hasTranslation,
      );

      final pageBytes = hasVisibleTranslatedText
          ? await renderer.flattenPageToPngBytes(
              baseRasterBytes: rasterBytes,
              scene: scene,
              fallbackFonts: fallbackFonts,
            )
          : rasterBytes;

      final ext = hasVisibleTranslatedText
          ? '.png'
          : detectImageExtension(pageBytes);
      final outPath = p.join(
        cacheDir.path,
        _cachedPageFileName(page, fontsKey, ext),
      );

      final tmp = File('$outPath.tmp');
      await tmp.writeAsBytes(pageBytes, flush: true);
      await tmp.rename(outPath);

      // Remove stale older epoch files for this same pageId to keep cache lean.
      await _cleanupStalePageCache(cacheDir, page.id, keepFileName: p.basename(outPath));

      paths.add(outPath);
      onProgress?.call(i + 1, total);
    }

    return paths;
  }

  Future<void> _cleanupStalePageCache(
    Directory cacheDir,
    String pageId, {
    required String keepFileName,
  }) async {
    final safeId = pageId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    try {
      await for (final entity in cacheDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name != keepFileName && name.contains('_${safeId}_e')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Creates or reuses a hidden (`favorite: false`, `source: 'koharu'`) Isar
  /// [Manga] + [Chapter] pointing to [project.path] so Mangayomi's real native
  /// [MangaReaderView] can open it with persistent reading progress & reader settings
  /// without cluttering the user's Library tabs.
  Future<Chapter> ensureReaderChapter(
    KoharuProjectInfo project, {
    int? initialPageIndex,
    Manga? linkedManga,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    List<int>? coverBytes;
    if (project.coverBlobPath != null) {
      try {
        final f = File(project.coverBlobPath!);
        if (await f.exists()) {
          coverBytes = await f.readAsBytes();
        }
      } catch (_) {}
    }

    return dbWriteQueue.run(() {
      return isar.writeTxnSync(() {
        var manga = mangaRepository.findBySourceLinkAndItemType(
          koharuSourceName,
          project.path,
          ItemType.manga,
        );
        if (manga == null) {
          manga = Manga(
            source: koharuSourceName,
            author: linkedManga?.author ?? '',
            artist: linkedManga?.artist ?? '',
            genre: linkedManga?.genre ?? const [],
            imageUrl: '',
            lang: linkedManga?.lang ?? 'en',
            link: project.path,
            name: project.name,
            status: linkedManga?.status ?? Status.ongoing,
            description: linkedManga?.description ?? '',
            isLocalArchive: true,
            favorite: false,
            itemType: ItemType.manga,
            sourceId: null,
            customCoverImage: coverBytes,
            dateAdded: now,
            updatedAt: now,
          );
          manga.id = isar.mangas.putSync(manga);
        } else {
          var dirty = false;
          if (manga.name != project.name) {
            manga.name = project.name;
            dirty = true;
          }
          if (manga.customCoverImage == null && coverBytes != null) {
            manga.customCoverImage = coverBytes;
            dirty = true;
          }
          if (dirty) {
            manga.updatedAt = now;
            isar.mangas.putSync(manga);
          }
        }

        manga.chapters.loadSync();
        Chapter? chapter = manga.chapters.firstOrNull;
        final koharuPageOneBased = project.lastPageId != null
            ? project.lastViewedPageIndex + 1
            : 1;
        if (chapter == null) {
          final seedPage = initialPageIndex != null
              ? initialPageIndex + 1
              : koharuPageOneBased;
          chapter = Chapter(
            mangaId: manga.id,
            name: project.name,
            url: project.path,
            archivePath: project.path,
            lastPageRead: '$seedPage',
            updatedAt: now,
          )..manga.value = manga;
          chapter.id = isar.chapters.putSync(chapter);
          chapter.manga.saveSync();
        } else {
          var dirty = false;
          if (chapter.archivePath != project.path) {
            chapter.archivePath = project.path;
            dirty = true;
          }
          if (chapter.name != project.name) {
            chapter.name = project.name;
            dirty = true;
          }
          if (initialPageIndex != null) {
            chapter.lastPageRead = '${initialPageIndex + 1}';
            if (initialPageIndex + 1 < project.pageCount &&
                (chapter.isRead ?? false)) {
              chapter.isRead = false;
            }
            dirty = true;
          } else if (project.lastPageId != null &&
              (project.lastPagesModifiedMs ?? 0) > (chapter.updatedAt ?? 0)) {
            chapter.lastPageRead = '$koharuPageOneBased';
            if (koharuPageOneBased < project.pageCount &&
                (chapter.isRead ?? false)) {
              chapter.isRead = false;
            }
            dirty = true;
          }
          if (dirty) {
            chapter.updatedAt = now;
            chapter.manga.value = manga;
            isar.chapters.putSync(chapter);
            chapter.manga.saveSync();
          }
        }
        return chapter;
      });
    });
  }
}

final koharuNativeReaderServiceProvider = Provider<KoharuNativeReaderService>(
  (ref) => KoharuNativeReaderService(
    native: ref.watch(koharuNativeBridgeProvider),
  ),
);

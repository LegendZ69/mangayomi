import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/modules/library/widgets/library_dialogs.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/koharu/koharu_matcher.dart';
import 'package:mangayomi/services/koharu/koharu_metadata_reader.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_native_reader_service.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/koharu_sync_service.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:path/path.dart' as p;

/// Whether [manga] represents a real Mangayomi local-source entry (excluding
/// hidden `source == 'koharu'` reader backing records).
bool isMangayomiLocalEntry(Manga manga) {
  if (manga.source == KoharuNativeReaderService.koharuSourceName) {
    return false;
  }
  if (manga.isLocalArchive ?? false) return true;
  if (manga.source == 'local') return true;
  final link = manga.link ?? '';
  return link.contains('Mangayomi/local') || link.contains(r'Mangayomi\local');
}

/// Navigates to Browse -> Local Source, optionally pre-filtered to [initialQuery].
void openLocalSourceScreen(
  BuildContext context, {
  ItemType itemType = ItemType.manga,
  String? initialQuery,
}) {
  context.push('/localSource', extra: (itemType, initialQuery?.trim()));
}

/// Returns all local-source [Manga] entries in [allMangas] that correspond to
/// [target] (used to surface local-source chapters inside online manga details
/// and to jump between online/offline library items and Local Source).
List<Manga> matchLocalMangasForManga(
  Manga target,
  List<Manga> allMangas,
  KoharuSettings settings,
  KoharuMatcher matcher,
) {
  final targetName = (target.name ?? '').trim();
  if (targetName.isEmpty) return const [];

  final targetExplicit = settings.mangaProjectLinks[koharuMangaKey(target)];
  final targetGalleryId = KoharuMatcher.extractGalleryId(targetName);
  final targetNorm = KoharuMatcher.normalizeTitle(_stripTranslated(targetName));
  final targetFold = _fold(targetName);
  final targetCleanFold = _fold(_stripTranslated(targetName));

  final matches = <Manga>[];
  final seenIds = <int>{};

  for (final candidate in allMangas) {
    if (candidate.id != null && candidate.id == target.id) continue;
    if (candidate.itemType != target.itemType) continue;
    if (!isMangayomiLocalEntry(candidate)) continue;

    var matched = false;
    final candExplicit = settings.mangaProjectLinks[koharuMangaKey(candidate)];
    if (targetExplicit != null &&
        targetExplicit.isNotEmpty &&
        candExplicit != null &&
        _fold(candExplicit) == _fold(targetExplicit)) {
      matched = true;
    }

    final candName = (candidate.name ?? '').trim();
    if (!matched && candName.isNotEmpty) {
      final candClean = _stripTranslated(candName);
      if (_fold(candName) == targetFold ||
          _fold(candClean) == targetCleanFold) {
        matched = true;
      } else if (targetGalleryId != null &&
          KoharuMatcher.extractGalleryId(candName) == targetGalleryId) {
        matched = true;
      } else if (targetNorm.length >= 3) {
        final candNorm = KoharuMatcher.normalizeTitle(candClean);
        if (candNorm == targetNorm) {
          matched = true;
        } else {
          final shorter = targetNorm.length < candNorm.length
              ? targetNorm
              : candNorm;
          final longer = targetNorm.length < candNorm.length
              ? candNorm
              : targetNorm;
          if (shorter.length >= 18 && longer.startsWith(shorter)) {
            matched = true;
          }
        }
      }
    }

    if (matched && (candidate.id == null || seenIds.add(candidate.id!))) {
      matches.add(candidate);
    }
  }

  return matches;
}

/// Finds all local-source [Manga] entries matching a Koharu project [projectName].
List<Manga> matchLocalMangasForProjectName(
  String projectName,
  List<Manga> allMangas,
  KoharuSettings settings,
  KoharuMatcher matcher,
) {
  final synthetic = KoharuProjectInfo(
    name: projectName,
    path: '$projectName.khr',
    documentId: '',
    revision: 0,
    pageOrderEpoch: 0,
    pageCount: 0,
    detectedPageCount: 0,
    ocrPageCount: 0,
    inpaintedPageCount: 0,
    translatedPageCount: 0,
    totalTextBlocks: 0,
    translatedTextBlocks: 0,
    lastModifiedMs: 0,
    isOpenInKoharu: false,
  );
  final localOnly = allMangas.where(isMangayomiLocalEntry).toList();
  return matcher.matchMangasForProject(synthetic, localOnly, settings);
}

enum LocalLinkedChapterKind { localArchive, koharuProject }

/// A local-source or Koharu chapter surfaced directly inside an online manga's
/// chapter list, carrying real persisted Isar read state whenever available.
class LocalLinkedChapter {
  const LocalLinkedChapter({
    required this.kind,
    required this.title,
    required this.badgeLabel,
    this.chapter,
    this.sourceManga,
    this.koharuProject,
    this.isRead = false,
    this.isBookmarked = false,
    this.lastPageRead = '1',
    this.updatedAt,
  });

  final LocalLinkedChapterKind kind;
  final String title;
  final String badgeLabel;
  final Chapter? chapter;
  final Manga? sourceManga;
  final KoharuProjectInfo? koharuProject;
  final bool isRead;
  final bool isBookmarked;
  final String lastPageRead;
  final int? updatedAt;

  String get uniqueKey {
    if (kind == LocalLinkedChapterKind.koharuProject) {
      return 'koharu:${koharuProject?.path ?? title}';
    }
    return 'local:${chapter?.id ?? chapter?.archivePath ?? title}';
  }
}

/// Builds the list of local-source and Koharu chapters to display inside an
/// online manga's chapter list.
List<LocalLinkedChapter> collectLinkedLocalChapters({
  required Manga onlineManga,
  required List<Manga> allMangas,
  required List<KoharuProjectInfo> koharuProjects,
  required KoharuSettings settings,
  required KoharuMatcher matcher,
}) {
  if (isMangayomiLocalEntry(onlineManga) ||
      onlineManga.source == KoharuNativeReaderService.koharuSourceName) {
    return const [];
  }

  final out = <LocalLinkedChapter>[];
  final matchedLocals = matchLocalMangasForManga(
    onlineManga,
    allMangas,
    settings,
    matcher,
  );

  // 1. Chapters from matching local-source manga (with full persistent Isar read state).
  for (final localManga in matchedLocals) {
    final localChapters = localManga.id != null
        ? chapterRepository.getAllByMangaId(localManga.id)
        : localManga.chapters.toList();
    for (final chap in localChapters) {
      chap.manga.value ??= localManga;
      final chapName = (chap.name ?? '').trim();
      final displayTitle = chapName.isNotEmpty
          ? chapName
          : (localManga.name ?? 'Local Chapter');
      out.add(
        LocalLinkedChapter(
          kind: LocalLinkedChapterKind.localArchive,
          title: displayTitle,
          badgeLabel: 'Local',
          chapter: chap,
          sourceManga: localManga,
          isRead: chap.isRead ?? false,
          isBookmarked: chap.isBookmarked ?? false,
          lastPageRead: chap.lastPageRead ?? '1',
          updatedAt: chap.updatedAt,
        ),
      );
    }
  }

  // 2. Matched Koharu `.khr` projects (manga-level + chapter-level), backed by
  //    their persistent hidden `source == 'koharu'` Isar Chapter when present.
  if (settings.enabled && koharuProjects.isNotEmpty) {
    final seenProjectPaths = <String>{};

    void addKoharuProject(KoharuProjectInfo proj, {String? subtitleLabel}) {
      final normPath = p.normalize(proj.path);
      if (!seenProjectPaths.add(normPath)) return;

      final readerManga = mangaRepository.findBySourceLinkAndItemType(
        KoharuNativeReaderService.koharuSourceName,
        proj.path,
        ItemType.manga,
      );
      Chapter? readerChap;
      if (readerManga?.id != null) {
        readerChap = chapterRepository.getAllByMangaId(readerManga!.id).firstOrNull;
        readerChap?.manga.value ??= readerManga;
      }

      final koharuPage = proj.lastPageId != null
          ? proj.lastViewedPageIndex + 1
          : 1;
      String lastPage = readerChap?.lastPageRead ?? '$koharuPage';
      if (readerChap != null &&
          proj.lastPageId != null &&
          (proj.lastPagesModifiedMs ?? 0) > (readerChap.updatedAt ?? 0)) {
        lastPage = '$koharuPage';
      }

      final badge = proj.hasAnyTranslation
          ? 'Koharu · ${proj.translationPercent}%'
          : 'Koharu';
      out.add(
        LocalLinkedChapter(
          kind: LocalLinkedChapterKind.koharuProject,
          title: subtitleLabel ?? proj.name,
          badgeLabel: badge,
          chapter: readerChap,
          sourceManga: readerManga,
          koharuProject: proj,
          isRead: readerChap?.isRead ?? false,
          isBookmarked: readerChap?.isBookmarked ?? false,
          lastPageRead: lastPage,
          updatedAt: readerChap?.updatedAt ?? proj.lastModifiedMs,
        ),
      );
    }

    final seriesProject = matcher.matchProjectForManga(
      onlineManga,
      koharuProjects,
      settings,
    );
    if (seriesProject != null) {
      addKoharuProject(seriesProject);
    }

    for (final chap in onlineManga.chapters) {
      final chapProject = matcher.matchProjectForChapter(
        onlineManga,
        chap,
        koharuProjects,
        settings,
      );
      if (chapProject != null) {
        addKoharuProject(chapProject, subtitleLabel: chap.name ?? chapProject.name);
      }
    }
  }

  return out;
}

class KoharuDeleteResult {
  const KoharuDeleteResult({
    this.deletedKoharuProject = false,
    this.deletedLocalCount = 0,
    this.koharuWasLocked = false,
    this.error,
  });

  final bool deletedKoharuProject;
  final int deletedLocalCount;
  final bool koharuWasLocked;
  final String? error;
}

/// Deletes a Koharu `.khr` project (and its SQLite sidecars, `last-pages.json`
/// record, manual links, and hidden `source == 'koharu'` reader entry).
/// When [alsoDeleteLocalSource] is true, also deletes any matching Mangayomi
/// local-source entries and their files on disk.
Future<KoharuDeleteResult> deleteKoharuProjectAndLocalSource({
  required WidgetRef ref,
  required KoharuProjectInfo project,
  required KoharuSettings settings,
  bool alsoDeleteLocalSource = true,
}) async {
  // Re-probe lock state right before deleting to avoid corrupting an active session.
  var isLocked = project.isOpenInKoharu;
  try {
    final probes = await ref
        .read(koharuNativeBridgeProvider)
        .probeProjectLocks(p.dirname(project.path));
    final norm = p.normalize(project.path);
    for (final probe in probes) {
      if (p.normalize(probe.path) == norm) {
        isLocked = probe.isOpenInKoharu;
        break;
      }
    }
  } catch (_) {}

  if (isLocked) {
    return const KoharuDeleteResult(
      koharuWasLocked: true,
      error:
          'This project is currently open in Better Koharu. Close it in Koharu before deleting.',
    );
  }

  var deletedKoharu = false;
  try {
    final type = await FileSystemEntity.type(project.path);
    if (type == FileSystemEntityType.file) {
      await File(project.path).delete();
      deletedKoharu = true;
      for (final suffix in const ['-wal', '-shm']) {
        final sidecar = File('${project.path}$suffix');
        if (await sidecar.exists()) {
          try {
            await sidecar.delete();
          } catch (_) {}
        }
      }
    } else if (type == FileSystemEntityType.directory) {
      await Directory(project.path).delete(recursive: true);
      deletedKoharu = true;
    }
  } catch (e) {
    return KoharuDeleteResult(error: 'Failed to delete Koharu project: $e');
  }

  // Clean up Koharu's last-pages.json tracker.
  await const KoharuMetadataReader().removeLastPage(
    settings.resolvedAppSupportDirectory,
    project.path,
  );

  // Clean up hidden `source == 'koharu'` reader entry in Isar.
  try {
    final readerManga = mangaRepository.findBySourceLinkAndItemType(
      KoharuNativeReaderService.koharuSourceName,
      project.path,
      ItemType.manga,
    );
    if (readerManga != null) {
      await mangaRepository.removeFromLibrary(readerManga);
    }
  } catch (_) {}

  // Clean up manual links pointing to this project.
  await _removeProjectLinks(ref, project.name);

  var deletedLocals = 0;
  if (alsoDeleteLocalSource) {
    deletedLocals = await deleteLocalSourceForProjectName(
      ref: ref,
      projectName: project.name,
      settings: settings,
    );
  }

  await ref.read(koharuProjectsProvider.notifier).refresh();
  return KoharuDeleteResult(
    deletedKoharuProject: deletedKoharu,
    deletedLocalCount: deletedLocals,
  );
}

/// Deletes matching Mangayomi local-source Isar entries and on-disk files/folders
/// for a deleted Koharu project [projectName].
Future<int> deleteLocalSourceForProjectName({
  WidgetRef? ref,
  required String projectName,
  required KoharuSettings settings,
}) async {
  var removed = 0;
  final matcher = const KoharuMatcher();

  // 1. Delete matching Isar local-source Manga entries and their physical files.
  try {
    final allMangas = mangaRepository.getAll();
    final matchedLocals = matchLocalMangasForProjectName(
      projectName,
      allMangas,
      settings,
      matcher,
    );
    for (final localManga in matchedLocals) {
      localManga.chapters.loadSync();
      final mangaDir = await deleteImport(localManga, '');
      await mangaRepository.removeFromLibrary(localManga);
      if (mangaDir.isNotEmpty) {
        deleteDirectoryIfEmptyOrOsJunk(Directory(mangaDir));
      }
      removed++;
    }
    if (matchedLocals.isNotEmpty) {
      await sweepImportedCopies();
    }
  } catch (_) {}

  // 2. Also remove any matching CBZ/ZIP/folder directly inside Mangayomi's
  //    configured local folders & Koharu output root (even if not scanned yet).
  final dirsToCheck = <String>{};
  try {
    final localFolders = await getAllLocalFolders();
    for (final folder in localFolders) {
      final path = folder.path?.trim();
      if (path != null && path.isNotEmpty) dirsToCheck.add(p.normalize(path));
    }
  } catch (_) {}
  try {
    final outRoot = await const KoharuSyncService().resolveOutputRoot(settings);
    dirsToCheck.add(p.normalize(outRoot.directory.path));
  } catch (_) {}

  final targetClean = _stripTranslated(projectName);
  final targetFold = _fold(targetClean);
  final targetRawFold = _fold(projectName);
  final targetNorm = KoharuMatcher.normalizeTitle(targetClean);
  final targetGalleryId = KoharuMatcher.extractGalleryId(projectName);

  for (final dirPath in dirsToCheck) {
    final dir = Directory(dirPath);
    if (!await dir.exists()) continue;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        final base = p.basename(entity.path);
        if (base.startsWith('.')) continue;
        final stem = entity is File ? p.basenameWithoutExtension(base) : base;
        final stemClean = _stripTranslated(stem);
        final stemFold = _fold(stemClean);
        final stemRawFold = _fold(stem);
        final stemNorm = KoharuMatcher.normalizeTitle(stemClean);
        final matches =
            stemRawFold == targetRawFold ||
            (targetFold.isNotEmpty && stemFold == targetFold) ||
            (targetNorm.length >= 3 && stemNorm == targetNorm) ||
            (targetGalleryId != null &&
                KoharuMatcher.extractGalleryId(stem) == targetGalleryId);
        if (!matches) continue;
        try {
          if (entity is Directory) {
            await entity.delete(recursive: true);
          } else if (entity is File) {
            await entity.delete();
          }
          removed++;
        } catch (_) {}
      }
    } catch (_) {}
  }

  // Also clean up any hidden `source == 'koharu'` reader entry for this project name.
  try {
    final allMangas = mangaRepository.getAll();
    for (final m in allMangas) {
      if (m.source == KoharuNativeReaderService.koharuSourceName &&
          _fold(m.name ?? '') == targetFold) {
        await mangaRepository.removeFromLibrary(m);
      }
    }
  } catch (_) {}

  if (ref != null) {
    await _removeProjectLinks(ref, projectName);
  }
  return removed;
}

/// Deletes the matching Koharu `.khr` project when a Mangayomi local-source
/// [manga] is deleted on disk. Returns the delete result (including whether the
/// Koharu project was locked/open).
Future<KoharuDeleteResult> deleteMatchingKoharuProjectForLocalManga({
  required ProviderContainer container,
  required Manga manga,
}) async {
  if (!isMangayomiLocalEntry(manga)) {
    return const KoharuDeleteResult();
  }
  final settings = await container.read(koharuSettingsProvider.future);
  if (!settings.enabled) return const KoharuDeleteResult();

  final projects =
      container.read(koharuProjectsProvider).asData?.value ??
      await container
          .read(koharuProjectsProvider.future)
          .catchError((_) => const <KoharuProjectInfo>[]);
  final matcher = container.read(koharuMatcherProvider);
  final matched = matcher.matchProjectForManga(manga, projects, settings);
  if (matched == null) return const KoharuDeleteResult();

  // Check live lock state before removing.
  var isLocked = matched.isOpenInKoharu;
  try {
    final probes = await container
        .read(koharuNativeBridgeProvider)
        .probeProjectLocks(p.dirname(matched.path));
    final norm = p.normalize(matched.path);
    for (final probe in probes) {
      if (p.normalize(probe.path) == norm) {
        isLocked = probe.isOpenInKoharu;
        break;
      }
    }
  } catch (_) {}

  if (isLocked) {
    return const KoharuDeleteResult(
      koharuWasLocked: true,
      error: 'Matched Koharu project is currently open in Better Koharu.',
    );
  }

  var deleted = false;
  try {
    final type = await FileSystemEntity.type(matched.path);
    if (type == FileSystemEntityType.file) {
      await File(matched.path).delete();
      deleted = true;
      for (final suffix in const ['-wal', '-shm']) {
        final sidecar = File('${matched.path}$suffix');
        if (await sidecar.exists()) {
          try {
            await sidecar.delete();
          } catch (_) {}
        }
      }
    } else if (type == FileSystemEntityType.directory) {
      await Directory(matched.path).delete(recursive: true);
      deleted = true;
    }
  } catch (e) {
    return KoharuDeleteResult(error: '$e');
  }

  await const KoharuMetadataReader().removeLastPage(
    settings.resolvedAppSupportDirectory,
    matched.path,
  );

  // Remove hidden `source == 'koharu'` reader entry too.
  try {
    final readerManga = mangaRepository.findBySourceLinkAndItemType(
      KoharuNativeReaderService.koharuSourceName,
      matched.path,
      ItemType.manga,
    );
    if (readerManga != null) {
      await mangaRepository.removeFromLibrary(readerManga);
    }
  } catch (_) {}

  // Remove manual links pointing to this project.
  try {
    final targetFold = _fold(matched.name);
    await container.read(koharuSettingsProvider.notifier).updateSettings((s) {
      final nextMangaLinks = Map<String, String>.from(s.mangaProjectLinks)
        ..removeWhere((_, v) => _fold(v) == targetFold);
      final nextChapLinks = Map<String, String>.from(s.chapterProjectLinks)
        ..removeWhere((_, v) => _fold(v) == targetFold);
      return s.copyWith(
        mangaProjectLinks: Map.unmodifiable(nextMangaLinks),
        chapterProjectLinks: Map.unmodifiable(nextChapLinks),
      );
    });
  } catch (_) {}

  try {
    await container.read(koharuProjectsProvider.notifier).refresh();
  } catch (_) {}

  return KoharuDeleteResult(deletedKoharuProject: deleted);
}

Future<void> _removeProjectLinks(WidgetRef ref, String projectName) async {
  try {
    final targetFold = _fold(projectName);
    await ref.read(koharuSettingsProvider.notifier).updateSettings((s) {
      final nextMangaLinks = Map<String, String>.from(s.mangaProjectLinks)
        ..removeWhere((_, v) => _fold(v) == targetFold);
      final nextChapLinks = Map<String, String>.from(s.chapterProjectLinks)
        ..removeWhere((_, v) => _fold(v) == targetFold);
      return s.copyWith(
        mangaProjectLinks: Map.unmodifiable(nextMangaLinks),
        chapterProjectLinks: Map.unmodifiable(nextChapLinks),
      );
    });
  } catch (_) {}
}

String _stripTranslated(String title) {
  return title
      .replaceAll(
        RegExp(
          r'\s*[\(\[](koharu|translated|en)[\)\]]\s*$',
          caseSensitive: false,
        ),
        '',
      )
      .trim();
}

String _fold(String s) {
  return s
      .replaceAll(RegExp(r'[\u0300-\u036f\u3099\u309a\u200b\u200c\u200d\ufeff]'), '')
      .toLowerCase()
      .trim();
}

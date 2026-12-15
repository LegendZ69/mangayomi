import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/file_scanner.dart';
import 'package:mangayomi/modules/library/widgets/local_scan_report_sheet.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_matcher.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_page_renderer.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:path/path.dart' as p;

class KoharuSyncResult {
  const KoharuSyncResult({
    required this.outputPath,
    required this.seriesName,
    required this.pageCount,
    required this.asCbz,
    required this.registeredFolderName,
  });

  final String outputPath;
  final String seriesName;
  final int pageCount;
  final bool asCbz;
  final String registeredFolderName;
}

class KoharuWatchedImportResult {
  const KoharuWatchedImportResult({
    required this.importedCount,
    required this.skippedCount,
    required this.importedNames,
  });

  final int importedCount;
  final int skippedCount;
  final List<String> importedNames;
}

/// Handles exporting/flattening `.khr` projects into Mangayomi's configured
/// translated local folder (and importing Koharu's external CBZ/image exports),
/// registering the local folder in Mangayomi settings, and triggering a local library scan.
class KoharuSyncService {
  const KoharuSyncService({
    this.native = const KoharuNativeBridge(),
    this.renderer = const KoharuPageRenderer(),
  });

  final KoharuNativeBridge native;
  final KoharuPageRenderer renderer;

  /// Resolves the target local folder root according to [KoharuSettings.outputDestination].
  Future<({String folderName, Directory directory})> resolveOutputRoot(
    KoharuSettings settings,
  ) async {
    final defaultBase = await StorageProvider().getDefaultDirectory();
    final fallbackBase =
        defaultBase?.path ??
        p.join(
          Platform.environment['HOME'] ?? '',
          'Documents',
          'Mangayomi',
        );

    switch (settings.outputDestination) {
      case KoharuOutputDestination.defaultLocalLibrary:
        final localDir = await getLocalLibrary();
        return (
          folderName: 'local',
          directory: localDir ?? Directory(p.join(fallbackBase, 'local')),
        );
      case KoharuOutputDestination.customFolder:
        final custom = settings.customOutputDirectory.trim();
        if (custom.isNotEmpty) {
          final folderName = settings.dedicatedFolderName.trim().isNotEmpty
              ? settings.dedicatedFolderName.trim()
              : p.basename(custom);
          return (folderName: folderName, directory: Directory(custom));
        }
        // Fall through to dedicated default if custom path is empty.
        return (
          folderName: settings.dedicatedFolderName.trim().isNotEmpty
              ? settings.dedicatedFolderName.trim()
              : 'Koharu Translated',
          directory: Directory(p.join(fallbackBase, 'koharu_translated')),
        );
      case KoharuOutputDestination.dedicatedLocalFolder:
        final name = settings.dedicatedFolderName.trim().isNotEmpty
            ? settings.dedicatedFolderName.trim()
            : 'Koharu Translated';
        return (
          folderName: name,
          directory: Directory(p.join(fallbackBase, 'koharu_translated')),
        );
    }
  }

  /// Ensures the resolved translated output folder is registered in Mangayomi's
  /// `LocalFoldersState` so Mangayomi's local library scanner indexes it automatically.
  Future<({String folderName, Directory directory})> ensureOutputLocalFolderRegistered(
    WidgetRef ref,
    KoharuSettings settings,
  ) async {
    final target = await resolveOutputRoot(settings);
    if (!await target.directory.exists()) {
      await target.directory.create(recursive: true);
    }

    if (settings.outputDestination ==
        KoharuOutputDestination.defaultLocalLibrary) {
      return target;
    }

    final existing = ref.read(localFoldersStateProvider);
    final normalizedTarget = p.normalize(target.directory.path);
    final alreadyRegistered = existing.any(
      (f) => f.path != null && p.normalize(f.path!) == normalizedTarget,
    );
    if (!alreadyRegistered) {
      final updated = [
        ...existing,
        LocalFolder(name: target.folderName, path: target.directory.path),
      ];
      ref.read(localFoldersStateProvider.notifier).set(updated);
    }
    return target;
  }

  /// Flattens every page of [project] (cleaned raster + Koharu text overlays) into
  /// either a `.cbz` or an image folder inside Mangayomi's configured translated local
  /// directory, writes optional metadata from [linkedManga], and scans the local library.
  Future<KoharuSyncResult> syncProjectToLocalLibrary({
    required WidgetRef ref,
    required KoharuProjectInfo project,
    required KoharuSettings settings,
    Manga? linkedManga,
    String? chapterNameOverride,
    void Function(int completed, int total)? onProgress,
  }) async {
    final target = await ensureOutputLocalFolderRegistered(ref, settings);
    final appConfig = await ref.read(koharuAppConfigProvider.future);

    final seriesName = KoharuMatcher.sanitizeKoharuProjectName(
      linkedManga?.name?.trim().isNotEmpty == true
          ? linkedManga!.name!.trim()
          : project.name,
    );
    final chapterTitle = KoharuMatcher.sanitizeKoharuProjectName(
      chapterNameOverride?.trim().isNotEmpty == true
          ? chapterNameOverride!.trim()
          : project.name,
    );

    final seriesDir = Directory(p.join(target.directory.path, seriesName));
    await seriesDir.create(recursive: true);

    final total = project.pageCount;
    if (total == 0) {
      throw StateError('Project "${project.name}" has no pages to sync.');
    }

    final widthDigits = total.toString().length.clamp(4, 6);
    final renderedPages = <({String fileName, List<int> bytes})>[];

    for (var i = 0; i < total; i++) {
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
              fallbackFonts: appConfig.fontFamilies,
            )
          : rasterBytes;

      final ext = hasVisibleTranslatedText
          ? '.png'
          : detectImageExtension(pageBytes);
      final cleanLabel = KoharuMatcher.sanitizeKoharuProjectName(
        p.basenameWithoutExtension(scene.label),
      );
      final idxStr = (i + 1).toString().padLeft(widthDigits, '0');
      final fileName =
          '${idxStr}_${cleanLabel.isEmpty ? "page" : cleanLabel}$ext';
      renderedPages.add((fileName: fileName, bytes: pageBytes));
      onProgress?.call(i + 1, total);
    }

    String outputPath;
    if (settings.exportAsCbz) {
      final archive = Archive();
      for (final page in renderedPages) {
        // Store uncompressed — PNG/JPEG/WebP are already compressed, matching Koharu's own CBZ export.
        archive.addFile(
          ArchiveFile.noCompress(page.fileName, page.bytes.length, page.bytes),
        );
      }
      final encoded = ZipEncoder().encode(archive);
      final cbzPath = p.join(seriesDir.path, '$chapterTitle.cbz');
      final tmpFile = File('$cbzPath.tmp');
      await tmpFile.writeAsBytes(encoded, flush: true);
      await tmpFile.rename(cbzPath);
      outputPath = cbzPath;
    } else {
      final chapterDir = Directory(p.join(seriesDir.path, chapterTitle));
      if (await chapterDir.exists()) {
        await chapterDir.delete(recursive: true);
      }
      await chapterDir.create(recursive: true);
      for (final page in renderedPages) {
        final outFile = File(p.join(chapterDir.path, page.fileName));
        await outFile.writeAsBytes(page.bytes, flush: true);
      }
      outputPath = chapterDir.path;
    }

    // Write cover & metadata when linked to an existing Mangayomi manga and none exist yet.
    if (linkedManga != null) {
      await _writeLocalMetadataIfMissing(seriesDir, linkedManga);
    }

    // Trigger Mangayomi's local library scan so the new/updated entry appears immediately.
    await runLocalScanWithReport(ref, quiet: true);

    return KoharuSyncResult(
      outputPath: outputPath,
      seriesName: seriesName,
      pageCount: renderedPages.length,
      asCbz: settings.exportAsCbz,
      registeredFolderName: target.folderName,
    );
  }

  /// Imports CBZ/ZIP archives or image folders exported from Better Koharu GCP
  /// (e.g. from `watchedExportDirectory` or a user-selected directory/file)
  /// into Mangayomi's configured translated local folder and refreshes the local library.
  Future<KoharuWatchedImportResult> importExportsFromPath({
    required WidgetRef ref,
    required String sourcePath,
    required KoharuSettings settings,
  }) async {
    final target = await ensureOutputLocalFolderRegistered(ref, settings);
    final importedNames = <String>[];
    var skipped = 0;

    final type = await FileSystemEntity.type(sourcePath);
    if (type == FileSystemEntityType.file) {
      final imported = await _copyArchiveIntoOutput(
        File(sourcePath),
        target.directory,
      );
      if (imported != null) {
        importedNames.add(imported);
      } else {
        skipped++;
      }
    } else if (type == FileSystemEntityType.directory) {
      final srcDir = Directory(sourcePath);
      await for (final entity in srcDir.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        if (entity is File) {
          final ext = p.extension(entity.path).toLowerCase();
          if (ext == '.cbz' || ext == '.zip') {
            final imported = await _copyArchiveIntoOutput(
              entity,
              target.directory,
            );
            if (imported != null) {
              importedNames.add(imported);
            } else {
              skipped++;
            }
          }
        } else if (entity is Directory && !name.endsWith('.khrproj')) {
          final imported = await _copyImageFolderIntoOutput(
            entity,
            target.directory,
          );
          if (imported != null) {
            importedNames.add(imported);
          } else {
            skipped++;
          }
        }
      }
    }

    if (importedNames.isNotEmpty) {
      await runLocalScanWithReport(ref, quiet: true);
    }

    return KoharuWatchedImportResult(
      importedCount: importedNames.length,
      skippedCount: skipped,
      importedNames: importedNames,
    );
  }

  Future<String?> _copyArchiveIntoOutput(File src, Directory outputRoot) async {
    final stem = KoharuMatcher.sanitizeKoharuProjectName(
      p.basenameWithoutExtension(src.path),
    );
    final ext = p.extension(src.path).toLowerCase();
    final seriesDir = Directory(p.join(outputRoot.path, stem));
    await seriesDir.create(recursive: true);
    final dest = File(p.join(seriesDir.path, '$stem$ext'));

    final srcStat = await src.stat();
    if (await dest.exists()) {
      final dstStat = await dest.stat();
      if (dstStat.size == srcStat.size &&
          !srcStat.modified.isAfter(dstStat.modified)) {
        return null; // Already up to date.
      }
    }

    final tmp = File('${dest.path}.tmp');
    await src.copy(tmp.path);
    await tmp.rename(dest.path);
    return stem;
  }

  Future<String?> _copyImageFolderIntoOutput(
    Directory srcDir,
    Directory outputRoot,
  ) async {
    final images = <File>[];
    await for (final entity in srcDir.list(followLinks: false)) {
      if (entity is File && isRecognizedImageFile(entity.path)) {
        images.add(entity);
      }
    }
    if (images.isEmpty) return null;

    final stem = KoharuMatcher.sanitizeKoharuProjectName(
      p.basename(srcDir.path),
    );
    final destDir = Directory(p.join(outputRoot.path, stem));
    await destDir.create(recursive: true);

    var copiedAny = false;
    for (final img in images) {
      final dest = File(p.join(destDir.path, p.basename(img.path)));
      final srcStat = await img.stat();
      if (await dest.exists()) {
        final dstStat = await dest.stat();
        if (dstStat.size == srcStat.size &&
            !srcStat.modified.isAfter(dstStat.modified)) {
          continue;
        }
      }
      await img.copy(dest.path);
      copiedAny = true;
    }
    return copiedAny ? stem : null;
  }

  Future<void> _writeLocalMetadataIfMissing(
    Directory seriesDir,
    Manga manga,
  ) async {
    final metaFile = File(p.join(seriesDir.path, 'metadata.json'));
    if (!await metaFile.exists()) {
      final payload = {
        'name': manga.name ?? '',
        'author': manga.author ?? '',
        'artist': manga.artist ?? '',
        'description': manga.description ?? '',
        'genre': manga.genre ?? const <String>[],
        'status': manga.status.index,
      };
      await metaFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
        flush: true,
      );
    }
    final coverBytes = manga.customCoverImage;
    if (coverBytes != null && coverBytes.isNotEmpty) {
      final coverFile = File(p.join(seriesDir.path, 'cover.jpg'));
      if (!await coverFile.exists()) {
        await coverFile.writeAsBytes(coverBytes, flush: true);
      }
    }
  }
}

final koharuSyncServiceProvider = Provider<KoharuSyncService>(
  (ref) => KoharuSyncService(native: ref.watch(koharuNativeBridgeProvider)),
);

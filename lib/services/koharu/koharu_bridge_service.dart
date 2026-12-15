import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/services/downloaded_chapter.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_matcher.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/reveal_in_file_manager.dart';
import 'package:path/path.dart' as p;

class KoharuSendOutcome {
  const KoharuSendOutcome({
    required this.writeResult,
    required this.projectName,
    required this.launchedKoharu,
    required this.skippedRemoteChapters,
  });

  final KoharuWriteResult writeResult;
  final String projectName;
  final bool launchedKoharu;
  final int skippedRemoteChapters;
}

class KoharuBridgeService {
  const KoharuBridgeService({this.native = const KoharuNativeBridge()});

  final KoharuNativeBridge native;

  Future<bool> isKoharuInstalled(KoharuSettings settings) async {
    final appPath = settings.resolvedKoharuAppPath;
    if (Platform.isMacOS) {
      return await Directory(appPath).exists() || await File(appPath).exists();
    }
    return File(appPath).exists();
  }

  Future<bool> isKoharuRunning(KoharuSettings settings) async {
    if (!Platform.isMacOS && !Platform.isLinux) return false;
    try {
      final appName = p.basenameWithoutExtension(
        settings.resolvedKoharuAppPath,
      );
      final res = await Process.run('pgrep', ['-f', appName]);
      return res.exitCode == 0 && (res.stdout as String).trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> launchBetterKoharu(KoharuSettings settings) async {
    final appPath = settings.resolvedKoharuAppPath;
    try {
      if (Platform.isMacOS) {
        final target = await Directory(appPath).exists()
            ? appPath
            : p.basenameWithoutExtension(appPath);
        final res = await Process.run('open', ['-a', target]);
        return res.exitCode == 0;
      }
      if (Platform.isWindows || Platform.isLinux) {
        await Process.start(appPath, const [], mode: ProcessStartMode.detached);
        return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  Future<bool> revealProject(String projectPath) =>
      revealInFileManager(projectPath);

  Future<bool> openProjectsFolder(KoharuSettings settings) async {
    final dirPath = settings.resolvedProjectsDirectory;
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (Platform.isMacOS) {
      final res = await Process.run('open', [dirPath]);
      return res.exitCode == 0;
    }
    return revealInFileManager(dirPath);
  }

  /// Collects on-disk pages from [chapters] (local directories, local archives,
  /// or downloaded remote chapters) and writes/appends them to a `.khr` project.
  Future<KoharuSendOutcome> sendChaptersToKoharu({
    required WidgetRef ref,
    required KoharuSettings settings,
    required Manga manga,
    required List<Chapter> chapters,
    required String projectName,
    required bool appendIfExists,
    bool? skipDuplicates,
    bool? launchAfter,
  }) async {
    final safeName = KoharuMatcher.sanitizeKoharuProjectName(projectName);
    final projectsDir = Directory(settings.resolvedProjectsDirectory);
    if (!await projectsDir.exists()) {
      await projectsDir.create(recursive: true);
    }

    final stagingDir = await Directory.systemTemp.createTemp(
      'mangayomi_koharu_send_',
    );
    var skippedRemote = 0;

    try {
      final pages = <({String label, String filePath})>[];
      final includeChapterPrefix = chapters.length > 1;

      for (var cIdx = 0; cIdx < chapters.length; cIdx++) {
        final chapter = chapters[cIdx];
        final chapLabelPrefix = includeChapterPrefix
            ? '${(cIdx + 1).toString().padLeft(3, '0')}_${KoharuMatcher.sanitizeKoharuProjectName(chapter.name ?? 'Ch${cIdx + 1}')}_'
            : '';

        final extracted = await _collectChapterImageFiles(
          ref: ref,
          chapter: chapter,
          stagingDir: stagingDir,
          chapterIndex: cIdx,
          labelPrefix: chapLabelPrefix,
        );
        if (extracted == null) {
          skippedRemote++;
          continue;
        }
        pages.addAll(extracted);
      }

      if (pages.isEmpty) {
        if (skippedRemote > 0) {
          throw StateError(
            'Selected chapters are not downloaded yet. Download them first, or send individual pages from the reader.',
          );
        }
        throw StateError('No readable page images were found in the selection.');
      }

      final projectPath = p.join(projectsDir.path, '$safeName.khr');
      final writeResult = await native.createOrAppendProject(
        projectPath: projectPath,
        pages: pages,
        appendIfExists: appendIfExists,
        skipDuplicates: skipDuplicates ?? settings.skipDuplicatePagesOnSend,
      );

      final shouldLaunch = launchAfter ?? settings.autoOpenKoharuOnSend;
      var launched = false;
      if (shouldLaunch) {
        launched = await launchBetterKoharu(settings);
      }

      return KoharuSendOutcome(
        writeResult: writeResult,
        projectName: safeName,
        launchedKoharu: launched,
        skippedRemoteChapters: skippedRemote,
      );
    } finally {
      try {
        await stagingDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Sends raw in-memory page image(s) (e.g. from the Reader, even when not downloaded)
  /// into a new or existing `.khr` project.
  Future<KoharuSendOutcome> sendImageBytesToKoharu({
    required KoharuSettings settings,
    required String projectName,
    required List<({String label, Uint8List bytes})> pageImages,
    bool appendIfExists = true,
    bool? skipDuplicates,
    bool? launchAfter,
  }) async {
    if (pageImages.isEmpty) {
      throw StateError('No image bytes provided to send to Koharu.');
    }
    final safeName = KoharuMatcher.sanitizeKoharuProjectName(projectName);
    final projectsDir = Directory(settings.resolvedProjectsDirectory);
    if (!await projectsDir.exists()) {
      await projectsDir.create(recursive: true);
    }

    final stagingDir = await Directory.systemTemp.createTemp(
      'mangayomi_koharu_pages_',
    );
    try {
      final pages = <({String label, String filePath})>[];
      for (var i = 0; i < pageImages.length; i++) {
        final item = pageImages[i];
        final ext = detectImageExtension(item.bytes);
        final fileName = '${(i + 1).toString().padLeft(4, '0')}$ext';
        final outFile = File(p.join(stagingDir.path, fileName));
        await outFile.writeAsBytes(item.bytes, flush: true);
        final label = item.label.trim().isEmpty ? fileName : item.label.trim();
        pages.add((label: label, filePath: outFile.path));
      }

      final projectPath = p.join(projectsDir.path, '$safeName.khr');
      final writeResult = await native.createOrAppendProject(
        projectPath: projectPath,
        pages: pages,
        appendIfExists: appendIfExists,
        skipDuplicates: skipDuplicates ?? settings.skipDuplicatePagesOnSend,
      );

      final shouldLaunch = launchAfter ?? settings.autoOpenKoharuOnSend;
      var launched = false;
      if (shouldLaunch) {
        launched = await launchBetterKoharu(settings);
      }

      return KoharuSendOutcome(
        writeResult: writeResult,
        projectName: safeName,
        launchedKoharu: launched,
        skippedRemoteChapters: 0,
      );
    } finally {
      try {
        await stagingDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Resolves a chapter's pages on disk. Returns `null` if the chapter is a remote
  /// chapter with no downloaded local copy.
  Future<List<({String label, String filePath})>?> _collectChapterImageFiles({
    required WidgetRef ref,
    required Chapter chapter,
    required Directory stagingDir,
    required int chapterIndex,
    required String labelPrefix,
  }) async {
    final isLocalArchive = (chapter.archivePath ?? '').isNotEmpty;
    String? sourcePath;

    if (isLocalArchive) {
      sourcePath = await resolveLocalArchivePath(chapter.archivePath!);
    } else {
      final downloaded = await findDownloadedChapter(chapter);
      if (downloaded == null) return null;
      sourcePath = downloaded.archive?.path ?? downloaded.pagesDirectory?.path;
    }

    if (sourcePath == null) return null;

    final type = await FileSystemEntity.type(sourcePath);
    if (type == FileSystemEntityType.notFound) return null;

    // Case 1: Directory of page images (fast zero-copy path!).
    if (type == FileSystemEntityType.directory) {
      final dir = Directory(sourcePath);
      final imageFiles = <File>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && isRecognizedImageFile(entity.path)) {
          final name = p.basename(entity.path);
          if (!name.startsWith('.') && !name.startsWith('._')) {
            imageFiles.add(entity);
          }
        }
      }
      imageFiles.sort(
        (a, b) => compareArchiveReaderPaths(
          p.basename(a.path),
          p.basename(b.path),
        ),
      );
      return [
        for (final file in imageFiles)
          (
            label: '$labelPrefix${p.basename(file.path)}',
            filePath: file.path,
          ),
      ];
    }

    // Case 2: Archive file (.cbz/.zip/.cbr/.rar/.cbt/.tar) — extract pages into stagingDir.
    if (type == FileSystemEntityType.file) {
      if (isRecognizedImageFile(sourcePath)) {
        return [
          (
            label: '$labelPrefix${p.basename(sourcePath)}',
            filePath: sourcePath,
          ),
        ];
      }

      final localArchive = await ref.read(
        getArchiveDataFromFileProvider(sourcePath).future,
      );
      final images = localArchive.images ?? const [];
      final out = <({String label, String filePath})>[];
      final chapStage = Directory(
        p.join(stagingDir.path, 'chap_$chapterIndex'),
      );
      await chapStage.create(recursive: true);

      for (var i = 0; i < images.length; i++) {
        final img = images[i];
        if (img.path != null && await File(img.path!).exists()) {
          out.add((
            label: '$labelPrefix${p.basename(img.path!)}',
            filePath: img.path!,
          ));
          continue;
        }
        final bytes = img.image;
        if (bytes == null || bytes.isEmpty) continue;
        final ext = detectImageExtension(bytes);
        final rawName = (img.name?.trim().isNotEmpty ?? false)
            ? p.basename(img.name!)
            : '${(i + 1).toString().padLeft(4, '0')}$ext';
        final safeFile =
            '${(i + 1).toString().padLeft(4, '0')}_${KoharuMatcher.sanitizeKoharuProjectName(p.basenameWithoutExtension(rawName))}$ext';
        final dest = File(p.join(chapStage.path, safeFile));
        await dest.writeAsBytes(bytes, flush: true);
        out.add((label: '$labelPrefix$rawName', filePath: dest.path));
      }
      return out;
    }

    return null;
  }
}

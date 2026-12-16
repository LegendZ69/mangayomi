import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/reader/providers/manga_reader_provider.dart';
import 'package:mangayomi/services/get_chapter_pages.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_matcher.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_native_reader_service.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/koharu_sync_service.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/reveal_in_file_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shiori/shiori.dart';

/// Opens a Koharu `.khr` project directly in Mangayomi's native [MangaReaderView].
///
/// Pages are materialized into a per-page epoch cache (unchanged pages and raw
/// untranslated pages open instantaneously with zero re-rendering).
Future<void> openKoharuInNativeReader({
  required BuildContext context,
  required WidgetRef ref,
  required KoharuProjectInfo project,
  int? initialPageIndex,
  Manga? linkedManga,
}) async {
  final native = ref.read(koharuNativeBridgeProvider);
  final readerService = ref.read(koharuNativeReaderServiceProvider);
  final settings = await ref.read(koharuSettingsProvider.future);
  final metaReader = ref.read(koharuMetadataReaderProvider);
  final appConfig = await ref.read(koharuAppConfigProvider.future);

  KoharuProjectInfo latest;
  try {
    final inspected = await native.inspectProject(project.path);
    final appSupport = await metaReader.readAppSupport(
      settings.resolvedAppSupportDirectory,
    );
    latest = appSupport.enrich(inspected);
  } catch (e) {
    botToast(
      'Could not open Koharu project: $e',
      tone: ShioriToastTone.error,
      second: 4,
    );
    return;
  }

  if (latest.pageCount == 0) {
    botToast(
      'This Koharu project has no pages yet.',
      tone: ShioriToastTone.warning,
      second: 3,
    );
    return;
  }

  final uncached = await readerService.countUncachedPages(
    latest,
    appConfig.fontFamilies,
  );
  if (!context.mounted) return;

  var dialogShown = false;
  final progress = ValueNotifier<(int, int)>((0, latest.pageCount));

  try {
    if (uncached > 0) {
      dialogShown = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogCtx) => PopScope(
            canPop: false,
            child: ValueListenableBuilder<(int, int)>(
              valueListenable: progress,
              builder: (_, pair, _) {
                final (done, total) = pair;
                return ShioriDialog(
                  title: 'Opening in Reader',
                  content: SizedBox(
                    width: 360,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          latest.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: dialogCtx.shiori.text.row.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: ShioriSpace.s12),
                        LinearProgressIndicator(
                          value: total > 0 ? done / total : null,
                        ),
                        const SizedBox(height: ShioriSpace.s8),
                        Text(
                          done == 0
                              ? 'Preparing $uncached updated page(s)...'
                              : 'Preparing page $done of $total...',
                          style: dialogCtx.shiori.text.meta.copyWith(
                            color: dialogCtx.shiori.color.fgMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  actions: const [],
                );
              },
            ),
          ),
        ),
      );

      await readerService.materializeProjectPages(
        projectPath: latest.path,
        fallbackFonts: appConfig.fontFamilies,
        onProgress: (done, total) => progress.value = (done, total),
      );
    }

    final chapter = await readerService.ensureReaderChapter(
      latest,
      initialPageIndex: initialPageIndex,
      linkedManga: linkedManga,
    );

    if (dialogShown && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      dialogShown = false;
    }

    if (chapter.id == null || !context.mounted) return;
    ref.invalidate(getChapterPagesProvider(chapter: chapter));
    ref.invalidate(mangaReaderProvider(chapter.id!));
    await context.push('/mangaReaderView', extra: chapter.id!);
  } catch (e) {
    if (dialogShown && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    botToast(
      'Failed to open Koharu project in reader: $e',
      tone: ShioriToastTone.error,
      second: 5,
    );
  } finally {
    progress.dispose();
  }
}

/// Prompts the user to send [chapters] of [manga] to Better Koharu as a new or appended `.khr` project.
Future<void> showSendChaptersToKoharuDialog({
  required BuildContext context,
  required WidgetRef ref,
  required Manga manga,
  required List<Chapter> chapters,
}) async {
  if (!isDesktop) return;
  if (chapters.isEmpty) {
    botToast(
      'No chapters available to send to Koharu.',
      tone: ShioriToastTone.warning,
      second: 3,
    );
    return;
  }

  final settings = await ref.read(koharuSettingsProvider.future);
  final projects = ref.read(koharuProjectsProvider).asData?.value ?? const [];
  final matcher = ref.read(koharuMatcherProvider);

  final matched = chapters.length == 1
      ? matcher.matchProjectForChapter(
              manga,
              chapters.first,
              projects,
              settings,
            ) ??
            matcher.matchProjectForManga(manga, projects, settings)
      : matcher.matchProjectForManga(manga, projects, settings);

  final suggestedName = matched != null
      ? matched.name
      : matcher.suggestProjectName(
          manga,
          chapter: chapters.length == 1 && !(manga.isLocalArchive ?? false)
              ? chapters.first
              : null,
        );

  if (!context.mounted) return;

  final controller = TextEditingController(text: suggestedName);
  var appendIfExists = matched != null;
  var skipDuplicates = settings.skipDuplicatePagesOnSend;
  var openKoharuAfter = settings.autoOpenKoharuOnSend;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (dialogCtx, setState) {
        final tokens = dialogCtx.shiori;
        final trimmed = KoharuMatcher.sanitizeKoharuProjectName(
          controller.text,
        );
        final existing = projects
            .where((p) => p.name.toLowerCase() == trimmed.toLowerCase())
            .firstOrNull;

        return ShioriDialog(
          title: 'Send to Better Koharu',
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  chapters.length == 1
                      ? 'Send "${chapters.first.name ?? manga.name}" to a Koharu .khr project.'
                      : 'Send ${chapters.length} chapters of "${manga.name}" into a Koharu .khr project.',
                  style: tokens.text.meta.copyWith(color: tokens.color.fgMuted),
                ),
                const SizedBox(height: ShioriSpace.s12),
                TextField(
                  controller: controller,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Koharu project name',
                    suffixText: '.khr',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (existing != null) ...[
                  const SizedBox(height: ShioriSpace.s8),
                  Container(
                    padding: const EdgeInsets.all(ShioriSpace.s8),
                    decoration: BoxDecoration(
                      color: existing.isOpenInKoharu
                          ? tokens.color.offline.background
                          : tokens.color.ink2,
                      borderRadius: BorderRadius.circular(ShioriShape.card),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          existing.isOpenInKoharu
                              ? Symbols.lock_rounded
                              : Symbols.info_rounded,
                          size: 16,
                          color: existing.isOpenInKoharu
                              ? tokens.color.offline.foreground
                              : tokens.color.accentInk,
                        ),
                        const SizedBox(width: ShioriSpace.s8),
                        Expanded(
                          child: Text(
                            existing.isOpenInKoharu
                                ? 'Project exists (${existing.pageCount} pages) and is currently open in Koharu. Choose a new name or close it in Koharu first.'
                                : 'Existing project (${existing.pageCount} pages, ${existing.translationPercent}% translated).',
                            style: tokens.text.meta.copyWith(
                              color: tokens.color.fg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: ShioriSpace.s8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Append to existing project if it exists'),
                  value: appendIfExists,
                  onChanged: (v) => setState(() => appendIfExists = v ?? true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Skip duplicate pages already in project'),
                  value: skipDuplicates,
                  onChanged: (v) => setState(() => skipDuplicates = v ?? true),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text('Open Better Koharu after sending'),
                  value: openKoharuAfter,
                  onChanged: (v) => setState(() => openKoharuAfter = v ?? true),
                ),
              ],
            ),
          ),
          actions: [
            ShioriButton.quiet(
              label: 'Cancel',
              onPressed: () => Navigator.pop(dialogCtx, false),
            ),
            ShioriButton(
              icon: Symbols.translate_rounded,
              label: 'Send to Koharu',
              onPressed: () => Navigator.pop(dialogCtx, true),
            ),
          ],
        );
      },
    ),
  );

  final projectName = controller.text.trim();
  controller.dispose();
  if (confirmed != true || projectName.isEmpty || !context.mounted) return;

  await _executeSendChapters(
    context: context,
    ref: ref,
    settings: settings,
    manga: manga,
    chapters: chapters,
    projectName: projectName,
    appendIfExists: appendIfExists,
    skipDuplicates: skipDuplicates,
    launchAfter: openKoharuAfter,
  );
}

Future<void> _executeSendChapters({
  required BuildContext context,
  required WidgetRef ref,
  required KoharuSettings settings,
  required Manga manga,
  required List<Chapter> chapters,
  required String projectName,
  required bool appendIfExists,
  required bool skipDuplicates,
  required bool launchAfter,
}) async {
  botToast(
    'Preparing pages for Koharu "$projectName"...',
    tone: ShioriToastTone.info,
    second: 2,
  );

  final bridge = ref.read(koharuBridgeServiceProvider);
  try {
    final outcome = await bridge.sendChaptersToKoharu(
      ref: ref,
      settings: settings,
      manga: manga,
      chapters: chapters,
      projectName: projectName,
      appendIfExists: appendIfExists,
      skipDuplicates: skipDuplicates,
      launchAfter: launchAfter,
    );

    // Save bi-directional link automatically.
    await ref
        .read(koharuSettingsProvider.notifier)
        .linkMangaToProject(manga, outcome.projectName);
    if (chapters.length == 1 && outcome.projectName != manga.name) {
      await ref
          .read(koharuSettingsProvider.notifier)
          .linkChapterToProject(chapters.first, outcome.projectName);
    }
    unawaited(ref.read(koharuProjectsProvider.notifier).refresh());

    final wr = outcome.writeResult;
    final parts = <String>[
      if (wr.created)
        'Created "${outcome.projectName}.khr" (${wr.addedPages} pages)'
      else
        'Updated "${outcome.projectName}.khr" (+${wr.addedPages} pages, ${wr.totalPages} total)',
      if (wr.skippedDuplicates > 0) '${wr.skippedDuplicates} duplicates skipped',
      if (outcome.skippedRemoteChapters > 0)
        '${outcome.skippedRemoteChapters} undownloaded chapters skipped',
    ];

    // Copy project name for quick search inside Koharu's project list.
    await Clipboard.setData(ClipboardData(text: outcome.projectName));

    botToast(
      parts.join(' • '),
      tone: ShioriToastTone.success,
      second: 5,
      actions: [
        ShioriToastAction(
          'Reveal',
          () => revealInFileManager(wr.projectPath),
        ),
        if (!outcome.launchedKoharu)
          ShioriToastAction(
            'Open Koharu',
            () => bridge.launchBetterKoharu(settings),
          ),
      ],
    );
  } on KoharuFfiException catch (e) {
    if (e.isProjectLocked && context.mounted) {
      final newCopyName =
          '${KoharuMatcher.sanitizeKoharuProjectName(projectName)} (${DateTime.now().month}-${DateTime.now().day})';
      final createCopy = await showDialog<bool>(
        context: context,
        builder: (ctx) => ShioriDialog(
          title: 'Project Open in Koharu',
          content: Text(
            '"$projectName.khr" is currently open in Better Koharu and locked for writing.\n\n'
            'Would you like to save these pages into a new project "$newCopyName.khr" instead?',
          ),
          actions: [
            ShioriButton.quiet(
              label: 'Cancel',
              onPressed: () => Navigator.pop(ctx, false),
            ),
            ShioriButton(
              label: 'Create "$newCopyName"',
              onPressed: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      );
      if (createCopy == true && context.mounted) {
        await _executeSendChapters(
          context: context,
          ref: ref,
          settings: settings,
          manga: manga,
          chapters: chapters,
          projectName: newCopyName,
          appendIfExists: true,
          skipDuplicates: skipDuplicates,
          launchAfter: launchAfter,
        );
      }
      return;
    }
    botToast(
      'Failed to send to Koharu: ${e.message}',
      tone: ShioriToastTone.error,
      second: 5,
    );
  } catch (e) {
    botToast(
      'Failed to send to Koharu: $e',
      tone: ShioriToastTone.error,
      second: 5,
    );
  }
}

/// Sends a single reader page image directly to Better Koharu (works for both local and online pages!).
Future<void> sendSingleReaderPageToKoharu({
  required BuildContext context,
  required WidgetRef ref,
  required Manga manga,
  required String pageLabel,
  required Uint8List imageBytes,
}) async {
  if (!isDesktop) return;
  final settings = await ref.read(koharuSettingsProvider.future);
  final projects = ref.read(koharuProjectsProvider).asData?.value ?? const [];
  final matched = ref
      .read(koharuMatcherProvider)
      .matchProjectForManga(manga, projects, settings);

  final projectName =
      matched?.name ??
      KoharuMatcher.sanitizeKoharuProjectName(manga.name ?? 'Untitled');

  final bridge = ref.read(koharuBridgeServiceProvider);
  try {
    final outcome = await bridge.sendImageBytesToKoharu(
      settings: settings,
      projectName: projectName,
      pageImages: [(label: pageLabel, bytes: imageBytes)],
      appendIfExists: true,
      skipDuplicates: settings.skipDuplicatePagesOnSend,
      launchAfter: settings.autoOpenKoharuOnSend,
    );
    await ref
        .read(koharuSettingsProvider.notifier)
        .linkMangaToProject(manga, outcome.projectName);
    unawaited(ref.read(koharuProjectsProvider.notifier).refresh());

    botToast(
      outcome.writeResult.addedPages > 0
          ? 'Sent page to Koharu "${outcome.projectName}" (${outcome.writeResult.totalPages} pages)'
          : 'Page already exists in Koharu "${outcome.projectName}"',
      tone: ShioriToastTone.success,
      second: 4,
      actions: [
        ShioriToastAction(
          'Reveal',
          () => revealInFileManager(outcome.writeResult.projectPath),
        ),
      ],
    );
  } catch (e) {
    botToast(
      'Failed to send page to Koharu: $e',
      tone: ShioriToastTone.error,
      second: 5,
    );
  }
}

/// Syncs (renders & exports) a `.khr` project into Mangayomi's configured translated local library
/// with a live progress dialog, then refreshes Mangayomi's local library.
Future<KoharuSyncResult?> showSyncKoharuProjectDialog({
  required BuildContext context,
  required WidgetRef ref,
  required KoharuProjectInfo project,
  Manga? linkedManga,
  String? chapterNameOverride,
}) async {
  final settings = await ref.read(koharuSettingsProvider.future);
  final syncService = ref.read(koharuSyncServiceProvider);
  final progress = ValueNotifier<(int, int)>((0, project.pageCount));

  if (!context.mounted) {
    progress.dispose();
    return null;
  }

  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => PopScope(
        canPop: false,
        child: ValueListenableBuilder<(int, int)>(
          valueListenable: progress,
          builder: (_, pair, _) {
            final (done, total) = pair;
            final ratio = total > 0 ? done / total : null;
            return ShioriDialog(
              title: 'Syncing to Mangayomi Library',
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: dialogCtx.shiori.text.row.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: ShioriSpace.s12),
                    LinearProgressIndicator(value: ratio),
                    const SizedBox(height: ShioriSpace.s8),
                    Text(
                      done == 0
                          ? 'Preparing ${project.pageCount} pages...'
                          : 'Rendering & packing page $done of $total...',
                      style: dialogCtx.shiori.text.meta.copyWith(
                        color: dialogCtx.shiori.color.fgMuted,
                      ),
                    ),
                  ],
                ),
              ),
              actions: const [],
            );
          },
        ),
      ),
    ),
  );

  try {
    final result = await syncService.syncProjectToLocalLibrary(
      ref: ref,
      project: project,
      settings: settings,
      linkedManga: linkedManga,
      chapterNameOverride: chapterNameOverride,
      onProgress: (done, total) => progress.value = (done, total),
    );
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    botToast(
      'Synced "${result.seriesName}" (${result.pageCount} pages) to "${result.registeredFolderName}"',
      tone: ShioriToastTone.success,
      second: 5,
      actions: [
        ShioriToastAction(
          'Reveal',
          () => revealInFileManager(result.outputPath),
        ),
      ],
    );
    return result;
  } catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    botToast(
      'Failed to sync Koharu project: $e',
      tone: ShioriToastTone.error,
      second: 5,
    );
    return null;
  } finally {
    progress.dispose();
  }
}

/// Interactive sheet letting the user manually link or unlink a [Manga] to any `.khr` project.
Future<void> showLinkKoharuProjectSheet({
  required BuildContext context,
  required WidgetRef ref,
  required Manga manga,
}) async {
  final settings = await ref.read(koharuSettingsProvider.future);
  final projects = await ref.read(koharuProjectsProvider.future);
  final currentExplicit = settings.mangaProjectLinks[koharuMangaKey(manga)];

  if (!context.mounted) return;

  await showShioriSheet<void>(
    context,
    title: 'Link Koharu Project',
    builder: (sheetCtx) {
      var query = '';
      return StatefulBuilder(
        builder: (sheetCtx, setState) {
          final filtered = projects.where((proj) {
            if (query.trim().isEmpty) return true;
            return proj.name.toLowerCase().contains(query.trim().toLowerCase());
          }).toList();

          return SizedBox(
            height: 480,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    ShioriSpace.s16,
                    ShioriSpace.s8,
                    ShioriSpace.s16,
                    ShioriSpace.s8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          onChanged: (v) => setState(() => query = v),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Symbols.search_rounded),
                            hintText: 'Filter .khr projects...',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      if (currentExplicit != null) ...[
                        const SizedBox(width: ShioriSpace.s8),
                        ShioriButton.quiet(
                          label: 'Unlink',
                          onPressed: () async {
                            await ref
                                .read(koharuSettingsProvider.notifier)
                                .unlinkManga(manga);
                            if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            botToast('Unlinked Koharu project.', second: 2);
                          },
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(
                          child: Text('No matching .khr projects found.'),
                        )
                      : ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (_, idx) {
                            final proj = filtered[idx];
                            final isLinked = currentExplicit == proj.name;
                            return ListTile(
                              leading: _ProjectThumb(
                                coverPath: proj.coverBlobPath,
                              ),
                              title: Text(
                                proj.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${proj.pageCount} pages • ${proj.translationPercent}% translated'
                                '${proj.isExported ? " • Exported (${proj.exportRecord!.format.toUpperCase()})" : ""}',
                              ),
                              trailing: isLinked
                                  ? Icon(
                                      Symbols.check_circle_rounded,
                                      color: sheetCtx.shiori.color.accentInk,
                                    )
                                  : null,
                              onTap: () async {
                                await ref
                                    .read(koharuSettingsProvider.notifier)
                                    .linkMangaToProject(manga, proj.name);
                                if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                                botToast(
                                  'Linked to Koharu "${proj.name}"',
                                  tone: ShioriToastTone.success,
                                  second: 3,
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

/// Compact Koharu status card embedded in the Manga Detail header when a matching
/// or linked `.khr` project exists.
class KoharuDetailStatusBanner extends ConsumerWidget {
  const KoharuDetailStatusBanner({
    super.key,
    required this.manga,
    required this.chapters,
  });

  final Manga manga;
  final List<Chapter> chapters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final project = watchMatchedKoharuProject(ref, manga);
    if (project == null) return const SizedBox.shrink();

    final tokens = context.shiori;
    final c = tokens.color;
    final bridge = ref.read(koharuBridgeServiceProvider);
    final settings =
        ref.watch(koharuSettingsProvider).asData?.value ??
        const KoharuSettings();

    final statusBits = <String>[
      '${project.translatedPageCount}/${project.pageCount} pages translated',
      if (project.totalTextBlocks > 0)
        '${project.translatedTextBlocks}/${project.totalTextBlocks} bubbles',
      if (project.isExported)
        project.hasUnexportedChanges
            ? 'Unexported edits'
            : 'Exported (${project.exportRecord!.format.toUpperCase()})',
      if (project.isOpenInKoharu) 'Open in Koharu',
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ShioriSpace.s12,
        ShioriSpace.s8,
        ShioriSpace.s12,
        ShioriSpace.s4,
      ),
      child: Container(
        padding: const EdgeInsets.all(ShioriSpace.s12),
        decoration: BoxDecoration(
          color: c.ink1,
          borderRadius: BorderRadius.circular(ShioriShape.card),
          border: Border.all(
            color: project.lastRun?.isFailed == true
                ? c.error.foreground.withValues(alpha: 0.4)
                : c.hairline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Symbols.translate_rounded,
                  size: 18,
                  color: c.accentInk,
                ),
                const SizedBox(width: ShioriSpace.s8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Koharu: ${project.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.text.row.copyWith(
                          fontWeight: FontWeight.w600,
                          color: c.fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        statusBits.join(' • '),
                        style: tokens.text.meta.copyWith(color: c.fgMuted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Link different Koharu project',
                  icon: const Icon(Symbols.link_rounded, size: 18),
                  onPressed: () => showLinkKoharuProjectSheet(
                    context: context,
                    ref: ref,
                    manga: manga,
                  ),
                ),
              ],
            ),
            if (project.lastRun?.isFailed == true) ...[
              const SizedBox(height: ShioriSpace.s8),
              Text(
                'Last Koharu run failed: ${project.lastRun?.failure ?? "Unknown error"}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: tokens.text.meta.copyWith(color: c.error.foreground),
              ),
            ],
            const SizedBox(height: ShioriSpace.s8),
            ClipRRect(
              borderRadius: BorderRadius.circular(ShioriShape.pill),
              child: LinearProgressIndicator(
                value: project.translationProgress,
                minHeight: 5,
                backgroundColor: c.ink3,
              ),
            ),
            const SizedBox(height: ShioriSpace.s12),
            Wrap(
              spacing: ShioriSpace.s8,
              runSpacing: ShioriSpace.s8,
              children: [
                ShioriButton(
                  icon: Symbols.menu_book_rounded,
                  label: 'Read',
                  onPressed: () => openKoharuInNativeReader(
                    context: context,
                    ref: ref,
                    project: project,
                    linkedManga: manga,
                  ),
                ),
                ShioriButton.secondary(
                  icon: Symbols.sync_rounded,
                  label: 'Sync to Library',
                  onPressed: () => showSyncKoharuProjectDialog(
                    context: context,
                    ref: ref,
                    project: project,
                    linkedManga: manga,
                  ),
                ),
                ShioriButton.quiet(
                  icon: Symbols.folder_special_rounded,
                  label: 'Show in Local Source',
                  onPressed: () => openLocalSourceScreen(
                    context,
                    itemType: manga.itemType,
                    initialQuery: project.name,
                  ),
                ),
                ShioriButton.quiet(
                  icon: Symbols.open_in_new_rounded,
                  label: 'Open Koharu',
                  onPressed: () => bridge.launchBetterKoharu(settings),
                ),
                ShioriButton.quiet(
                  icon: Symbols.folder_open_rounded,
                  label: 'Reveal',
                  onPressed: () => bridge.revealProject(project.path),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectThumb extends StatelessWidget {
  const _ProjectThumb({required this.coverPath});
  final String? coverPath;

  @override
  Widget build(BuildContext context) {
    final path = coverPath;
    if (path == null || !File(path).existsSync()) {
      return Container(
        width: 36,
        height: 48,
        decoration: BoxDecoration(
          color: context.shiori.color.ink2,
          borderRadius: BorderRadius.circular(4),
        ),
        child: const Icon(Symbols.translate_rounded, size: 18),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Image.file(
        File(path),
        width: 36,
        height: 48,
        fit: BoxFit.cover,
        cacheWidth: 96,
        errorBuilder: (_, _, _) => const Icon(Symbols.image_rounded),
      ),
    );
  }
}

/// Returns a helpful label showing where translated files go in Settings/Hub.
String describeKoharuOutputDestination(KoharuSettings settings) {
  switch (settings.outputDestination) {
    case KoharuOutputDestination.dedicatedLocalFolder:
      return 'Dedicated local folder ("${settings.dedicatedFolderName}")';
    case KoharuOutputDestination.defaultLocalLibrary:
      return 'Default Mangayomi local/ library';
    case KoharuOutputDestination.customFolder:
      final custom = settings.customOutputDirectory.trim();
      return custom.isEmpty
          ? 'Custom folder (not set)'
          : 'Custom: ${p.basename(custom)} ($custom)';
  }
}

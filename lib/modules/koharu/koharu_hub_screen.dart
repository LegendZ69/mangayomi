import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/modules/manga/widgets/manga_image_card_widget.dart';
import 'package:mangayomi/modules/widgets/entry_badge_chip.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/koharu_sync_service.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/utils/reveal_in_file_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

enum _KoharuHubFilter {
  all,
  translated,
  unexported,
  untranslated,
  openInKoharu,
  failed,
  linked,
}

enum _KoharuHubSort { recent, nameAsc, nameDesc, pagesDesc, progressDesc }

/// Central hub for Better Koharu projects:
/// browse all `.khr` projects, track live translation & export status,
/// direct-read translated pages, batch sync into Mangayomi's local library,
/// import external Koharu exports, and jump between Mangayomi & Better Koharu.
class KoharuHubScreen extends ConsumerStatefulWidget {
  const KoharuHubScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<KoharuHubScreen> createState() => _KoharuHubScreenState();
}

class _KoharuHubScreenState extends ConsumerState<KoharuHubScreen> {
  final _searchController = TextEditingController();
  _KoharuHubFilter _filter = _KoharuHubFilter.all;
  _KoharuHubSort _sort = _KoharuHubSort.recent;
  bool _batchSyncing = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim();
    if (initial != null && initial.isNotEmpty) {
      _searchController.text = initial;
    }
    // Immediately probe lock states upon entering the Hub so OPEN badges are fresh.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(koharuProjectsProvider.notifier).probeLocksNow());
      }
    });
  }

  @override
  void didUpdateWidget(covariant KoharuHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.initialQuery?.trim();
    if (next != null && next != oldWidget.initialQuery?.trim()) {
      _searchController.text = next;
      _filter = _KoharuHubFilter.all;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final c = tokens.color;
    final settings =
        ref.watch(koharuSettingsProvider).asData?.value ??
        const KoharuSettings();
    final projectsAsync = ref.watch(koharuProjectsProvider);
    final appStatus = ref.watch(koharuAppStatusProvider).asData?.value;
    final appConfig = ref.watch(koharuAppConfigProvider).asData?.value;
    final bridge = ref.read(koharuBridgeServiceProvider);
    final matcher = ref.read(koharuMatcherProvider);

    final allMangas = _safeLoadMangas();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Better Koharu'),
        actions: [
          IconButton(
            tooltip: 'Open Better Koharu',
            icon: const Icon(Symbols.open_in_new_rounded),
            onPressed: () => bridge.launchBetterKoharu(settings),
          ),
          IconButton(
            tooltip: 'Import exported CBZ or folder from Koharu',
            icon: const Icon(Symbols.drive_folder_upload_rounded),
            onPressed: () => _importExternalExport(settings),
          ),
          IconButton(
            tooltip: 'Refresh projects',
            icon: const Icon(Symbols.refresh_rounded),
            onPressed: () =>
                ref.read(koharuProjectsProvider.notifier).refresh(),
          ),
          IconButton(
            tooltip: 'Koharu integration settings',
            icon: const Icon(Symbols.settings_rounded),
            onPressed: () => context.push('/koharuSettings'),
          ),
        ],
      ),
      body: projectsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(ShioriSpace.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.error_outline_rounded,
                  size: 40,
                  color: c.error.foreground,
                ),
                const SizedBox(height: ShioriSpace.s12),
                Text(
                  'Failed to scan Koharu projects:\n$err',
                  textAlign: TextAlign.center,
                  style: tokens.text.row,
                ),
                const SizedBox(height: ShioriSpace.s16),
                ShioriButton(
                  label: 'Retry',
                  onPressed: () =>
                      ref.read(koharuProjectsProvider.notifier).refresh(),
                ),
              ],
            ),
          ),
        ),
        data: (projects) {
          final query = _searchController.text.trim().toLowerCase();
          final linkedByPath = <String, List<Manga>>{
            for (final proj in projects)
              proj.path: matcher.matchMangasForProject(
                proj,
                allMangas,
                settings,
              ),
          };

          final filtered = projects.where((proj) {
            if (query.isNotEmpty && !proj.name.toLowerCase().contains(query)) {
              return false;
            }
            return switch (_filter) {
              _KoharuHubFilter.all => true,
              _KoharuHubFilter.translated => proj.hasAnyTranslation,
              _KoharuHubFilter.unexported => proj.hasUnexportedChanges,
              _KoharuHubFilter.untranslated => !proj.hasAnyTranslation,
              _KoharuHubFilter.openInKoharu => proj.isOpenInKoharu,
              _KoharuHubFilter.failed => proj.lastRun?.isFailed == true,
              _KoharuHubFilter.linked =>
                (linkedByPath[proj.path]?.isNotEmpty ?? false),
            };
          }).toList()
            ..sort((a, b) {
              final primary = switch (_sort) {
                _KoharuHubSort.recent => b.lastModifiedMs.compareTo(
                  a.lastModifiedMs,
                ),
                _KoharuHubSort.nameAsc => a.name.toLowerCase().compareTo(
                  b.name.toLowerCase(),
                ),
                _KoharuHubSort.nameDesc => b.name.toLowerCase().compareTo(
                  a.name.toLowerCase(),
                ),
                _KoharuHubSort.pagesDesc => b.pageCount.compareTo(a.pageCount),
                _KoharuHubSort.progressDesc => b.translationProgress.compareTo(
                  a.translationProgress,
                ),
              };
              if (primary != 0) return primary;
              return a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });

          final unexportedTranslated = projects
              .where((p) => p.hasAnyTranslation && p.hasUnexportedChanges)
              .toList();

          return ListView(
            padding: const EdgeInsets.all(ShioriSpace.s16),
            children: [
              _StatusOverviewCard(
                settings: settings,
                appStatus: appStatus,
                appConfig: appConfig,
                projectCount: projects.length,
                translatedCount: projects
                    .where((p) => p.hasAnyTranslation)
                    .length,
                unexportedCount: unexportedTranslated.length,
                batchSyncing: _batchSyncing,
                onLaunch: () => bridge.launchBetterKoharu(settings),
                onOpenFolder: () => bridge.openProjectsFolder(settings),
                onSyncWatched: settings.watchedExportDirectory.trim().isNotEmpty
                    ? () => _syncWatchedDirectory(settings)
                    : null,
                onBatchSyncUnexported:
                    unexportedTranslated.isNotEmpty && !_batchSyncing
                    ? () => _batchSyncProjects(
                        unexportedTranslated,
                        linkedByPath,
                        settings,
                      )
                    : null,
              ),
              const SizedBox(height: ShioriSpace.s16),
              // Search & Filter bar
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Symbols.search_rounded),
                        hintText: 'Search ${projects.length} Koharu projects...',
                        isDense: true,
                        border: const OutlineInputBorder(),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Symbols.close_rounded),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: ShioriSpace.s8),
                  ShioriMenuButton(
                    icon: Symbols.sort_rounded,
                    tooltip: 'Sort projects',
                    items: [
                      for (final (mode, label) in const [
                        (_KoharuHubSort.recent, 'Recently Modified'),
                        (_KoharuHubSort.nameAsc, 'Name (A–Z)'),
                        (_KoharuHubSort.nameDesc, 'Name (Z–A)'),
                        (_KoharuHubSort.pagesDesc, 'Most Pages'),
                        (_KoharuHubSort.progressDesc, 'Translation Progress'),
                      ])
                        ShioriMenuItem(
                          label: label,
                          checked: _sort == mode,
                          onSelected: () => setState(() => _sort = mode),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: ShioriSpace.s8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: ShioriSpace.s8,
                  children: [
                    for (final entry in const [
                      (_KoharuHubFilter.all, 'All'),
                      (_KoharuHubFilter.translated, 'Translated'),
                      (_KoharuHubFilter.unexported, 'Unexported'),
                      (_KoharuHubFilter.untranslated, 'Needs Translation'),
                      (_KoharuHubFilter.openInKoharu, 'Open in Koharu'),
                      (_KoharuHubFilter.failed, 'Failed'),
                      (_KoharuHubFilter.linked, 'Linked to Library'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: _filter == entry.$1,
                        onSelected: (_) => setState(() => _filter = entry.$1),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: ShioriSpace.s12),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: Text(
                      projects.isEmpty
                          ? 'No .khr projects found in ${settings.resolvedProjectsDirectory}.'
                          : 'No projects match the current search/filter.',
                      style: tokens.text.row.copyWith(color: c.fgMuted),
                    ),
                  ),
                )
              else
                ...filtered.map(
                  (proj) => Padding(
                    padding: const EdgeInsets.only(bottom: ShioriSpace.s12),
                    child: _KoharuProjectCard(
                      project: proj,
                      linkedMangas: linkedByPath[proj.path] ?? const [],
                      onRead: () => openKoharuInNativeReader(
                        context: context,
                        ref: ref,
                        project: proj,
                        linkedManga:
                            (linkedByPath[proj.path]?.isNotEmpty ?? false)
                            ? linkedByPath[proj.path]!.first
                            : null,
                      ),
                      onSync: () => showSyncKoharuProjectDialog(
                        context: context,
                        ref: ref,
                        project: proj,
                        linkedManga:
                            (linkedByPath[proj.path]?.isNotEmpty ?? false)
                            ? linkedByPath[proj.path]!.first
                            : null,
                      ),
                      onOpenManga: (manga) => _openMangaDetail(manga),
                      onShowInLocalSource: () => openLocalSourceScreen(
                        context,
                        itemType: ItemType.manga,
                        initialQuery: proj.name,
                      ),
                      onReveal: () => revealInFileManager(proj.path),
                      onOpenKoharu: () => bridge.launchBetterKoharu(settings),
                      onDelete: () => _deleteProject(proj, settings),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Manga> _safeLoadMangas() {
    try {
      return mangaRepository.getAll();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _openMangaDetail(Manga manga) async {
    final isLocalArchive = manga.isLocalArchive ?? false;
    await pushToMangaReaderDetail(
      ref: ref,
      archiveId: isLocalArchive ? manga.id : null,
      context: context,
      lang: manga.lang ?? '',
      mangaM: manga,
      source: manga.source ?? '',
      sourceId: manga.sourceId,
    );
  }

  Future<void> _importExternalExport(KoharuSettings settings) async {
    final result = await FilePicker.pickFiles(
      dialogTitle: 'Select CBZ / ZIP exported from Koharu',
      type: FileType.custom,
      allowedExtensions: const ['cbz', 'zip'],
    );
    final filePath = result.firstOrNull?.path;
    if (filePath == null || !mounted) return;
    try {
      final res = await ref
          .read(koharuSyncServiceProvider)
          .importExportsFromPath(
            ref: ref,
            sourcePath: filePath,
            settings: settings,
          );
      botToast(
        res.importedCount > 0
            ? 'Imported ${res.importedNames.join(", ")} into Mangayomi local library'
            : 'Already up to date in Mangayomi local library',
        tone: ShioriToastTone.success,
        second: 4,
      );
    } catch (e) {
      botToast(
        'Import failed: $e',
        tone: ShioriToastTone.error,
        second: 5,
      );
    }
  }

  Future<void> _syncWatchedDirectory(KoharuSettings settings) async {
    final dir = settings.watchedExportDirectory.trim();
    if (dir.isEmpty) return;
    try {
      final res = await ref
          .read(koharuSyncServiceProvider)
          .importExportsFromPath(
            ref: ref,
            sourcePath: dir,
            settings: settings,
          );
      botToast(
        res.importedCount > 0
            ? 'Imported ${res.importedCount} exported titles from Koharu folder'
            : 'Watched Koharu export folder is already up to date',
        tone: ShioriToastTone.success,
        second: 4,
      );
    } catch (e) {
      botToast(
        'Failed to sync watched folder: $e',
        tone: ShioriToastTone.error,
        second: 5,
      );
    }
  }

  Future<void> _batchSyncProjects(
    List<KoharuProjectInfo> targets,
    Map<String, List<Manga>> linkedByPath,
    KoharuSettings settings,
  ) async {
    setState(() => _batchSyncing = true);
    var synced = 0;
    var failed = 0;
    final syncService = ref.read(koharuSyncServiceProvider);
    try {
      for (final proj in targets) {
        if (!mounted) break;
        try {
          await syncService.syncProjectToLocalLibrary(
            ref: ref,
            project: proj,
            settings: settings,
            linkedManga: (linkedByPath[proj.path]?.isNotEmpty ?? false)
                ? linkedByPath[proj.path]!.first
                : null,
          );
          synced++;
        } catch (_) {
          failed++;
        }
      }
      botToast(
        failed == 0
            ? 'Synced $synced Koharu projects to Mangayomi library'
            : 'Synced $synced projects ($failed failed)',
        tone: failed == 0 ? ShioriToastTone.success : ShioriToastTone.warning,
        second: 5,
      );
    } finally {
      if (mounted) setState(() => _batchSyncing = false);
    }
  }

  Future<void> _deleteProject(
    KoharuProjectInfo project,
    KoharuSettings settings,
  ) async {
    final confirmed = await showShioriConfirm(
      context,
      title: 'Delete "${project.name}"?',
      message:
          'This will permanently delete "${project.name}.khr" in Better Koharu AND its matching local source in Mangayomi.',
      confirmLabel: 'Delete',
      cancelLabel: 'Cancel',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final res = await deleteKoharuProjectAndLocalSource(
      ref: ref,
      project: project,
      settings: settings,
      alsoDeleteLocalSource: true,
    );
    if (res.koharuWasLocked) {
      botToast(
        res.error ?? 'Close this project in Better Koharu first.',
        tone: ShioriToastTone.warning,
        second: 4,
      );
      return;
    }
    if (res.error != null) {
      botToast(res.error!, tone: ShioriToastTone.error, second: 4);
      return;
    }
    botToast(
      res.deletedLocalCount > 0
          ? 'Deleted "${project.name}" from Better Koharu and Mangayomi Local Source'
          : 'Deleted "${project.name}" from Better Koharu',
      tone: ShioriToastTone.success,
      second: 4,
    );
  }
}

class _StatusOverviewCard extends StatelessWidget {
  const _StatusOverviewCard({
    required this.settings,
    required this.appStatus,
    required this.appConfig,
    required this.projectCount,
    required this.translatedCount,
    required this.unexportedCount,
    required this.batchSyncing,
    required this.onLaunch,
    required this.onOpenFolder,
    this.onSyncWatched,
    this.onBatchSyncUnexported,
  });

  final KoharuSettings settings;
  final ({bool installed, bool running})? appStatus;
  final KoharuAppConfigInfo? appConfig;
  final int projectCount;
  final int translatedCount;
  final int unexportedCount;
  final bool batchSyncing;
  final VoidCallback onLaunch;
  final VoidCallback onOpenFolder;
  final VoidCallback? onSyncWatched;
  final VoidCallback? onBatchSyncUnexported;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final c = tokens.color;
    final running = appStatus?.running == true;
    final installed = appStatus?.installed == true;

    final pipelineSummary = <String>[
      if (appConfig?.translationProvider != null &&
          appConfig?.translationModel != null)
        '${appConfig!.translationProvider}/${appConfig!.translationModel}',
      if (appConfig?.targetLanguage != null) '→ ${appConfig!.targetLanguage}',
      if (appConfig?.fontFamilies.isNotEmpty == true)
        'Fonts: ${appConfig!.fontFamilies.join(", ")}',
    ].join(' • ');

    return Container(
      padding: const EdgeInsets.all(ShioriSpace.s16),
      decoration: BoxDecoration(
        color: c.ink1,
        borderRadius: BorderRadius.circular(ShioriShape.card),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Symbols.translate_rounded,
                size: 22,
                color: c.accentInk,
              ),
              const SizedBox(width: ShioriSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Better Koharu Bridge',
                          style: tokens.text.section.copyWith(color: c.fg),
                        ),
                        const SizedBox(width: ShioriSpace.s8),
                        EntryBadgeChip(
                          label: running
                              ? 'RUNNING'
                              : installed
                              ? 'INSTALLED'
                              : 'NOT FOUND',
                          tone: running
                              ? c.completed
                              : installed
                              ? null
                              : c.error,
                          strong: running,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$projectCount projects • $translatedCount translated • $unexportedCount with unexported edits',
                      style: tokens.text.meta.copyWith(color: c.fgMuted),
                    ),
                    if (pipelineSummary.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        pipelineSummary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.text.meta.copyWith(color: c.fgMuted),
                      ),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      'Sync target: ${describeKoharuOutputDestination(settings)}',
                      style: tokens.text.meta.copyWith(color: c.fgMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: ShioriSpace.s12),
          Wrap(
            spacing: ShioriSpace.s8,
            runSpacing: ShioriSpace.s8,
            children: [
              ShioriButton(
                icon: Symbols.open_in_new_rounded,
                label: running ? 'Focus Koharu' : 'Launch Koharu',
                onPressed: onLaunch,
              ),
              ShioriButton.secondary(
                icon: Symbols.folder_open_rounded,
                label: 'Projects Folder',
                onPressed: onOpenFolder,
              ),
              if (onSyncWatched != null)
                ShioriButton.secondary(
                  icon: Symbols.download_done_rounded,
                  label: 'Import Watched Exports',
                  onPressed: onSyncWatched,
                ),
              if (onBatchSyncUnexported != null)
                ShioriButton.secondary(
                  icon: Symbols.sync_rounded,
                  label: batchSyncing
                      ? 'Syncing...'
                      : 'Sync $unexportedCount Unexported',
                  onPressed: onBatchSyncUnexported,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _KoharuProjectCard extends StatelessWidget {
  const _KoharuProjectCard({
    required this.project,
    required this.linkedMangas,
    required this.onRead,
    required this.onSync,
    required this.onOpenManga,
    required this.onShowInLocalSource,
    required this.onReveal,
    required this.onOpenKoharu,
    required this.onDelete,
  });

  final KoharuProjectInfo project;
  final List<Manga> linkedMangas;
  final VoidCallback onRead;
  final VoidCallback onSync;
  final ValueChanged<Manga> onOpenManga;
  final VoidCallback onShowInLocalSource;
  final VoidCallback onReveal;
  final VoidCallback onOpenKoharu;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    final c = tokens.color;

    return Container(
      padding: const EdgeInsets.all(ShioriSpace.s12),
      decoration: BoxDecoration(
        color: c.ink1,
        borderRadius: BorderRadius.circular(ShioriShape.card),
        border: Border.all(
          color: project.lastRun?.isFailed == true
              ? c.error.foreground.withValues(alpha: 0.45)
              : c.hairline,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Cover preview materialized from `.khr` blobs table
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: project.coverBlobPath != null &&
                    File(project.coverBlobPath!).existsSync()
                ? Image.file(
                    File(project.coverBlobPath!),
                    width: 64,
                    height: 92,
                    fit: BoxFit.cover,
                    cacheWidth: 160,
                    errorBuilder: (_, _, _) => _placeholder(c),
                  )
                : _placeholder(c),
          ),
          const SizedBox(width: ShioriSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        project.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: tokens.text.row.copyWith(
                          fontWeight: FontWeight.w700,
                          color: c.fg,
                        ),
                      ),
                    ),
                    const SizedBox(width: ShioriSpace.s8),
                    Wrap(
                      spacing: 4,
                      children: [
                        if (project.isOpenInKoharu)
                          EntryBadgeChip(
                            label: 'OPEN',
                            tone: EntryBadgeChip.accent(context),
                            strong: true,
                          ),
                        if (project.lastRun?.isFailed == true)
                          EntryBadgeChip(label: 'FAILED', tone: c.error),
                        if (project.isExported && !project.hasUnexportedChanges)
                          EntryBadgeChip(
                            label:
                                'EXPORTED ${project.exportRecord!.format.toUpperCase()}',
                            tone: c.completed,
                          )
                        else if (project.hasUnexportedChanges)
                          EntryBadgeChip(
                            label: 'UNEXPORTED',
                            tone: c.offline,
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${project.pageCount} pages • '
                  '${project.translatedPageCount} translated • '
                  '${project.inpaintedPageCount} cleaned • '
                  '${project.translatedTextBlocks}/${project.totalTextBlocks} bubbles'
                  '${project.runSettings?.model != null ? " • ${project.runSettings!.model}" : ""}',
                  style: tokens.text.meta.copyWith(color: c.fgMuted),
                ),
                if (project.lastRun?.isFailed == true &&
                    (project.lastRun?.failure?.isNotEmpty ?? false)) ...[
                  const SizedBox(height: 4),
                  Text(
                    project.lastRun!.failure!,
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
                if (linkedMangas.isNotEmpty) ...[
                  const SizedBox(height: ShioriSpace.s8),
                  Wrap(
                    spacing: ShioriSpace.s8,
                    runSpacing: 4,
                    children: [
                      for (final manga in linkedMangas.take(3))
                        ActionChip(
                          avatar: const Icon(
                            Symbols.collections_bookmark_rounded,
                            size: 14,
                          ),
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${manga.name} (${manga.source ?? "local"})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                          onPressed: () => onOpenManga(manga),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: ShioriSpace.s8),
                Wrap(
                  spacing: ShioriSpace.s8,
                  runSpacing: ShioriSpace.s8,
                  children: [
                    ShioriButton(
                      icon: Symbols.menu_book_rounded,
                      label: 'Read',
                      onPressed: onRead,
                    ),
                    ShioriButton.secondary(
                      icon: Symbols.sync_rounded,
                      label: 'Sync to Library',
                      onPressed: onSync,
                    ),
                    ShioriButton.quiet(
                      icon: Symbols.folder_special_rounded,
                      label: 'Local Source',
                      onPressed: onShowInLocalSource,
                    ),
                    ShioriButton.quiet(
                      icon: Symbols.open_in_new_rounded,
                      label: 'Koharu',
                      onPressed: onOpenKoharu,
                    ),
                    ShioriButton.quiet(
                      icon: Symbols.folder_open_rounded,
                      label: 'Reveal',
                      onPressed: onReveal,
                    ),
                    ShioriButton.quiet(
                      icon: Symbols.delete_rounded,
                      label: 'Delete',
                      onPressed: onDelete,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _placeholder(ShioriColors c) => Container(
    width: 64,
    height: 92,
    color: c.ink2,
    child: const Icon(Symbols.translate_rounded, size: 26),
  );
}

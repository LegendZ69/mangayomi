import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/services/koharu/koharu_native_reader_service.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_reader_settings_mixin.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/more/providers/incognito_mode_state_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/modules/more/settings/downloads/providers/downloads_state_provider.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/services/download_manager/delete_after_reading.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'reader_controller_provider.g.dart';

@riverpod
class CurrentIndex extends _$CurrentIndex {
  @override
  int build(Chapter chapter) {
    final incognitoMode = ref.watch(incognitoModeStateProvider);
    if (incognitoMode) return 0;
    return ref
        .read(readerControllerProvider(chapter: chapter).notifier)
        .getPageIndex();
  }

  void setCurrentIndex(int currentIndex) {
    state = currentIndex;
  }
}

BoxFit getBoxFit(ScaleType scaleType) {
  return switch (scaleType) {
    ScaleType.fitHeight => BoxFit.fitHeight,
    ScaleType.fitWidth => BoxFit.fitWidth,
    ScaleType.fitScreen => BoxFit.contain,
    ScaleType.originalSize => BoxFit.cover,
    ScaleType.smartFit => BoxFit.contain,
    _ => BoxFit.cover,
  };
}

/// The unread chapters of [chapters] that are [chapter] again: the same
/// season and exact number, from any scanlator.
///
/// Compared by identity key, not the sort key, which truncates 12.5 to 12
/// and puts every chapter without a number at 0, so finishing "Prologue"
/// would mark "Special" and "Epilogue" read. A chapter without a number has
/// no duplicates.
List<Chapter> unreadDuplicatesOf(
  String mangaName,
  Chapter chapter,
  Iterable<Chapter> chapters,
) {
  final recognition = ChapterRecognition();
  final key = recognition.chapterIdentityKey(mangaName, chapter.name ?? '');
  if (key == null) return [];
  final scanlator = chapter.scanlator ?? '';
  return [
    for (final c in chapters)
      if (c.id != chapter.id &&
          !(c.isRead ?? false) &&
          c.name != null &&
          ((c.scanlator ?? '') != scanlator || c.name == chapter.name) &&
          recognition.chapterIdentityKey(mangaName, c.name!) == key)
        c,
  ];
}

@riverpod
class ReaderController extends _$ReaderController
    with ChapterControllerMixin, ChapterReaderSettingsMixin {
  @override
  KeepAliveLink build({required Chapter chapter}) {
    _sessionChapter = chapterRepository.resolveForReading(chapter);
    ref.onDispose(chapterRepository.retainForReading(this.chapter));
    _keepAliveLink = ref.keepAlive();
    return _keepAliveLink!;
  }

  Chapter? _sessionChapter;
  @override
  Chapter get chapter => _sessionChapter ?? super.chapter;

  KeepAliveLink? _keepAliveLink;
  KeepAliveLink? get keepAliveLink => _keepAliveLink;

  // Keep incognitoMode as a final field so it is read from Isar only once.
  @override
  final bool incognitoMode = settingsRepository.current.incognitoMode!;

  // ---------------------------------------------------------------------------
  // Reader-specific settings
  // ---------------------------------------------------------------------------

  ReaderMode getReaderMode() {
    final personalReaderModeList =
        getIsarSetting().personalReaderModeList ?? [];
    final personalReaderMode = personalReaderModeList.where(
      (element) => element.mangaId == getManga().id,
    );
    if (personalReaderMode.isNotEmpty) {
      return personalReaderMode.first.readerMode;
    }
    return ref.read(defaultReadingModeStateProvider);
  }

  void setReaderMode(ReaderMode newReaderMode) {
    _cachedIsContinuousLike = null;
    List<PersonalReaderMode>? personalReaderModeLists = [];
    for (var personalReaderMode
        in getIsarSetting().personalReaderModeList ?? []) {
      if (personalReaderMode.mangaId != getManga().id) {
        personalReaderModeLists.add(personalReaderMode);
      }
    }
    personalReaderModeLists.add(
      PersonalReaderMode()
        ..mangaId = getManga().id
        ..readerMode = newReaderMode,
    );
    settingsRepository.save(
      getIsarSetting()..personalReaderModeList = personalReaderModeLists,
    );
    onSettingsMutated();
  }

  // ---------------------------------------------------------------------------
  // Page tracking
  // ---------------------------------------------------------------------------

  int? _cachedPageLength;
  int getCachedPageLength([List fallback = const []]) {
    return _cachedPageLength ??= getPageLength(fallback);
  }

  bool? _cachedIsContinuousLike;
  bool getCachedIsContinuousLike() {
    return _cachedIsContinuousLike ??= getReaderMode().isVerticalContinuous;
  }

  int getPageIndex() {
    if (incognitoMode) return 0;
    final chapterPageIndexList = getIsarSetting().chapterPageIndexList ?? [];
    final index = chapterPageIndexList.where(
      (element) => element.chapterId == chapter.id,
    );
    return chapter.isRead!
        ? 0
        : index.isNotEmpty
        ? index.first.index!
        : 0;
  }

  int getPageLength(List pages) {
    return pages.length;
  }

  int? _lastSavedIndex;
  void setPageIndex(
    int newIndex,
    bool save, [
    List pageUrlsFallback = const [],
  ]) {
    if (chapter.isRead! || incognitoMode) return;
    final pageLength = getCachedPageLength(pageUrlsFallback);
    if (pageLength == 0 || (!save && newIndex == _lastSavedIndex)) return;
    _lastSavedIndex = newIndex;
    final isContinuousLike = getCachedIsContinuousLike();
    final isRead = isContinuousLike
        ? (newIndex + 2) >= pageLength - 1
        : (newIndex + 2) >= pageLength;
    if (isRead || save) {
      void executeSave() {
        if (incognitoMode) return;
        final isKoharuProject =
            isDesktop &&
            (getManga().source == KoharuNativeReaderService.koharuSourceName ||
                (chapter.archivePath?.toLowerCase().endsWith('.khr') ?? false));
        if (chapter.isRead! && !isKoharuProject) return;
        if (chapter.isRead! && isKoharuProject) {
          // Even if previously completed, keep syncing the active page back to Koharu.
          unawaited(_syncKoharuLastPage(newIndex));
          return;
        }
        List<ChapterPageIndex>? chapterPageIndexs = [];
        for (var chapterPageIndex
            in getIsarSetting().chapterPageIndexList ?? []) {
          if (chapterPageIndex.chapterId != chapter.id &&
              (chapterPageIndex.index ?? 0) > 0) {
            chapterPageIndexs.add(chapterPageIndex);
          }
        }
        if (!isRead && newIndex > 0) {
          chapterPageIndexs.add(
            ChapterPageIndex()
              ..chapterId = chapter.id
              ..index = newIndex,
          );
        }
        if (!ref.mounted) return;
        final autoReadDuplChap = ref.read(
          autoReadDuplicateChaptersStateProvider,
        );
        final now = DateTime.now().millisecondsSinceEpoch;
        final List<Chapter> siblings = [];
        if (isRead && autoReadDuplChap) {
          final manga = chapter.manga.value;
          if (manga != null) {
            for (final c in unreadDuplicatesOf(
              manga.name!,
              chapter,
              manga.chapters,
            )) {
              c.isRead = true;
              c.lastPageRead = '1';
              c.updatedAt = now;
              siblings.add(c);
            }
          }
        }
        final chap = chapter;
        chapterRepository.writeTransaction(() {
          // The page index stays on this device (deviceLocalSettingsKeys), so
          // it leaves updatedAt alone: stamping it would make this device's
          // settings win the next sync.
          settingsRepository.putSync(
            getIsarSetting()..chapterPageIndexList = chapterPageIndexs,
          );
          chap.isRead = isRead;
          chap.lastPageRead = isRead ? '1' : (newIndex + 1).toString();
          chap.updatedAt = now;
          // With the bookmark as stored, set meanwhile from elsewhere.
          chapterRepository.putProgressSync(chap);
          if (siblings.isNotEmpty) chapterRepository.putAllSync(siblings);
        });
        onSettingsMutated();
        if (isKoharuProject) {
          final targetPageIdx = isRead
              ? (pageLength > 0 ? pageLength - 1 : newIndex)
              : newIndex;
          unawaited(_syncKoharuLastPage(targetPageIdx));
        }
        if (isRead) {
          chapter.updateTrackChapterRead(ref);
          if (ref.read(deleteDownloadAfterReadingStateProvider)) {
            // Not now: the reader still shows this chapter, and may still
            // show the earlier ones it keeps loaded.
            final target = chapterToDeleteAfterReading(
              getManga().getChapterListForReading(),
              chapter,
              slot: ref.read(deleteAfterReadingSlotStateProvider),
              deleteBookmarked: ref.read(
                deleteBookmarkedAfterReadingStateProvider,
              ),
            );
            if (target != null) PendingDownloadDeletions.add(target);
          }
        }
      }

      if (save) {
        executeSave();
      } else {
        Future.microtask(executeSave);
      }
      return;
    }
  }

  Future<void> _syncKoharuLastPage(int pageIndex) async {
    if (!ref.mounted || pageIndex < 0) return;
    final projectPath = chapter.archivePath ?? chapter.url;
    if (projectPath == null || !projectPath.toLowerCase().endsWith('.khr')) {
      return;
    }
    try {
      final settings = await ref.read(koharuSettingsProvider.future);
      if (!settings.enabled) return;
      final projects = ref.read(koharuProjectsProvider).asData?.value ?? const [];
      var proj = projects.where((p) => p.path == projectPath).firstOrNull;
      proj ??= await ref
          .read(koharuNativeBridgeProvider)
          .inspectProject(projectPath);
      if (pageIndex >= proj.pages.length) return;
      final pageId = proj.pages[pageIndex].id;
      if (pageId.isEmpty) return;
      await ref
          .read(koharuMetadataReaderProvider)
          .writeLastPage(settings.resolvedAppSupportDirectory, projectPath, pageId);
    } catch (_) {
      // Best-effort sync back to Koharu's last-pages.json.
    }
  }
}

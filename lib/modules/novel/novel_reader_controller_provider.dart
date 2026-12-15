import 'package:flutter_riverpod/misc.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_reader_settings_mixin.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'novel_reader_controller_provider.g.dart';

@riverpod
class NovelReaderController extends _$NovelReaderController
    with ChapterControllerMixin, ChapterReaderSettingsMixin {
  @override
  void build({required Chapter chapter}) {
    _sessionChapter = chapterRepository.resolveForReading(chapter);
    ref.onDispose(chapterRepository.retainForReading(this.chapter));
    // The reader only reads this provider, so without the link it would be
    // disposed a frame after opening, and the retain above with it. The
    // reader closes it in dispose(), after its last save.
    _keepAliveLink = ref.keepAlive();
  }

  Chapter? _sessionChapter;
  @override
  Chapter get chapter => _sessionChapter ?? super.chapter;

  KeepAliveLink? _keepAliveLink;
  KeepAliveLink? get keepAliveLink => _keepAliveLink;

  // Keep incognitoMode as a final field (read once, not on every access).
  @override
  final bool incognitoMode = settingsRepository.current.incognitoMode!;

  // ---------------------------------------------------------------------------
  // Reader mode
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
    return ReaderMode.verticalContinuous;
  }

  void setReaderMode(ReaderMode newReaderMode) {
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
  // Scroll-position tracking
  // ---------------------------------------------------------------------------

  /// Done once the write is: a desktop quit waits for it.
  Future<void> setChapterOffset(
    double newOffset,
    double maxOffset,
    bool save,
  ) async {
    if (incognitoMode) return;
    final isRead = (newOffset / (maxOffset != 0 ? maxOffset : 1)) >= 0.9;
    if (isRead || save) {
      final ch = chapter;
      final wasRead = ch.isRead ?? false;
      // Read stays read: going back over a passage, or leaving a page short
      // of the end, moves the place, never the mark. The manga reader does
      // not touch a read chapter at all.
      ch.isRead = wasRead || isRead;
      ch.lastPageRead = (maxOffset != 0 ? newOffset / maxOffset : 0).toString();
      // With the bookmark as stored, set meanwhile from elsewhere.
      final saved = chapterRepository.saveProgress(ch);
      // As the manga reader and the player do. Only when it turns read: in
      // paged mode every page turn past the end saves here again.
      if (isRead && !wasRead) ch.updateTrackChapterRead(ref);
      await saved;
    }
  }
}

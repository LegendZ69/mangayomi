import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/core/navigation/app_navigator.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/repositories/download_repository.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:shiori/shiori.dart';

Future<void> pushMangaReaderView({
  required BuildContext context,
  required Chapter chapter,
}) async {
  final manga = chapter.manga.value;
  if (manga == null) return;
  if (canOpenChapter(manga, chapter)) {
    switch (manga.itemType) {
      case ItemType.manga:
        await context.push('/mangaReaderView', extra: chapter.id!);
        break;
      case ItemType.anime:
        await context.push('/animePlayerView', extra: chapter.id!);
        break;
      case ItemType.novel:
        await context.push('/novelReaderView', extra: chapter.id!);
        break;
    }
  } else {
    // A tap that opened nothing used to say nothing: the series' source is
    // not installed. Say so, and offer to move the series to one that is.
    botToast(
      context.l10n.source_not_added,
      second: 6,
      tone: ShioriToastTone.warning,
      actions: [
        ShioriToastAction(
          context.l10n.migrate,
          // Through the root navigator: the toast outlives the tile that was
          // tapped, and that tile's context is gone once it scrolls away.
          () => AppNavigator.push('/migrate', extra: manga),
        ),
      ],
    );
  }
}

/// Whether [chapter] of [manga] has something to open: an installed, active
/// source, a local archive, or a finished download.
///
/// The readers serve a downloaded chapter from disk before touching the
/// source, so it opens with its extension uninstalled or switched off. A
/// synced or restored row can lack lang, source or isLocalArchive; that reads
/// as no source rather than a null check that opens nothing.
bool canOpenChapter(Manga manga, Chapter chapter) {
  if (manga.isLocalArchive ?? false) return true;
  final chapterId = chapter.id;
  if (chapterId != null &&
      (downloadRepository.getById(chapterId)?.isDownload ?? false)) {
    return true;
  }
  final lang = manga.lang;
  final source = manga.source;
  return lang != null &&
      source != null &&
      sourceRepository.isNotEmptyActiveByItemTypeLangName(
        manga.itemType,
        lang,
        source,
      );
}

void pushReplacementMangaReaderView({
  required BuildContext context,
  required Chapter chapter,
}) {
  switch (chapter.manga.value!.itemType) {
    case ItemType.manga:
      context.pushReplacement('/mangaReaderView', extra: chapter.id!);
      break;
    case ItemType.anime:
      context.pushReplacement('/animePlayerView', extra: chapter.id!);
      break;
    case ItemType.novel:
      context.pushReplacement('/novelReaderView', extra: chapter.id!);
      break;
  }
}

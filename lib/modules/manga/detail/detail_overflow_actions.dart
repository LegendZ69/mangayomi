// The detail screen's overflow menu actions (update check, categories,
// share or copy link, migrate, view source, export metadata, mass migration,
// show in the file manager),
// shared by the popup menu off-TV and the centred TV menu. Split out of
// _MangaDetailViewState so this dispatch logic - which has nothing to do
// with rendering - can be read and changed without touching the 800+ line
// build method it used to sit next to.
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/eval/aidoku/service.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/modules/manga/detail/providers/export_metadata.dart';
import 'package:mangayomi/modules/library/widgets/category_selection_dialog.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/services/koharu/local_source_bridge.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:mangayomi/utils/headers.dart';
import 'package:mangayomi/utils/share.dart';
import 'package:mangayomi/utils/utils.dart';
import 'package:share_plus/share_plus.dart';

Future<void> handleDetailOverflowAction({
  required int value,
  required BuildContext context,
  required WidgetRef ref,
  required Manga manga,
  required bool isLocalArchive,
  required void Function(bool) checkForUpdate,
}) async {
  final l10n = l10nLocalizations(context)!;
  switch (value) {
    case 0:
      checkForUpdate(true);
      break;
    case 1:
      showCategorySelectionDialog(
        context: context,
        ref: ref,
        itemType: manga.itemType,
        singleManga: manga,
      );
      break;
    case 2:
      final url = seriesWebUrl(manga);
      if (url == null) return;
      final box = context.findRenderObject() as RenderBox?;
      shareOrCopy(
        ShareParams(
          text: url,
          sharePositionOrigin: box!.localToGlobal(Offset.zero) & box.size,
        ),
      );
      break;
    case 3:
      context.push("/migrate", extra: manga);
      break;
    case 4:
      final source = getSource(
        manga.lang!,
        manga.source!,
        manga.sourceId,
        installedOnly: true,
      );
      if (source == null) return;
      context.push('/extension_detail', extra: source);
      break;
    case 5:
      try {
        final result = await FilePicker.getDirectoryPath(
          linuxOptions: const LinuxOptions(lockParentWindow: true),
        );
        if (result != null) {
          final headers = isLocalArchive
              ? null
              : ref.read(
                  headersProvider(
                    source: manga.source!,
                    lang: manga.lang!,
                    sourceId: manga.sourceId,
                  ),
                );
          await exportMangaMetadata(
            manga: manga,
            directory: Directory(result),
            headers: headers,
          );
          botToast(l10n.exported);
        }
      } catch (e) {
        botToast(l10n.failed_to_export_metadata(e));
      }
      break;
    case 6:
      context.push("/massMigration", extra: (manga.itemType, manga));
      break;
    case 7:
      // Share is a system sheet, with no plain copy on every desktop.
      final url = seriesWebUrl(manga);
      if (url == null) return;
      await Clipboard.setData(ClipboardData(text: url));
      botToast(l10n.link_copied, second: 2);
      break;
    case 8:
      // Its folder or file in Finder, File Explorer or the file manager.
      await revealLocalPath(await localPathOf(manga));
      break;
    case 9:
      manga.chapters.loadSync();
      if (!context.mounted) return;
      await showSendChaptersToKoharuDialog(
        context: context,
        ref: ref,
        manga: manga,
        chapters: manga.chapters.toList(),
      );
      break;
    case 10:
      await showLinkKoharuProjectSheet(
        context: context,
        ref: ref,
        manga: manga,
      );
      break;
    case 11:
      final settings = await ref.read(koharuSettingsProvider.future);
      final projects =
          ref.read(koharuProjectsProvider).asData?.value ?? const [];
      final matched = ref
          .read(koharuMatcherProvider)
          .matchProjectForManga(manga, projects, settings);
      if (matched != null && context.mounted) {
        await openKoharuInNativeReader(
          context: context,
          ref: ref,
          project: matched,
          linkedManga: manga,
        );
      }
      break;
    case 12:
      openLocalSourceScreen(
        context,
        itemType: manga.itemType,
        initialQuery: manga.name,
      );
      break;
  }
}

/// The series' page on its source's site, for Share and Copy link; null
/// when its source is not installed or has no site.
String? seriesWebUrl(Manga manga) {
  final source = getSource(
    manga.lang!,
    manga.source!,
    manga.sourceId,
    installedOnly: true,
  );
  if (source == null) return null;
  return aidokuWebUrl(source, manga.link!) ??
      sourcePageUrl(source.baseUrl, manga.link!);
}

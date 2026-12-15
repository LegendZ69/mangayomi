import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/koharu/koharu_actions.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/utils/manga_cover_actions.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:mangayomi/modules/manga/reader/u_chap_data_preload.dart';
import 'package:mangayomi/modules/widgets/image_actions_sheet.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/utils/downloaded_page_file.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:mangayomi/utils/share.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path/path.dart' as p;

/// Bottom sheet dialog for long-press actions on manga images.
///
/// Provides options to:
/// - Set image as cover
/// - Share image
/// - Save image to gallery
class ImageActionsDialog {
  /// Shows the image actions dialog.
  ///
  /// Parameters:
  /// - [context]: Build context
  /// - [data]: The page data containing the image
  /// - [manga]: The manga the image belongs to
  /// - [chapterName]: Name of the chapter (for file naming)
  static Future<void> show({
    required BuildContext context,
    required UChapDataPreload data,
    required Manga manga,
    required String chapterName,
  }) async {
    final imageBytes = await data.getImageBytes;
    if (imageBytes == null || !context.mounted) return;

    // The page's own chapter: past the end of the one the reader opened on,
    // the next chapter's pages follow in the same list.
    final name = readerPageFileName(
      manga.name,
      data.chapter?.name ?? chapterName,
      data.pageIndex,
    );

    showShioriSheet<void>(
      context,
      builder: (context) => _ImageActionsSheet(
        imageBytes: imageBytes,
        manga: manga,
        fileName: name,
      ),
    );
  }
}

class _ImageActionsSheet extends ConsumerWidget {
  final Uint8List imageBytes;
  final Manga manga;
  final String fileName;

  const _ImageActionsSheet({
    required this.imageBytes,
    required this.manga,
    required this.fileName,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final koharuEnabled =
        isDesktop &&
        (ref.watch(koharuSettingsProvider).asData?.value.enabled ?? true);
    return ImageActionsSheet(
      onSetCover: _setAsCover,
      onShare: _shareImage,
      onSave: _saveImage,
      footer: koharuEnabled
          ? Padding(
              padding: const EdgeInsets.fromLTRB(
                ShioriSpace.s16,
                0,
                ShioriSpace.s16,
                ShioriSpace.s16,
              ),
              child: SizedBox(
                width: double.infinity,
                child: ShioriButton.secondary(
                  icon: Symbols.translate_rounded,
                  label: 'Send Page to Better Koharu GCP',
                  onPressed: () async {
                    Navigator.pop(context);
                    await sendSingleReaderPageToKoharu(
                      context: context,
                      ref: ref,
                      manga: manga,
                      pageLabel: fileName,
                      imageBytes: imageBytes,
                    );
                  },
                ),
              ),
            )
          : null,
    );
  }

  Future<void> _setAsCover(BuildContext context) async {
    final confirmed = await confirmUseAsMangaCover(context);
    if (!confirmed || !context.mounted) return;
    await applyMangaCover(context, manga, imageBytes);
    if (context.mounted) Navigator.pop(context);
  }

  Future<void> _shareImage(BuildContext context) async {
    if (!context.mounted) return;

    final ext = detectImageExtension(imageBytes);
    final mime = mimeTypeForImageExtension(ext);

    final box = context.findRenderObject() as RenderBox?;
    await shareOrCopy(
      ShareParams(
        files: [
          XFile.fromData(imageBytes, name: '$fileName$ext', mimeType: mime),
        ],
        sharePositionOrigin: box!.localToGlobal(Offset.zero) & box.size,
      ),
      fallbackName: '$fileName$ext',
    );
  }

  Future<void> _saveImage(BuildContext context) async {
    try {
      final dir = await StorageProvider().getGalleryDirectory();
      if (dir == null) return;
      final ext = detectImageExtension(imageBytes);

      final file = File(p.join(dir.path, "$fileName$ext"));
      await file.writeAsBytes(imageBytes, flush: true);
    } catch (_) {
      // No storage permission (the gallery folder could not be made): the
      // write is where it shows.
      if (context.mounted) {
        botToast(
          context.l10n.picture_save_failed,
          tone: ShioriToastTone.error,
          second: 3,
        );
      }
      return;
    }

    if (context.mounted) botToast(context.l10n.picture_saved, second: 3);
  }
}

/// The longest name a saved page gets, in UTF-8 bytes: file systems cap a
/// name at 255 bytes, and this leaves room for the extension.
const _maxPageNameBytes = 200;

/// The file name (without extension) a page [pageIndex] of [chapterName] in
/// the series [mangaName] is saved and shared under.
///
/// The names are whatever the source calls them: a long series and chapter
/// title passed the limit on a name and the save threw, and mapping every
/// character outside ASCII to `_` gave the chapters of a series in Japanese
/// one name, so each save replaced the last.
@visibleForTesting
String readerPageFileName(
  String? mangaName,
  String? chapterName,
  int? pageIndex,
) {
  final suffix = ' - $pageIndex';
  final cleaned = '${mangaName ?? ''} ${chapterName ?? ''}'
      .replaceForbiddenCharacters('_')
      // Windows refuses a line break in a name.
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final name = StringBuffer();
  var bytes = utf8.encode(suffix).length;
  // Whole code points, so a cut never splits a character; the page number
  // is kept, as it tells the pages of a chapter apart.
  for (final rune in cleaned.runes) {
    final size = utf8.encode(String.fromCharCode(rune)).length;
    if (bytes + size > _maxPageNameBytes) break;
    bytes += size;
    name.writeCharCode(rune);
  }
  return '${name.toString().trim()}$suffix'.trimLeft();
}

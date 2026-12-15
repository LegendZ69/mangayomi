import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/modules/manga/detail/widgets/tracker_search_widget.dart';
import 'package:mangayomi/modules/widgets/progress_center.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/track_repository.dart';
import 'package:mangayomi/utils/extensions/build_context_extensions.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:mangayomi/utils/manga_cover_actions.dart';
import 'package:mangayomi/utils/share.dart';
import 'package:path/path.dart' as p;
import 'package:mangayomi/utils/constant.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';
import 'package:share_plus/share_plus.dart';

/// Full-screen cover viewer: pinch-zoom the cover, plus - along the bottom -
/// a picker for any tracker's cover for this manga, and share/save/edit/
/// delete actions on the current one.
void showMangaCoverViewer(
  BuildContext context, {
  required Manga manga,
  required ImageProvider imageProvider,
}) {
  showDialog(
    context: context,
    builder: (context) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            GestureDetector(
              onTap: () => Navigator.pop(context),
              child: PhotoViewGallery.builder(
                backgroundDecoration: const BoxDecoration(
                  color: Colors.transparent,
                ),
                itemCount: 1,
                builder: (context, index) {
                  return PhotoViewGalleryPageOptions(
                    imageProvider: imageProvider,
                    minScale: PhotoViewComputedScale.contained,
                    maxScale: 2.0,
                  );
                },
                loadingBuilder: (context, event) {
                  return const ProgressCenter();
                },
              ),
            ),
            Positioned(
              bottom: 0,
              right: 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ShioriSpace.s8,
                    ),
                    child: StreamBuilder(
                      stream: trackRepository.watchAllWithSyncId(),
                      builder: (context, snapshot) {
                        // The local tracker has no covers of its own.
                        final entries = [
                          for (final e in snapshot.data ?? <TrackPreference>[])
                            if (e.syncId != TrackerProviders.local.syncId) e,
                        ];
                        if (entries.isEmpty) {
                          return Container();
                        }
                        return Column(
                          children: entries
                              .map(
                                (e) => Padding(
                                  padding: const EdgeInsets.all(ShioriSpace.s8),
                                  child: MaterialButton(
                                    padding: const EdgeInsets.all(0),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        ShioriShape.card,
                                      ),
                                    ),
                                    onPressed: () async {
                                      final trackSearch =
                                          await trackersSearchDraggableMenu(
                                            context,
                                            itemType: manga.itemType,
                                            track: Track(
                                              status: TrackStatus.planToRead,
                                              syncId: e.syncId!,
                                              title: manga.name!,
                                            ),
                                          );
                                      if (trackSearch == null) return;
                                      if (!applyTrackerCover(
                                        manga,
                                        trackSearch.coverUrl,
                                      )) {
                                        if (context.mounted) {
                                          botToast(
                                            context.l10n.tracker_entry_no_cover,
                                            second: 3,
                                          );
                                        }
                                        return;
                                      }
                                      mangaRepository.save(manga);
                                      if (context.mounted) {
                                        Navigator.pop(context);
                                        botToast(
                                          context.l10n.cover_updated,
                                          second: 3,
                                        );
                                      }
                                    },
                                    child: Container(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(
                                          ShioriShape.card,
                                        ),
                                        color: trackInfos(e.syncId!).$3,
                                      ),
                                      width: 45,
                                      height: 50,
                                      child: Image.asset(
                                        trackInfos(e.syncId!).$1,
                                        height: 30,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        );
                      },
                    ),
                  ),
                  SizedBox(
                    width: context.width(1),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _Bar(
                          child: IconButton(
                            tooltip: MaterialLocalizations.of(context)
                                .closeButtonTooltip,
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Symbols.close_rounded),
                          ),
                        ),
                        _Bar(
                          child: Row(
                            children: [
                              IconButton(
                                tooltip: context.l10n.share,
                                onPressed: () async {
                                  final bytes = await imageProvider.getBytes(
                                    context,
                                  );
                                  if (bytes != null) {
                                    await shareOrCopy(
                                      ShareParams(
                                        files: [
                                          XFile.fromData(
                                            bytes,
                                            name: manga.name,
                                            mimeType: 'image/png',
                                          ),
                                        ],
                                      ),
                                      fallbackName: manga.name,
                                    );
                                  }
                                },
                                icon: const Icon(Symbols.share_rounded),
                              ),
                              IconButton(
                                tooltip: context.l10n.save,
                                onPressed: () async {
                                  // A denied storage permission only shows
                                  // up as a failed write: say so rather than
                                  // nothing.
                                  try {
                                    final dir = await StorageProvider()
                                        .getGalleryDirectory();
                                    if (!context.mounted) return;
                                    final bytes = await imageProvider.getBytes(
                                      context,
                                    );
                                    if (bytes == null || !context.mounted) {
                                      return;
                                    }
                                    final file = File(
                                      p.join(
                                        dir!.path,
                                        coverFileName(manga.name),
                                      ),
                                    );
                                    await file.writeAsBytes(bytes, flush: true);
                                    if (context.mounted) {
                                      botToast(
                                        context.l10n.cover_saved,
                                        second: 3,
                                      );
                                    }
                                  } catch (e, s) {
                                    toastError(
                                      e,
                                      stack: s,
                                      source: 'save_cover',
                                    );
                                  }
                                },
                                icon: const Icon(Symbols.save_rounded),
                              ),
                              ShioriMenuButton(
                                icon: Symbols.edit_rounded,
                                tooltip: context.l10n.edit,
                                items: [
                                  ShioriMenuItem(
                                    label: context.l10n.edit,
                                    icon: Symbols.image_rounded,
                                    onSelected: () async {
                                      final file = await FilePicker.pickFile(
                                        type: FileType.image,
                                        linuxOptions: const LinuxOptions(
                                          lockParentWindow: true,
                                        ),
                                      );
                                      if (file?.path != null &&
                                          context.mounted) {
                                        final bytes = File(file!.path!)
                                            .readAsBytesSync();
                                        await applyMangaCover(
                                          context,
                                          manga,
                                          bytes,
                                        );
                                      }
                                      if (context.mounted) {
                                        Navigator.pop(context);
                                      }
                                    },
                                  ),
                                  if (manga.customCoverImage != null ||
                                      manga.customCoverFromTracker != null)
                                    ShioriMenuItem(
                                      label: context.l10n.delete,
                                      icon: Symbols.delete_rounded,
                                      destructive: true,
                                      onSelected: () {
                                        mangaRepository.save(
                                          manga
                                            ..customCoverImage = null
                                            ..customCoverFromTracker = null,
                                        );
                                        Navigator.pop(context);
                                      },
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Makes [coverUrl], a tracker entry's cover, the cover of [manga]; false,
/// leaving [manga] as it was, when the entry has none.
///
/// Trackers report a missing poster as an empty URL, and covers are read as
/// `customCoverFromTracker ?? imageUrl`: stored, it blanked the series' cover
/// instead of falling back to the source's.
@visibleForTesting
bool applyTrackerCover(Manga manga, String? coverUrl) {
  if (coverUrl == null || coverUrl.trim().isEmpty) return false;
  manga
    ..customCoverImage = null
    ..customCoverFromTracker = coverUrl;
  return true;
}

/// The longest name a saved cover gets, in UTF-8 bytes: file systems cap a
/// name at 255 bytes, and this leaves room for the extension.
const _maxCoverNameBytes = 200;

/// The file name a cover of the series [title] is saved under.
///
/// The title is whatever the source calls the series: a slash in it named a
/// folder that does not exist, Windows refuses `: * ? " < > |`, a long one
/// passed the limit on a name, and `..` pointed out of the Pictures folder.
/// Each made the save throw or write elsewhere.
@visibleForTesting
String coverFileName(String? title) {
  final cleaned = (title ?? '').replaceForbiddenCharacters('_').trim();
  final name = StringBuffer();
  var bytes = 0;
  // Whole code points, so a cut never splits a character.
  for (final rune in cleaned.runes) {
    final size = utf8.encode(String.fromCharCode(rune)).length;
    if (bytes + size > _maxCoverNameBytes) break;
    bytes += size;
    name.writeCharCode(rune);
  }
  final base = name.toString().trim();
  // Blank, `.` or `..` would be no name at all once joined to the folder.
  return '${RegExp(r'^[.\s]*$').hasMatch(base) ? 'cover' : base}.png';
}

/// A rounded plate under the buttons over the cover, so they read on any
/// image.
class _Bar extends StatelessWidget {
  const _Bar({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(ShioriSpace.s8),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(ShioriShape.sheet),
        color: context.shiori.color.ink1,
      ),
      child: child,
    ),
  );
}

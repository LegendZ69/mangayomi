import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/utils/haptics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/library_filter_provider.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/manga/detail/providers/state_providers.dart';
import 'package:mangayomi/modules/manga/widgets/manga_image_card_widget.dart';
import 'package:mangayomi/utils/cached_network.dart';
import 'package:mangayomi/utils/constant.dart';
import 'package:mangayomi/utils/headers.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:mangayomi/services/http/loopback_cover_recovery.dart';
import 'package:mangayomi/services/koharu/koharu_providers.dart';
import 'package:mangayomi/utils/platform_utils.dart';
import 'package:shiori/shiori.dart';

import 'package:mangayomi/modules/widgets/entry_badge_chip.dart';

export 'package:mangayomi/modules/widgets/entry_badge_chip.dart';

/// Resolves the correct [ImageProvider] for a manga entry, preferring a custom
/// local cover over the remote URL. Remote covers are wrapped in
/// [coverProvider] so they decode at thumbnail resolution rather than the
/// source resolution — see refs #609. Custom covers get the same from
/// [CustomCoverImage].
ImageProvider resolveCoverImage(Manga entry, WidgetRef ref) {
  final customCover = entry.customCoverImage;
  if (customCover != null) {
    return CustomCoverImage(
      entry.id,
      customCover is Uint8List ? customCover : Uint8List.fromList(customCover),
    );
  }
  // An orphaned/corrupted entry can have a null source or lang (e.g. its
  // source was uninstalled, or a legacy record). Skip source headers in that
  // case instead of force-unwrapping — otherwise the whole tile throws while
  // building and the entry becomes an un-removable "gray square". See #708.
  final canUseSourceHeaders =
      !(entry.isLocalArchive ?? false) &&
      entry.source != null &&
      entry.lang != null;
  final coverUrl = toImgUrl(entry.customCoverFromTracker ?? entry.imageUrl ?? '');
  if (entry.customCoverFromTracker == null) {
    LoopbackCoverRecovery.track(entry.id, coverUrl);
  }
  return coverProvider(
    coverUrl,
    headers: canUseSourceHeaders
        ? ref.watch(
            headersProvider(
              source: entry.source!,
              lang: entry.lang!,
              sourceId: entry.sourceId,
            ),
          )
        : null,
  );
}

/// An entry's custom cover, the image bytes kept in its own row, as an image
/// the cache can find again.
///
/// A [MemoryImage] is keyed by the identity of its byte list, and the
/// database hands back a new list on every read. Each emission of the library
/// stream (any write to any favourite: reading progress, every entry of a
/// library update) therefore missed the image cache: every visible local
/// cover was decoded again, and the grid showed bare tiles while it was.
/// This one is keyed by the entry and a fingerprint of the bytes, so only a
/// cover that really changed is decoded.
///
/// It also decodes at thumbnail size, as [coverProvider] does for remote
/// covers (refs #609): a local series keeps a whole page as its cover, some
/// 12 MB decoded for a tile a few hundred pixels wide.
@immutable
class CustomCoverImage extends ImageProvider<Object> {
  CustomCoverImage(this.id, this.bytes)
    : _key = (CustomCoverImage, id, bytes.length, _fingerprintOf(bytes));

  /// The entry's id. Part of the key so that two entries never share a cover
  /// on the strength of the fingerprint alone.
  final int? id;

  /// The encoded image.
  final Uint8List bytes;

  /// What the image cache knows this cover by. Not the provider itself, as a
  /// [MemoryImage] is: the cache would then hold on to [bytes], up to
  /// megabytes of encoded page for every cover it keeps, long after the row
  /// they came from had been read again and replaced.
  final (Type, int?, int, int) _key;

  /// The pixels a decoded cover may have: about 480x720, which is what
  /// [coverProvider]'s byte budget comes to for a remote cover.
  static const int _maxPixels = 480 * 720;

  /// A hash of the length and of some 256 bytes spread over [bytes]. Hashing
  /// a multi-megabyte cover whole on every build of every tile would cost
  /// more than the decode it saves; a new cover that keeps the length and all
  /// of those bytes of the old one is not a case worth that.
  static int _fingerprintOf(Uint8List bytes) {
    final step = bytes.length <= 256 ? 1 : bytes.length ~/ 256;
    var hash = bytes.length;
    for (var i = 0; i < bytes.length; i += step) {
      hash = Object.hash(hash, bytes[i]);
    }
    return hash;
  }

  /// Scales a cover down to [_maxPixels], keeping its shape; a smaller one is
  /// left as it is.
  static ui.TargetImageSize _targetSize(int width, int height) {
    final pixels = width * height;
    if (pixels <= _maxPixels) return const ui.TargetImageSize();
    final scale = math.sqrt(_maxPixels / pixels);
    return ui.TargetImageSize(
      width: math.max(1, (width * scale).round()),
      height: math.max(1, (height * scale).round()),
    );
  }

  @override
  Future<Object> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<Object>(_key);

  @override
  ImageStreamCompleter loadImage(Object key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(
        codec: ui.ImmutableBuffer.fromUint8List(bytes)
            .then((buffer) => decode(buffer, getTargetSize: _targetSize)),
        scale: 1,
        debugLabel: 'CustomCoverImage($id)',
      );

  @override
  bool operator ==(Object other) =>
      other is CustomCoverImage && other._key == _key;

  @override
  int get hashCode => _key.hashCode;

  @override
  String toString() => 'CustomCoverImage($id, ${bytes.length} bytes)';
}

/// Handles a long-press or secondary tap on a library entry.
///
/// Toggles long-press selection mode on the first activation, then simply
/// toggles the individual entry on subsequent taps.
void handleLongOrSecondaryTap(bool isLongPressed, WidgetRef ref, Manga entry) {
  ref.read(mangasListStateProvider.notifier).update(entry);
  if (!isLongPressed) {
    selectionHaptic();
    ref.read(isLongPressedStateProvider.notifier).update(!isLongPressed);
  }
}

/// Handles a primary tap on a library entry.
///
/// In selection mode ([isLongPressed]) it toggles the entry. Otherwise it
/// navigates to the reader and refreshes the library providers on return.
Future<void> onTapEntry({
  required bool isLongPressed,
  required WidgetRef ref,
  required BuildContext context,
  required Manga entry,
}) async {
  if (isLongPressed) {
    ref.read(mangasListStateProvider.notifier).update(entry);
    return;
  }

  final isLocalArchive = entry.isLocalArchive ?? false;
  await pushToMangaReaderDetail(
    ref: ref,
    archiveId: isLocalArchive ? entry.id : null,
    context: context,
    lang: entry.lang ?? '',
    mangaM: entry,
    source: entry.source ?? '',
    sourceId: entry.sourceId,
  );
}

/// The badges at the top of a library cover: Local, the number of
/// downloaded chapters, and the number of unread ones, each in its own
/// status colour. Renders nothing when there is nothing to count, so a cover
/// never carries an empty "0".
class LibraryBadgeWidget extends ConsumerWidget {
  final Manga entry;
  final bool showLocal;
  final bool showDownloaded;
  final Settings settings;

  const LibraryBadgeWidget({
    super.key,
    required this.entry,
    required this.showLocal,
    required this.showDownloaded,
    required this.settings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLocalArchive = entry.isLocalArchive ?? false;
    final hasLocal = showLocal && isLocalArchive;

    int downloadCount = 0;
    if (showDownloaded) {
      final downloadedIds =
          ref.watch(downloadedChapterIdsProvider).asData?.value ??
          const <int>{};
      for (final c in entry.chapters) {
        if (c.id != null && downloadedIds.contains(c.id)) {
          downloadCount++;
        }
      }
    }

    // Scanlator-aware: the badge count respects the per-manga scanlator filter.
    final unreadCount = entry.unreadChaptersCount(settings);

    final koharuSettings = isDesktop && entry.itemType == ItemType.manga
        ? ref.watch(koharuSettingsProvider).asData?.value
        : null;
    final koharuProject =
        (koharuSettings?.enabled == true &&
            koharuSettings?.showLibraryBadges == true)
        ? watchMatchedKoharuProject(ref, entry)
        : null;

    if (!hasLocal &&
        downloadCount == 0 &&
        unreadCount == 0 &&
        koharuProject == null) {
      return const SizedBox.shrink();
    }

    final c = context.shiori.color;
    final koharuTone = koharuProject == null
        ? null
        : koharuProject.lastRun?.isFailed == true
        ? c.error
        : koharuProject.isExported && !koharuProject.hasUnexportedChanges
        ? c.completed
        : koharuProject.hasAnyTranslation
        ? EntryBadgeChip.accent(context)
        : null;

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        if (hasLocal) EntryBadgeChip(label: context.l10n.local),
        if (downloadCount > 0)
          EntryBadgeChip(label: downloadCount.toString(), tone: c.downloaded),
        if (unreadCount > 0)
          EntryBadgeChip(label: unreadCount.toString(), tone: c.unread),
        if (koharuProject != null)
          EntryBadgeChip(
            label: koharuProject.shortBadgeLabel,
            tone: koharuTone,
            strong: koharuProject.isOpenInKoharu,
          ),
      ],
    );
  }
}

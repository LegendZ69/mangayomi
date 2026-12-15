import 'package:collection/collection.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/utils/chapter_recognition.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/repositories/update_repository.dart';
import 'package:mangayomi/services/chapter_cache.dart';
import 'package:mangayomi/services/downloaded_chapter.dart';
import 'package:mangayomi/services/get_detail.dart';
import 'package:mangayomi/services/http/loopback_cover_recovery.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';
import 'package:mangayomi/utils/fetch_interval.dart';
import 'package:mangayomi/utils/utils.dart';
import 'package:mangayomi/utils/error_toast.dart';
import 'package:mangayomi/utils/localized_message.dart';
import 'package:shiori/shiori.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';
part 'update_manga_detail_providers.g.dart';

/// The series' source is not installed (or is disabled), so it cannot be
/// refreshed. Its message is what Update errors shows for the entry.
class SourceNotInstalledException implements Exception {
  const SourceNotInstalledException();

  @override
  String toString() => localizedMessage((l10n) => l10n.source_not_added);
}

@riverpod
Future<dynamic> updateMangaDetail(
  Ref ref, {
  required int? mangaId,
  required bool isInit,
  bool showToast = true,
}) async {
  String? errorDetail;
  try {
    final initialManga = mangaRepository.findById(mangaId!);
    if (initialManga == null) return;
    var manga = initialManga;

    manga.chapters.loadSync();

    if ((manga.isLocalArchive ?? false) ||
        (manga.chapters.isNotEmpty && isInit)) {
      return;
    }
    final source = getSource(
      manga.lang!,
      manga.source!,
      manga.sourceId,
      installedOnly: true,
    );
    if (source == null) {
      // On first open the detail page says the source is missing itself.
      if (isInit) return;
      // A library update counts a normal return as success: the series would
      // silently stop getting chapters and never reach Update errors, the
      // list kept so such entries can be migrated away.
      if (!showToast) throw const SourceNotInstalledException();
      // Not a fault of the app, so not recorded as one.
      botToast(
        const SourceNotInstalledException().toString(),
        tone: ShioriToastTone.warning,
        second: 3,
      );
      return;
    }
    errorDetail =
        'Source: ${source.name} (${source.lang}, ${source.sourceCodeLanguage.name})';
    final requestedLink = manga.link;
    final requestedSourceId = manga.sourceId;
    final requestedSource = manga.source;
    final requestedLang = manga.lang;
    final requestedItemType = manga.itemType;

    final getManga = await ref.read(
      getDetailProvider(url: manga.link!, source: source).future,
    );

    final genre =
        getManga.genre
            ?.map((e) => e.toString().trim())
            .toList()
            .toSet()
            .toList() ??
        [];

    final imgUrl = getManga.imageUrl.trimmedOrDefault(manga.imageUrl);
    final now = DateTime.now().millisecondsSinceEpoch;

    manga
      ..imageUrl = imgUrl == null
          ? null
          : imgUrl.startsWith('http')
          ? imgUrl
          : '${source.baseUrl ?? ''}/${imgUrl.getUrlWithoutDomain}'
      ..name = getManga.name.trimmedOrDefault(manga.name)
      ..genre = (genre.isEmpty ? null : genre) ?? manga.genre ?? []
      ..author = getManga.author.trimmedOrDefault(manga.author) ?? ""
      ..artist = getManga.artist.trimmedOrDefault(manga.artist) ?? ""
      ..status = getManga.status == Status.unknown
          ? manga.status
          : getManga.status ?? Status.unknown
      ..description =
          getManga.description.trimmedOrDefault(manga.description) ?? ""
      ..link = getManga.link.trimmedOrDefault(manga.link)
      ..source = manga.source
      ..lang = manga.lang
      ..itemType = source.itemType
      ..lastUpdate = now
      ..updatedAt = now;

    final chaps = getManga.chapters;

    final metadata = manga;
    final aliases = <int, Chapter>{};
    await mangaRepository.writeTransactionAsync(() async {
      // Reading, another refresh, or source migration may have changed the
      // stored objects while the network request was in flight.
      final current = await mangaRepository.findByIdAsync(mangaId);
      if (current == null ||
          current.link != requestedLink ||
          current.sourceId != requestedSourceId ||
          current.source != requestedSource ||
          current.lang != requestedLang ||
          current.itemType != requestedItemType) {
        return;
      }
      final originalChapters = await chapterRepository.getAllByMangaIds([
        mangaId,
      ]);
      final recognition = ChapterRecognition();
      final incomingUrls = <String>{};
      final incomingCountsForCurrentName = <String, int>{};
      if (chaps != null) {
        final currentName = current.name ?? '';
        for (final chap in chaps) {
          final u = chap.url?.trim();
          if (u == null || u.isEmpty) continue;
          final urlKey = u.getUrlWithoutDomain;
          if (!incomingUrls.add(urlKey)) continue;
          if (chap.name != null) {
            final key = recognition.chapterIdentityKey(
              currentName,
              chap.name!,
              chap.scanlator ?? '',
            );
            if (key != null) {
              incomingCountsForCurrentName[key] =
                  (incomingCountsForCurrentName[key] ?? 0) + 1;
            }
          }
        }
      }
      final consolidated = await chapterRepository.consolidateDuplicatesAsync(
        originalChapters,
        mangaName: current.name ?? '',
        now: now,
        isScheduled: isDownloadScheduled,
        resolveDirectories: downloadedMangaDirectories,
        liveUrls: incomingUrls,
        ambiguousLabels: {
          for (final entry in incomingCountsForCurrentName.entries)
            if (entry.value > 1) entry.key,
        },
      );
      aliases.addAll(consolidated.canonicalById);
      // Sync keeps whichever copy of a row has the newest updatedAt. Stamping
      // an unchanged row on every refresh would make this device's copy, with
      // read state or library flags another device has since changed, win.
      List<Object?> synced(Manga m) => [
        m.imageUrl,
        m.name,
        m.genre,
        m.author,
        m.artist,
        m.status,
        m.description,
        m.link,
        m.itemType,
      ];
      final before = synced(current);
      current
        ..imageUrl = metadata.imageUrl
        // Storage paths include the work/chapter labels. Metadata changes must
        // not strand completed archives or partial download folders.
        ..name = consolidated.storageIds.isNotEmpty
            ? current.name
            : metadata.name
        ..genre = metadata.genre
        ..author = metadata.author
        ..artist = metadata.artist
        ..status = metadata.status
        ..description = metadata.description
        ..link = metadata.link
        ..itemType = metadata.itemType
        ..lastUpdate = now;
      if (!const DeepCollectionEquality().equals(before, synced(current))) {
        current.updatedAt = now;
      }
      manga = current;
      final savedMangaId = await mangaRepository.putAsync(manga);

      if (chaps == null || chaps.isEmpty) return;

      final existingChapters = consolidated.chapters;
      final mangaName = manga.name ?? '';

      // Season and episode together, never the episode alone. The episode
      // alone makes season 2 episode 1 the same chapter as season 1 episode 1,
      // so whichever arrives second is dropped before it reaches the library
      // and a two season show displays one season.
      //
      // Not parseChapterNumber either: that truncates, so 12, 12.1 and 12.5
      // all answer 12 and two of the three are dropped the same way.
      String? identityOf(Chapter c, {bool withScanlator = true}) {
        if (c.name == null) return null;
        return recognition.chapterIdentityKey(
          mangaName,
          c.name!,
          withScanlator ? (c.scanlator ?? '') : null,
        );
      }

      // Deduplicate the source response by domain-less URL only. Two distinct
      // URLs returned together by the source are distinct chapters (e.g.
      // multi-part releases whose naming scheme collides on the parsed key)
      // and must never be dropped against each other.
      final incoming =
          <
            ({
              MChapter chap,
              String url,
              String urlKey,
              String? compositeKey,
              String? episodeKey,
            })
          >[];
      final seenUrls = <String>{};
      final incomingCompositeCounts = <String, int>{};
      for (final chap in chaps) {
        final url = chap.url?.trim();
        if (url == null || url.isEmpty) continue;
        final urlKey = url.getUrlWithoutDomain;
        if (!seenUrls.add(urlKey)) continue;
        final compositeKey = chap.name == null
            ? null
            : recognition.chapterIdentityKey(
                mangaName,
                chap.name!,
                chap.scanlator ?? '',
              );
        final episodeKey = chap.name == null
            ? null
            : recognition.chapterIdentityKey(mangaName, chap.name!);
        if (compositeKey != null) {
          incomingCompositeCounts[compositeKey] =
              (incomingCompositeCounts[compositeKey] ?? 0) + 1;
        }
        incoming.add((
          chap: chap,
          url: url,
          urlKey: urlKey,
          compositeKey: compositeKey,
          episodeKey: episodeKey,
        ));
      }

      final existingByUrl = <String, Chapter>{};
      final existingByComposite = <String, Map<int, Chapter>>{};
      for (final c in originalChapters) {
        final candidate = consolidated.canonicalById[c.id] ?? c;
        final u = c.url?.trim();
        final urlKey = (u == null || u.isEmpty) ? null : u.getUrlWithoutDomain;
        final compositeKey = identityOf(c);

        if (urlKey != null) {
          final prior = existingByUrl[urlKey];
          if (prior == null) {
            existingByUrl[urlKey] = candidate;
          } else {
            final priorHasState =
                (prior.isRead ?? false) ||
                (prior.lastPageRead ?? '').isNotEmpty;
            existingByUrl[urlKey] = priorHasState ? prior : candidate;
          }
        }
        if (compositeKey != null && candidate.id != null) {
          existingByComposite.putIfAbsent(
            compositeKey,
            () => {},
          )[candidate.id!] = candidate;
        }
      }

      // Existing chapters whose URL is still present in this response are
      // accounted for by URL match and cannot be claimed via composite-key
      // fallback by another URL in the same response.
      final claimedExistingIds = <int>{
        for (final item in incoming) ?existingByUrl[item.urlKey]?.id,
      };

      // Keyed without the scanlator, tracking which scanlators have read each
      // episode key: read state carries across different scanlators, never
      // from a sibling part of the same scanlator that shared a key.
      final readScanlatorsByEpisode = <String, Set<String>>{};
      for (final c in existingChapters) {
        if (!(c.isRead ?? false)) continue;
        final key = identityOf(c, withScanlator: false);
        if (key != null) {
          readScanlatorsByEpisode
              .putIfAbsent(key, () => <String>{})
              .add(c.scanlator ?? '');
        }
      }

      final newChapters = <Chapter>[];
      final chaptersToUpdate = <Chapter>[];

      for (final item in incoming) {
        final chap = item.chap;
        final url = item.url;
        final key = item.urlKey;
        final compositeKey = item.compositeKey;
        final episodeKey = item.episodeKey;

        var existing = existingByUrl[key];
        if (existing == null &&
            compositeKey != null &&
            incomingCompositeCounts[compositeKey] == 1) {
          final candidates = existingByComposite[compositeKey]?.values
              .where((c) => !claimedExistingIds.contains(c.id))
              .toList();
          if (candidates != null && candidates.length == 1) {
            existing = candidates.single;
            claimedExistingIds.add(existing.id!);
          }
        }

        if (existing == null) {
          final scanlator = chap.scanlator ?? '';
          final readScanlators = episodeKey == null
              ? null
              : readScanlatorsByEpisode[episodeKey];
          final alreadyRead =
              readScanlators != null &&
              (compositeKey == null ||
                  incomingCompositeCounts[compositeKey] == 1) &&
              readScanlators.any((s) => s != scanlator);

          final newChapter = Chapter(
            name: chap.name!,
            url: url,
            dateUpload: chap.dateUpload == null
                ? now.toString()
                : chap.dateUpload.toString(),
            scanlator: scanlator,
            mangaId: savedMangaId,
            updatedAt: now,
            isFiller: chap.isFiller,
            thumbnailUrl: chap.thumbnailUrl,
            description: chap.description,
            downloadSize: chap.downloadSize,
            duration: chap.duration,
          )..manga.value = manga;

          if (alreadyRead) {
            newChapter.isRead = alreadyRead;
            newChapter.lastPageRead = "1";
          }

          newChapters.add(newChapter);
        } else {
          final active =
              consolidated.activeIds.contains(existing.id) ||
              isDownloadScheduled(existing.id);
          final stored =
              consolidated.storageIds.contains(existing.id) || active;
          if (!active && existing.url != url) {
            ChapterCache().remove(existing);
          }
          // Only a changed row is written and stamped, for the same reason as
          // the series above: a restamped chapter would sync its stale read
          // state over progress made on another device.
          List<Object?> fromSource(Chapter c) => [
            c.name,
            c.url,
            c.scanlator,
            c.isFiller,
            c.thumbnailUrl,
            c.description,
            c.downloadSize,
            c.duration,
          ];
          final before = fromSource(existing);
          existing
            ..name = stored ? existing.name : chap.name
            ..url = active ? existing.url : url
            ..scanlator = stored ? existing.scanlator : chap.scanlator
            ..isFiller = chap.isFiller
            ..thumbnailUrl = chap.thumbnailUrl
            ..description = chap.description
            ..downloadSize = chap.downloadSize
            ..duration = chap.duration;
          if (!const ListEquality<Object?>().equals(
            before,
            fromSource(existing),
          )) {
            existing.updatedAt = now;
            chaptersToUpdate.add(existing);
          }
        }
      }

      if (chaptersToUpdate.isNotEmpty) {
        await chapterRepository.putAllAsync(chaptersToUpdate);
      }
      if (consolidated.updates.isNotEmpty) {
        for (final update in consolidated.updates) {
          update.chapterName = update.chapter.value?.name;
        }
        await updateRepository.putAllAsync(consolidated.updates);
      }

      if (newChapters.isNotEmpty) {
        final hasExisting = existingChapters.isNotEmpty;

        final orderedNew = newChapters.reversed.toList();

        for (final chap in orderedNew) {
          chap.manga.value = manga;
        }

        await chapterRepository.putAllAsync(orderedNew);
        for (final chap in orderedNew) {
          await chap.manga.save();
        }

        final updatesToInsert = <Update>[];
        for (final chap in orderedNew) {
          if (hasExisting && !(chap.isRead ?? false)) {
            updatesToInsert.add(
              Update(
                mangaId: savedMangaId,
                chapterName: chap.name,
                date: now.toString(),
                updatedAt: now,
              )..chapter.value = chap,
            );
          }
        }

        if (updatesToInsert.isNotEmpty) {
          await updateRepository.putAllAsync(updatesToInsert);
          for (final upd in updatesToInsert) {
            await upd.chapter.save();
          }
        }
      }

      final allChapters = newChapters.isEmpty
          ? existingChapters
          : [...existingChapters, ...newChapters];
      if (allChapters.isNotEmpty) {
        final interval = FetchInterval.calculateInterval(allChapters);
        manga
          ..id = savedMangaId
          ..smartUpdateDays = interval;
        await mangaRepository.putAsync(manga);
      }
    }, afterCommit: () => chapterRepository.publishAliases(aliases));
    // Cache loopback extension-server covers on disk while the proxy token is
    // live, so background library updates do not leave covers un-cached across
    // server restarts.
    LoopbackCoverRecovery.precacheCoverIfLoopback(metadata.imageUrl);
  } catch (e, s) {
    if (showToast) {
      toastError(e, stack: s, source: 'updateMangaDetail', detail: errorDetail);
    } else {
      rethrow;
    }
  }
}

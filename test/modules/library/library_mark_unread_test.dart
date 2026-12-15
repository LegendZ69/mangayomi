import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/modules/anime/providers/anime_player_controller_provider.dart';
import 'package:mangayomi/modules/library/providers/library_state_provider.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';

/// Marking an entry unread from the library has to put its chapters back to
/// no progress: a finished episode's position is its end.
void main() {
  late Directory directory;
  late ProviderContainer container;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('library_mark_unread');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema, SettingsSchema, SourceSchema, TrackSchema],
      directory: directory.path,
      name: 'mark_unread_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()..id = 227));
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// A library entry with one chapter, finished or left partway.
  Chapter entry(
    ItemType itemType, {
    required bool isRead,
    required String lastPageRead,
    String? duration,
  }) {
    final manga = Manga(
      source: 'Source',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: null,
      lang: 'en',
      link: '/${itemType.name}',
      name: itemType.name,
      status: Status.ongoing,
      description: '',
      sourceId: 1,
      favorite: true,
      itemType: itemType,
    );
    final chapter = Chapter(
      mangaId: null,
      name: 'Episode 1',
      isRead: isRead,
      lastPageRead: lastPageRead,
      duration: duration,
    );
    isar.writeTxnSync(() {
      isar.mangas.putSync(manga);
      chapter
        ..mangaId = manga.id
        ..manga.value = manga;
      isar.chapters.putSync(chapter);
      chapter.manga.saveSync();
    });
    return chapter;
  }

  Future<Chapter> mark(Chapter chapter, {required bool asRead}) async {
    container
        .read(
          mangasSetIsReadStateProvider(
            mangaIds: {chapter.mangaId!},
            markAsRead: asRead,
          ).notifier,
        )
        .set();
    // set() queues its write without awaiting it.
    await chapterRepository.writeTransaction(() {});
    return isar.chapters.getSync(chapter.id!)!;
  }

  test('a finished episode marked unread starts over', () async {
    final episode = entry(
      ItemType.anime,
      isRead: true,
      lastPageRead: '1440000',
      duration: '1440000',
    );

    final saved = await mark(episode, asRead: false);

    expect(saved.isRead, isFalse);
    expect(saved.lastPageRead, '1');
    expect(
      container
          .read(animeStreamControllerProvider(episode: saved).notifier)
          .getCurrentPosition(),
      const Duration(milliseconds: 1),
    );
  });

  test('an episode seen at 90 % and marked unread starts over too', () async {
    final episode = entry(
      ItemType.anime,
      isRead: true,
      lastPageRead: '1296000',
      duration: '1440000',
    );

    expect((await mark(episode, asRead: false)).lastPageRead, '1');
  });

  test('a manga chapter left on a page loses it when marked unread', () async {
    final chapter = entry(ItemType.manga, isRead: false, lastPageRead: '12');

    expect((await mark(chapter, asRead: false)).lastPageRead, '1');
  });

  test('a novel chapter goes back to its start, not to its end', () async {
    // A novel stores how far down the chapter the reader is, 0 to 1: "1"
    // would open it at the end.
    final chapter = entry(ItemType.novel, isRead: true, lastPageRead: '0.97');

    final saved = await mark(chapter, asRead: false);

    expect(saved.isRead, isFalse);
    expect(double.tryParse(saved.lastPageRead!) ?? 0, 0);
  });

  test('marking as read still resets the position', () async {
    final chapter = entry(ItemType.manga, isRead: false, lastPageRead: '12');

    final saved = await mark(chapter, asRead: true);

    expect(saved.isRead, isTrue);
    expect(saved.lastPageRead, '1');
  });

  group('an unseen episode already saved at its end', () {
    Duration positionOf(Chapter episode) => container
        .read(animeStreamControllerProvider(episode: episode).notifier)
        .getCurrentPosition();

    test('starts over instead of opening where it completes at once', () {
      // What the library left behind before, and what a sync or a restore
      // can still bring.
      final episode = entry(
        ItemType.anime,
        isRead: false,
        lastPageRead: '1440000',
        duration: '1440000',
      );

      expect(positionOf(episode), Duration.zero);
    });

    test('an episode stopped earlier still resumes there', () {
      final episode = entry(
        ItemType.anime,
        isRead: false,
        lastPageRead: '600000',
        duration: '1440000',
      );

      expect(positionOf(episode), const Duration(minutes: 10));
    });

    test('a duration the source gave in its own unit does not reset it', () {
      // A refresh of the entry stores what the source reports, here seconds:
      // every position would be past it.
      final episode = entry(
        ItemType.anime,
        isRead: false,
        lastPageRead: '600000',
        duration: '1440',
      );

      expect(positionOf(episode), const Duration(minutes: 10));
    });

    test('a position without a known duration is kept', () {
      final episode = entry(
        ItemType.anime,
        isRead: false,
        lastPageRead: '600000',
      );

      expect(positionOf(episode), const Duration(minutes: 10));
    });
  });
}

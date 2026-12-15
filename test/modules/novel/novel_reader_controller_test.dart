import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/track.dart';
import 'package:mangayomi/models/track_preference.dart';
import 'package:mangayomi/modules/novel/novel_reader_controller_provider.dart';
import 'package:mangayomi/providers/track_providers.dart';
import 'package:mangayomi/providers/track_state_providers.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

import 'novel_reader_fixture.dart';

/// Records what the reader sends instead of asking a tracker.
class _RecordingSync extends TrackerSync {
  _RecordingSync(this.sent);
  final List<int?> sent;

  @override
  Future<void> update(Track track, ItemType itemType) async =>
      sent.add(track.lastChapterRead);
}

void main() {
  // Each group opens its own database: the place in the fixture's, the
  // trackers in one that also holds them.
  group('the place it keeps', () {
    final fixture = NovelReaderFixture()..register();

    Future<void> leaveAt(double offset, double maxOffset) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final provider = novelReaderControllerProvider(chapter: fixture.chapter);
      container.listen(provider, (_, _) {});
      await container
          .read(provider.notifier)
          .setChapterOffset(offset, maxOffset, true);
    }

    test('a read chapter left near its start stays read', () async {
      fixture.seed(read: true, lastPageRead: '1.0');

      await leaveAt(10, 100);

      expect(fixture.chapter.isRead, isTrue);
      expect(fixture.chapter.lastPageRead, '0.1');
    });

    test('an unread chapter left near its end is read', () async {
      fixture.seed(read: false, lastPageRead: '0.2');

      await leaveAt(95, 100);

      expect(fixture.chapter.isRead, isTrue);
    });

    test('an unread chapter left midway keeps its place, unread', () async {
      fixture.seed(read: false, lastPageRead: '0.2');

      await leaveAt(60, 100);

      expect(fixture.chapter.isRead, isFalse);
      expect(fixture.chapter.lastPageRead, '0.6');
    });

    test(
      'a bookmark set from the chapter list outlives the reader\'s save',
      () async {
        fixture.seed(read: false, lastPageRead: '0.2');
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final provider = novelReaderControllerProvider(
          chapter: fixture.chapter,
        );
        container.listen(provider, (_, _) {});
        final controller = container.read(provider.notifier);
        // The reader holds its copy from here on.
        expect(controller.chapter.isBookmarked, isFalse);

        // The chapter list's own copy, loaded when the reader opened.
        final listed = fixture.chapter;
        await chapterRepository.setBookmarked(listed.id!, true);
        await controller.setChapterOffset(60, 100, true);

        expect(fixture.chapter.isBookmarked, isTrue);
        expect(fixture.chapter.lastPageRead, '0.6');
      },
    );
  });

  group('the controller and the trackers', () {
    late Directory directory;
    late Isar db;
    late Chapter chapter;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      try {
        await Isar.initializeIsarCore(download: true);
      } finally {
        HttpOverrides.global = previous;
      }
    });

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('novel-controller-');
      db = await Isar.open(
        [
          MangaSchema,
          ChapterSchema,
          SettingsSchema,
          SourceSchema,
          TrackSchema,
          TrackPreferenceSchema,
        ],
        directory: directory.path,
        name: 'novel_controller',
      );
      app.isar = db;
      db.writeTxnSync(() {
        db.settings.putSync(Settings());
        final manga = Manga(
          id: 1,
          name: 'Fixture',
          sourceId: 1,
          source: 'Fixture',
          lang: 'en',
          link: '/work',
          author: '',
          artist: '',
          genre: [],
          imageUrl: '',
          status: Status.ongoing,
          description: '',
          favorite: true,
          itemType: ItemType.novel,
        );
        db.mangas.putSync(manga);
        chapter = Chapter(
          id: 10,
          mangaId: 1,
          name: 'Chapter 5',
          url: '/chapter/5',
        )..manga.value = manga;
        db.chapters.putSync(chapter);
        chapter.manga.saveSync();
        db.trackPreferences.putSync(TrackPreference(syncId: 1));
        db.tracks.putSync(
          Track(
            mangaId: 1,
            syncId: 1,
            lastChapterRead: 4,
            totalChapter: 20,
            status: TrackStatus.reading,
            itemType: ItemType.novel,
          ),
        );
      });
    });

    tearDown(() async {
      await dbWriteQueue.run(() {});
      await db.close(deleteFromDisk: true);
      await directory.delete(recursive: true);
    });

    test(
      'the controller outlives the frame after the reader reads it',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final provider = novelReaderControllerProvider(chapter: chapter);

        // As the reader does in initState: a read, nothing listening.
        final controller = container.read(provider.notifier);
        await container.pump();

        // Disposed here, it would have released its retain on the chapter, and
        // consolidation could delete the row the reader saves on closing.
        expect(container.exists(provider), isTrue);

        // The reader closes the link in dispose(), after its last save.
        controller.keepAliveLink!.close();
        await container.pump();
        expect(container.exists(provider), isFalse);
      },
    );

    group('finishing the chapter', () {
      late List<int?> sent;
      late ProviderContainer container;

      setUp(() {
        sent = [];
        container = ProviderContainer(
          overrides: [
            updateProgressAfterReadingStateProvider.overrideWithValue(true),
            trackerSyncProvider.overrideWith(() => _RecordingSync(sent)),
          ],
        );
        addTearDown(container.dispose);
      });

      test('sends the chapter to the trackers', () async {
        final controller = container.read(
          novelReaderControllerProvider(chapter: chapter).notifier,
        );

        await controller.setChapterOffset(95, 100, true);
        // The save goes through the write queue.
        await dbWriteQueue.run(() {});

        expect(db.chapters.getSync(10)!.isRead, isTrue);
        expect(sent, [5]);
      });

      test('sends it once, not on every later page turn', () async {
        final controller = container.read(
          novelReaderControllerProvider(chapter: chapter).notifier,
        );

        await controller.setChapterOffset(95, 100, true);
        await controller.setChapterOffset(100, 100, true);

        expect(sent, [5]);
      });

      test('sends nothing before the end', () async {
        final controller = container.read(
          novelReaderControllerProvider(chapter: chapter).notifier,
        );

        await controller.setChapterOffset(40, 100, true);
        await dbWriteQueue.run(() {});

        expect(db.chapters.getSync(10)!.isRead, isFalse);
        expect(sent, isEmpty);
      });
    });
  });
}

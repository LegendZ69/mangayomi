import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart' as app;
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/history.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/reader_common/mixins/chapter_controller_mixin.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';

/// The mixin on its own, holding [chapter] as a reader's controller does.
class _Controller with ChapterControllerMixin {
  _Controller(this.chapter);

  @override
  final Chapter chapter;
}

/// The history a reader writes, and the series it writes it on.
void main() {
  late Directory directory;
  late Isar db;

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
    directory = await Directory.systemTemp.createTemp('chapter-controller-');
    db = await Isar.open(
      [MangaSchema, ChapterSchema, SettingsSchema, SourceSchema, HistorySchema],
      directory: directory.path,
      name: 'chapter_controller',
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
        description: 'Before the update',
        favorite: true,
        itemType: ItemType.manga,
      );
      db.mangas.putSync(manga);
      for (final id in [5, 6]) {
        final chapter = Chapter(
          id: id,
          mangaId: 1,
          name: 'Chapter $id',
          url: '/chapter/$id',
        )..manga.value = manga;
        db.chapters.putSync(chapter);
        chapter.manga.saveSync();
      }
    });
  });

  tearDown(() async {
    await db.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  /// A controller on chapter [id], with its series loaded as a reader's is
  /// when it opens.
  _Controller open(int id) {
    final controller = _Controller(chapterRepository.getById(id));
    controller.getManga();
    return controller;
  }

  test('each chapter knows its neighbours from one list', () {
    final first = open(5), last = open(6);

    expect((first.hasPreviousChapter, first.hasNextChapter), (false, true));
    expect((last.hasPreviousChapter, last.hasNextChapter), (true, false));
    expect(first.getNextChapter().id, 6);
    expect(last.getPrevChapter().id, 5);
    expect(first.getChapterIndex(), (0, true));
    expect(() => last.getNextChapter(), throwsRangeError);
  });

  test('the series changed while reading is not put back', () async {
    final controller = open(5);
    db.writeTxnSync(() {
      db.mangas.putSync(db.mangas.getSync(1)!..description = 'Updated');
    });

    await controller.setHistoryUpdate();

    final stored = db.mangas.getSync(1)!;
    expect(stored.description, 'Updated');
    expect(stored.lastRead, greaterThan(0));
  });

  test('a reader replaced by the next chapter leaves history on it', () async {
    final previous = open(5);
    final next = open(6);

    await next.setHistoryUpdate(elapsedSeconds: 10);
    await previous.setHistoryUpdate(elapsedSeconds: 30, moveToChapter: false);

    final history = db.historys.where().findFirstSync()!;
    expect(history.chapterId, 6);
    expect(history.readingTimeSeconds, 40);
  });
}

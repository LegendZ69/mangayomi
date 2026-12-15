import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/modules/history/providers/isar_providers.dart';

void main() {
  late Directory directory;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('update_stream');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema, UpdateSchema],
      directory: directory.path,
      name: 'update_stream_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Future<Manga> addManga(String name) async {
    final manga = Manga(
      source: 'test',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: '',
      lang: 'en',
      link: '/$name',
      name: name,
      status: Status.unknown,
      description: '',
      sourceId: 1,
    );
    await isar.writeTxn(() => isar.mangas.put(manga));
    return manga;
  }

  Future<void> addUpdate(Manga manga) => isar.writeTxn(() async {
    final chapter = Chapter(mangaId: manga.id, name: 'Chapter 1');
    await isar.chapters.put(chapter);
    final update = Update(
      mangaId: manga.id,
      chapterName: chapter.name,
      date: '1',
    );
    await isar.updates.put(update);
    update.chapter.value = chapter;
    await update.chapter.save();
  });

  // The Updates tab stays mounted for the whole session, so its stream has
  // to follow series added after it first listened.
  test('updates of a series added after the first listen show up', () async {
    final first = await addManga('First');
    await addUpdate(first);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final emissions = StreamController<List<Update>>.broadcast();
    addTearDown(emissions.close);
    final firstData = emissions.stream.first;
    container.listen(getAllUpdateStreamProvider(itemType: ItemType.manga), (
      _,
      next,
    ) {
      if (next.hasValue) emissions.add(next.requireValue);
    }, fireImmediately: true);
    await firstData.timeout(const Duration(seconds: 5));

    // The series is opened (its row created) well before a library update
    // finds chapters for it; give the id watch time to see it.
    final later = await addManga('Later');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final withLater = emissions.stream.firstWhere(
      (updates) => updates.any((u) => u.mangaId == later.id),
    );
    await addUpdate(later);

    final updates = await withLater.timeout(const Duration(seconds: 5));
    expect(
      updates.map((u) => u.mangaId),
      unorderedEquals([first.id, later.id]),
    );
  });
}

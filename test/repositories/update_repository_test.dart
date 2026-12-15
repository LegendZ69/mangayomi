import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/update.dart';
import 'package:mangayomi/repositories/update_repository.dart';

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
    directory = Directory.systemTemp.createTempSync('update_repository');
    isar = await Isar.open(
      [UpdateSchema, ChapterSchema, MangaSchema],
      directory: directory.path,
      name: 'update_repository_${directory.path.hashCode}',
    );
    await isar.writeTxn(
      () => isar.updates.putAll([
        Update(mangaId: 1, chapterName: 'Chapter 1', date: '0'),
        Update(mangaId: 2, chapterName: 'Chapter 1', date: '0'),
      ]),
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  // An item type with no series, or a search that matches none, gives no id:
  // the Updates tab then listed every update of every type.
  test('no series ids watch no updates', () async {
    expect(await updateRepository.watchByMangaIds(const []).first, isEmpty);
    expect(updateRepository.countByMangaIds(const []), 0);
  });

  test('the updates of the given series only', () async {
    final updates = await updateRepository.watchByMangaIds(const [2]).first;
    expect(updates.map((u) => u.mangaId), [2]);
    expect(updateRepository.countByMangaIds(const [1, 2]), 2);
  });
}

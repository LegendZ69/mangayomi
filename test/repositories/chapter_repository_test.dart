import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';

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
    directory = Directory.systemTemp.createTempSync('chapter_repository');
    isar = await Isar.open(
      [MangaSchema, ChapterSchema],
      directory: directory.path,
      name: 'chapter_repository_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  // Read through the mangaId index for the calendar, read or not.
  test('the latest chapter is the series\' own newest upload', () async {
    await isar.writeTxn(() async {
      await isar.chapters.putAll([
        Chapter(mangaId: 1, name: 'Old', dateUpload: '1000')..isRead = true,
        Chapter(mangaId: 1, name: 'New', dateUpload: '3000')..isRead = null,
        Chapter(mangaId: 1, name: 'Middle', dateUpload: '2000'),
        // Another series' newer chapter is not this one's.
        Chapter(mangaId: 2, name: 'Other', dateUpload: '9000'),
      ]);
    });

    expect(chapterRepository.findLatestByMangaId(1)?.name, 'New');
    expect(chapterRepository.findLatestByMangaId(2)?.name, 'Other');
    expect(chapterRepository.findLatestByMangaId(3), isNull);
    expect(chapterRepository.findLatestByMangaId(null), isNull);
  });
}

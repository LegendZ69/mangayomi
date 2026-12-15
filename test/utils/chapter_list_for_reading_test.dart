import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/download.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/extensions/manga_extensions.dart';

void main() {
  late Directory directory;
  late Manga manga;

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

  /// Chapters 1 to 4 of a series, chapter 2 in two copies (scanlators A and
  /// B), chapters 1 and 3 read, and the unread filter on when [unreadOnly].
  /// [rows] (name, scanlator, read) replaces those chapters.
  Future<void> seed(
    void Function(Settings) configure, {
    bool unreadOnly = false,
    List<(String, String, bool)>? rows,
  }) async {
    manga = Manga(
      source: 'test',
      author: '',
      artist: '',
      genre: const [],
      imageUrl: '',
      lang: 'en',
      link: '/test',
      name: 'Test',
      status: Status.ongoing,
      description: '',
      sourceId: 1,
    );
    final chapters = [
      for (final (name, scanlator, read)
          in rows ??
              [
                ('Chapter 1', 'A', true),
                ('Chapter 2', 'A', false),
                ('Chapter 2', 'B', false),
                ('Chapter 3', 'B', true),
                ('Chapter 4', 'B', false),
              ])
        Chapter(
          mangaId: 1,
          name: name,
          url: '/$name/$scanlator',
          scanlator: scanlator,
          isRead: read,
          dateUpload: '1700000000000',
        ),
    ];
    await isar.writeTxn(() async {
      final settings = Settings();
      if (unreadOnly) {
        settings.chapterFilterUnreadList = [
          ChapterFilterUnread(mangaId: 1, type: 1),
        ];
      }
      configure(settings);
      await isar.settings.put(settings);
      manga.id = 1;
      await isar.mangas.put(manga);
      for (final c in chapters) {
        await isar.chapters.put(c);
        c.manga.value = manga;
        await c.manga.save();
      }
    });
    manga.chapters.loadSync();
  }

  List<String> names(List<Chapter> list) => [
    for (final c in list) '${c.name}/${c.scanlator}',
  ];

  Chapter chapter(String name, String scanlator) => manga.chapters.firstWhere(
    (c) => c.name == name && c.scanlator == scanlator,
  );

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('chapter_list');
    isar = await Isar.open(
      [
        MangaSchema,
        ChapterSchema,
        SettingsSchema,
        SourceSchema,
        DownloadSchema,
      ],
      directory: directory.path,
      name: 'chapter_list_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  test('by default one copy per number, the first one', () async {
    await seed((_) {});
    expect(names(manga.getChapterListForReading()), [
      'Chapter 1/A',
      'Chapter 2/A',
      'Chapter 3/B',
      'Chapter 4/B',
    ]);
  });

  test('the copy from the scanlator being read is kept', () async {
    await seed((_) {});
    expect(
      names(manga.getChapterListForReading(current: chapter('Chapter 3', 'B'))),
      ['Chapter 1/A', 'Chapter 2/B', 'Chapter 3/B', 'Chapter 4/B'],
    );
  });

  test('every copy when duplicates are not skipped', () async {
    await seed((s) => s.skipDuplicateChapters = false);
    expect(manga.getChapterListForReading(), hasLength(5));
  });

  test('read chapters are skipped, but not the one being read', () async {
    await seed((s) => s.skipReadChapters = true);
    expect(
      names(manga.getChapterListForReading(current: chapter('Chapter 3', 'B'))),
      ['Chapter 2/B', 'Chapter 3/B', 'Chapter 4/B'],
    );
  });

  test('filtered chapters stay when they are not skipped', () async {
    await seed((_) {}, unreadOnly: true);
    expect(names(manga.getChapterListForReading()), [
      'Chapter 2/A',
      'Chapter 4/B',
    ]);

    final settings = isar.settings.getSync(227)!..skipFilteredChapters = false;
    await isar.writeTxn(() => isar.settings.put(settings));
    expect(manga.getChapterListForReading(), hasLength(4));
  });

  test('a filtered-out chapter being read stays at its place', () async {
    await seed((_) {}, unreadOnly: true);
    expect(
      names(manga.getChapterListForReading(current: chapter('Chapter 3', 'B'))),
      ['Chapter 2/B', 'Chapter 3/B', 'Chapter 4/B'],
    );
  });

  test('a later season survives a filter that hides most resets', () async {
    await seed(
      (_) {},
      unreadOnly: true,
      rows: [
        for (var i = 1; i <= 24; i++) ('Episode $i', 'A', i >= 3 && i <= 12),
        for (var i = 1; i <= 12; i++) ('Season 2 Episode $i', 'A', false),
      ],
    );
    expect(names(manga.getChapterListForReading()), [
      'Episode 1/A',
      'Episode 2/A',
      for (var i = 13; i <= 24; i++) 'Episode $i/A',
      for (var i = 1; i <= 12; i++) 'Season 2 Episode $i/A',
    ]);
  });

  test('chapters sharing an upload date keep their number order', () async {
    for (final reverse in [true, false]) {
      await seed(
        (s) => s.sortChapterList = [
          SortChapter(mangaId: 1, index: 2, reverse: reverse),
        ],
        rows: [for (var i = 1; i <= 40; i++) ('Chapter $i', 'A', false)],
      );
      final expected = [for (var i = 1; i <= 40; i++) 'Chapter $i/A'];
      expect(
        names(manga.getSortedFilteredChapters()),
        reverse ? expected : expected.reversed.toList(),
      );
      await isar.writeTxn(() => isar.clear());
    }
  });

  group('the parts of a chapter', () {
    // Piccoma's 実録怪談集 鳥肌口碑 (product 216775) as its Mihon extension
    // lists it, newest first: eight stories in 23 parts, and a preview. Every
    // part of a story shares the story's number.
    const fromSource = [
      '🔒 第8譚 仏壇(2)',
      '🔒 第8譚 仏壇(1)',
      '🔒 第7譚 指輪(4)',
      '🔒 第7譚 指輪(3)',
      '🔒 第7譚 指輪(2)',
      '🔒 第7譚 指輪(1)',
      '🔒 第6譚 絵(3)',
      '🔒 第6譚 絵(2)',
      '➡️ 第6譚 絵(1)',
      '➡️ 第5譚 夜の声(3)',
      '➡️ 第5譚 夜の声(2)',
      '➡️ 第5譚 夜の声(1)',
      '➡️ 第4譚 夜釣り(2)',
      '➡️ 第4譚 夜釣り(1)',
      '➡️ 第3譚 夜道(2)',
      '➡️ 第3譚 夜道(1)',
      '➡️ 第2譚 嫌われて(4)',
      '➡️ 第2譚 嫌われて(3)',
      '➡️ 第2譚 嫌われて(2)',
      '➡️ 第2譚 嫌われて(1)',
      '第1譚 自動描画(3)',
      '第1譚 自動描画(2)',
      '第1譚 自動描画(1)',
      '🔒 (Preview) (1)',
    ];
    final inOrder = fromSource.reversed.toList();
    // What a library that went through the old refresh holds: the first
    // listed part of each story, the only one that survived. Refreshing
    // stores the other parts after them, in the source's order.
    const survivors = [
      '🔒 第8譚 仏壇(2)',
      '🔒 第7譚 指輪(4)',
      '🔒 第6譚 絵(3)',
      '➡️ 第5譚 夜の声(3)',
      '➡️ 第4譚 夜釣り(2)',
      '➡️ 第3譚 夜道(2)',
      '➡️ 第2譚 嫌われて(4)',
      '第1譚 自動描画(3)',
    ];
    final stored = [
      ...survivors,
      for (final n in fromSource)
        if (!survivors.contains(n)) n,
    ];

    Future<void> seedStories() =>
        seed((_) {}, rows: [for (final n in stored) (n, '', false)]);

    test('are all read, in order', () async {
      await seedStories();
      expect(names(manga.getChapterListForReading()), [
        for (final n in inOrder) '$n/',
      ]);
    });

    test('are listed in order, newest first by default', () async {
      await seedStories();
      expect(names(manga.getSortedFilteredChapters()), [
        for (final n in inOrder.reversed) '$n/',
      ]);
    });

    test('a read part opens the next part', () async {
      await seedStories();
      final first = chapter('第1譚 自動描画(1)', '')..isRead = true;
      expect(first.chapterToOpen().name, '第1譚 自動描画(2)');
    });

    test('from two scanlators, those of the one being read', () async {
      await seed(
        (_) {},
        rows: [
          ('Chapter 10 - Part 2', 'A', false),
          ('Chapter 10 - Part 1', 'A', false),
          ('Chapter 10 - Part 1', 'B', false),
          ('Chapter 10 - Part 2', 'B', false),
          ('Chapter 11', 'B', false),
        ],
      );
      expect(names(manga.getChapterListForReading()), [
        'Chapter 10 - Part 1/A',
        'Chapter 10 - Part 2/A',
        'Chapter 11/B',
      ]);
      expect(
        names(
          manga.getChapterListForReading(current: chapter('Chapter 11', 'B')),
        ),
        ['Chapter 10 - Part 1/B', 'Chapter 10 - Part 2/B', 'Chapter 11/B'],
      );
    });

    test('Kurage Bunch 前編/後編 and circled numbers sort in natural part order even when added later', () async {
      // Simulate DB that previously kept only 後編 / ④, with missing earlier
      // parts inserted afterwards on refresh.
      const storedOrder = [
        '#008 買取サービス 前編',
        '#007 階下の物音 後編',
        '#006 とっても素敵な私の身体 後編',
        '#005 ナビゲート',
        '#004 とんとん 後編',
        '#008 買取サービス 後編',
        '#007 階下の物音 前編',
        '#006 とっても素敵な私の身体 前編',
        '#004 とんとん 前編',
      ];
      const expectedAsc = [
        '#004 とんとん 前編/',
        '#004 とんとん 後編/',
        '#005 ナビゲート/',
        '#006 とっても素敵な私の身体 前編/',
        '#006 とっても素敵な私の身体 後編/',
        '#007 階下の物音 前編/',
        '#007 階下の物音 後編/',
        '#008 買取サービス 前編/',
        '#008 買取サービス 後編/',
      ];
      await seed((_) {}, rows: [for (final n in storedOrder) (n, '', false)]);
      expect(names(manga.getChapterListForReading()), expectedAsc);
      expect(
        names(manga.getSortedFilteredChapters()),
        expectedAsc.reversed.toList(),
      );
      final part1 = chapter('#007 階下の物音 前編', '')..isRead = true;
      expect(part1.chapterToOpen().name, '#007 階下の物音 後編');
    });

    test('circled numbers, nested parts, Roman numerals, letters, and 1.1/1.10 sort cleanly', () async {
      const storedOrder = [
        '第4話 事例④',
        '第4話 事例②',
        '第4話 事例①',
        '第4話 事例③',
        '#007 後編②',
        '#007 前編②',
        '#007 後編①',
        '#007 前編①',
        'Chapter 1.10',
        'Chapter 1.3',
        'Chapter 1.1',
        'Chapter 1.2',
        'Chapter 2 - III',
        'Chapter 2 - I',
        'Chapter 2 - II',
        'Chapter 3 Part C',
        'Chapter 3 Part A',
        'Chapter 3 Part B',
      ];
      await seed((_) {}, rows: [for (final n in storedOrder) (n, '', false)]);
      expect(names(manga.getChapterListForReading()), [
        'Chapter 1.1/',
        'Chapter 1.10/',
        'Chapter 1.2/',
        'Chapter 1.3/',
        'Chapter 2 - I/',
        'Chapter 2 - II/',
        'Chapter 2 - III/',
        'Chapter 3 Part A/',
        'Chapter 3 Part B/',
        'Chapter 3 Part C/',
        '第4話 事例①/',
        '第4話 事例②/',
        '第4話 事例③/',
        '第4話 事例④/',
        '#007 前編①/',
        '#007 前編②/',
        '#007 後編①/',
        '#007 後編②/',
      ]);
    });
  });

  group('chapterToOpen', () {
    String opened(Chapter c) {
      final o = c.chapterToOpen();
      return '${o.name}/${o.scanlator}';
    }

    test('an unread chapter opens itself', () async {
      await seed((_) {});
      expect(opened(chapter('Chapter 2', 'A')), 'Chapter 2/A');
    });

    test('a read chapter opens the next unread one', () async {
      await seed((_) {});
      expect(opened(chapter('Chapter 3', 'B')), 'Chapter 4/B');
    });

    test('so does a read copy that is not the first of its number', () async {
      await seed((_) {});
      chapter('Chapter 2', 'B').isRead = true;
      expect(opened(chapter('Chapter 2', 'B')), 'Chapter 4/B');
    });

    test('a read chapter with nothing unread after it opens itself', () async {
      await seed((_) {});
      chapter('Chapter 4', 'B').isRead = true;
      expect(opened(chapter('Chapter 4', 'B')), 'Chapter 4/B');
    });
  });
}

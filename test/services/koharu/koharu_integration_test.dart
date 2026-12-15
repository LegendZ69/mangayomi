import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_matcher.dart';
import 'package:mangayomi/services/koharu/koharu_metadata_reader.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_settings_store.dart';
import 'package:path/path.dart' as p;

Manga _testManga({
  required int id,
  required String name,
  String source = 'local',
  String lang = 'en',
}) => Manga(
  id: id,
  name: name,
  source: source,
  lang: lang,
  sourceId: null,
  link: '',
  imageUrl: '',
  description: '',
  author: '',
  artist: '',
  genre: const [],
  status: Status.ongoing,
);

void main() {
  group('KoharuSettings & Store', () {
    test('round-trips JSON and persists atomically', () async {
      final tmp = await Directory.systemTemp.createTemp('koharu_settings_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final store = KoharuSettingsStore(
        baseDirectoryResolver: () async => tmp,
      );
      final initial = await store.load();
      expect(initial.enabled, isTrue);
      expect(
        initial.outputDestination,
        KoharuOutputDestination.dedicatedLocalFolder,
      );
      expect(initial.dedicatedFolderName, 'Koharu Translated');

      final updated = initial.copyWith(
        outputDestination: KoharuOutputDestination.customFolder,
        customOutputDirectory: '/tmp/my_translated',
        exportAsCbz: false,
        mangaProjectLinks: const {'id:42': 'Onsen Shark'},
      );
      await store.save(updated);

      final reloaded = await store.load();
      expect(reloaded.outputDestination, KoharuOutputDestination.customFolder);
      expect(reloaded.customOutputDirectory, '/tmp/my_translated');
      expect(reloaded.exportAsCbz, isFalse);
      expect(reloaded.mangaProjectLinks['id:42'], 'Onsen Shark');
    });

    test('resolves upstream Koharu .khr projects directory and config path', () {
      const settings = KoharuSettings();
      expect(
        settings.resolvedProjectsDirectory,
        endsWith(p.join(settings.resolvedAppSupportDirectory, 'projects')),
      );
      expect(
        settings.resolvedConfigTomlPath,
        anyOf(
          endsWith(p.join('.koharu', 'config.toml')),
          endsWith(p.join('.better-koharu-gcp', 'config.toml')),
        ),
      );
    });
  });

  group('KoharuMetadataReader', () {
    test('parses upstream Koharu v0.117+ config.toml', () {
      const toml = '''
[pipeline.detector]
model = "koharu-layout-highres"

[pipeline.inpainter]
model = "lama"

[pipeline.recognizer]
model = "hayai-ocr"

[pipeline.translator]
model = "gcp.gemini/gemini-4-neon"
target = "en"
vision = true

[pipeline.translator.batching]
mode = "auto"
pages = 4

[renderer.styles.antique.Latn]
family = "CCWildWords"
''';
      const reader = KoharuMetadataReader();
      final cfg = reader.parseConfigToml(toml);
      expect(cfg.detectionModel, 'koharu-layout-highres');
      expect(cfg.inpaintingModel, 'lama');
      expect(cfg.ocrModel, 'hayai-ocr');
      expect(cfg.translationProvider, 'gcp.gemini');
      expect(cfg.translationModel, 'gemini-4-neon');
      expect(cfg.targetLanguage, 'en');
      expect(cfg.batching, 'auto');
      expect(cfg.pagesPerRequest, 4);
      expect(cfg.fontFamilies, ['CCWildWords']);
    });

    test('parses legacy Better Koharu GCP config.toml', () {
      const toml = '''
[pipeline.detection]
model = "koharu-layout-rfdetr-seg-2xl"

[pipeline.inpainting]
model = "lama"

[pipeline.ocr]
model = "paddleocr-vl-1.6"

[pipeline.translation]
batching = "all"
pages_per_request = 4
parallel_requests = 8
target_language = "en-US"

[pipeline.translation.model]
model = "claude-opus-5-5"
provider = "claude"
vision = true

[typesetting]
font_families = [
    "CCWildWords",
    "Adobe 黑体 Std",
]
''';
      const reader = KoharuMetadataReader();
      final cfg = reader.parseConfigToml(toml);
      expect(cfg.detectionModel, 'koharu-layout-rfdetr-seg-2xl');
      expect(cfg.inpaintingModel, 'lama');
      expect(cfg.ocrModel, 'paddleocr-vl-1.6');
      expect(cfg.translationProvider, 'claude');
      expect(cfg.translationModel, 'claude-opus-5-5');
      expect(cfg.targetLanguage, 'en-US');
      expect(cfg.batching, 'all');
      expect(cfg.pagesPerRequest, 4);
      expect(cfg.parallelRequests, 8);
      expect(cfg.fontFamilies, ['CCWildWords', 'Adobe 黑体 Std']);
    });

    test('enriches project info and detects unexported edits', () async {
      final tmp = await Directory.systemTemp.createTemp('koharu_meta_test_');
      addTearDown(() => tmp.delete(recursive: true));

      await File(p.join(tmp.path, 'exports.json')).writeAsString(
        jsonEncode({
          '/Users/me/Library/Application Support/Koharu.Better.GCP/projects/Onsen Shark.khr': {
            'at': 1796275072066,
            'format': 'cbz',
            'order': 10,
            'pages': {'p1': 5, 'p2': 7},
          },
        }),
      );
      await File(p.join(tmp.path, 'last-runs.json')).writeAsString(
        jsonEncode({
          '/Users/me/Library/Application Support/Koharu.Better.GCP/projects/Onsen Shark.khr': {
            'id': 'run-1',
            'state': 'finished',
            'ended': 1796275058953,
            'failure': null,
          },
        }),
      );

      const reader = KoharuMetadataReader();
      final snap = await reader.readAppSupport(tmp.path);

      final upToDate = snap.enrich(
        const KoharuProjectInfo(
          name: 'Onsen Shark',
          path: '/Users/me/Library/Application Support/Koharu.Better.GCP/projects/Onsen Shark.khr',
          documentId: 'doc-1',
          revision: 12,
          pageOrderEpoch: 10,
          pageCount: 2,
          detectedPageCount: 2,
          ocrPageCount: 2,
          inpaintedPageCount: 2,
          translatedPageCount: 2,
          totalTextBlocks: 10,
          translatedTextBlocks: 10,
          lastModifiedMs: 1796275072066,
          isOpenInKoharu: false,
          pageEpochs: {'p1': 5, 'p2': 7},
        ),
      );
      expect(upToDate.isExported, isTrue);
      expect(upToDate.hasUnexportedChanges, isFalse);
      expect(upToDate.shortBadgeLabel, 'KH ✓');

      final modifiedAfterExport = snap.enrich(
        const KoharuProjectInfo(
          name: 'Onsen Shark',
          path: '/Users/me/Library/Application Support/Koharu.Better.GCP/projects/Onsen Shark.khr',
          documentId: 'doc-1',
          revision: 13,
          pageOrderEpoch: 10,
          pageCount: 2,
          detectedPageCount: 2,
          ocrPageCount: 2,
          inpaintedPageCount: 2,
          translatedPageCount: 2,
          totalTextBlocks: 10,
          translatedTextBlocks: 10,
          lastModifiedMs: 1796275080000,
          isOpenInKoharu: false,
          pageEpochs: {'p1': 5, 'p2': 9},
        ),
      );
      expect(modifiedAfterExport.hasUnexportedChanges, isTrue);
      expect(modifiedAfterExport.shortBadgeLabel, 'KH 100%');
    });
  });

  group('KoharuMatcher', () {
    const matcher = KoharuMatcher();
    final projects = [
      const KoharuProjectInfo(
        name: 'nhentai-694266 - [Kutabireta Neko] Asa Okitara Tonari',
        path: '/tmp/nhentai-694266.khr',
        documentId: 'd1',
        revision: 1,
        pageOrderEpoch: 1,
        pageCount: 20,
        detectedPageCount: 20,
        ocrPageCount: 20,
        inpaintedPageCount: 20,
        translatedPageCount: 20,
        totalTextBlocks: 40,
        translatedTextBlocks: 40,
        lastModifiedMs: 1,
        isOpenInKoharu: false,
      ),
      const KoharuProjectInfo(
        name: '深夜営業のファミレスには××がある - 第2話',
        path: '/tmp/famiresu_ch2.khr',
        documentId: 'd2',
        revision: 1,
        pageOrderEpoch: 1,
        pageCount: 15,
        detectedPageCount: 0,
        ocrPageCount: 0,
        inpaintedPageCount: 0,
        translatedPageCount: 0,
        totalTextBlocks: 0,
        translatedTextBlocks: 0,
        lastModifiedMs: 1,
        isOpenInKoharu: false,
      ),
    ];

    test('matches by gallery ID even when filenames differ', () {
      final manga = _testManga(
        id: 1,
        name: 'nhentai-694266 - Completely Truncated Title...',
        source: 'local',
        lang: 'en',
      );
      final hit = matcher.matchProjectForManga(
        manga,
        projects,
        const KoharuSettings(),
      );
      expect(hit?.documentId, 'd1');
    });

    test('explicit manual link overrides automatic matching', () {
      final manga = _testManga(
        id: 7,
        name: 'Unrelated Title',
        source: 'local',
        lang: 'ja',
      );
      final settings = KoharuSettings(
        mangaProjectLinks: {
          koharuMangaKey(manga): '深夜営業のファミレスには××がある - 第2話',
        },
      );
      final hit = matcher.matchProjectForManga(manga, projects, settings);
      expect(hit?.documentId, 'd2');
    });

    test('matches chapter-specific project by Manga - Chapter', () {
      final manga = _testManga(
        id: 9,
        name: '深夜営業のファミレスには××がある',
        source: 'Kurage Bunch',
        lang: 'ja',
      );
      final chapter = Chapter(id: 99, mangaId: 9, name: '第2話');
      final hit = matcher.matchProjectForChapter(
        manga,
        chapter,
        projects,
        const KoharuSettings(),
      );
      expect(hit?.documentId, 'd2');
    });

    test('sanitizes project names cleanly', () {
      expect(
        KoharuMatcher.sanitizeKoharuProjectName('My: Manga / Vol. 1?... '),
        'My_ Manga _ Vol. 1_',
      );
    });
  });

  group('KoharuNativeBridge FFI', () {
    test('scans real Koharu projects if dylib is built', () async {
      final dylibCandidates = [
        p.join(
          Directory.current.path,
          'rust',
          'target',
          'debug',
          'librust_lib_mangayomi.dylib',
        ),
        p.join(
          Directory.current.path,
          'rust',
          'target',
          'release',
          'librust_lib_mangayomi.dylib',
        ),
      ];
      final dylibPath = dylibCandidates
          .where((path) => File(path).existsSync())
          .firstOrNull;
      final koharuDir = Directory(const KoharuSettings().resolvedProjectsDirectory);
      if (dylibPath == null || !koharuDir.existsSync()) {
        return;
      }

      final bridge = KoharuNativeBridge(overrideLibraryPath: dylibPath);
      final probes = await bridge.probeProjectLocks(koharuDir.path);
      expect(probes, isNotEmpty);

      final projects = await bridge.scanProjects(koharuDir.path);
      expect(projects, isNotEmpty);
      expect(probes.length, projects.length);

      final translated = projects
          .where((proj) => proj.hasAnyTranslation)
          .firstOrNull;
      expect(translated, isNotNull);

      final trPage = translated!.pages.firstWhere((p) => p.hasTranslation);
      final scene = await bridge.getPageScene(translated.path, trPage.index);
      expect(scene.textLayers, isNotEmpty);

      final png = await bridge.compositePageRaster(
        translated.path,
        trPage.index,
      );
      expect(png, isNotEmpty);
    });
  });
}

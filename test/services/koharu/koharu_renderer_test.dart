import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/koharu/koharu_ffi.dart';
import 'package:mangayomi/services/koharu/koharu_font_loader.dart';
import 'package:mangayomi/services/koharu/koharu_metadata_reader.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';
import 'package:mangayomi/services/koharu/koharu_page_renderer.dart';
import 'package:path/path.dart' as p;

Future<Uint8List> _solidPng(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('KoharuFontLoader', () {
    setUp(KoharuFontLoader.resetForTesting);

    test('discovers fonts from index.json and filename fallback', () async {
      final tmp = await Directory.systemTemp.createTemp('koharu_fonts_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final snap = Directory(p.join(tmp.path, 'rev1'))..createSync(recursive: true);
      final ccFile = File(p.join(snap.path, 'CCWildWords Regular.otf'))
        ..writeAsBytesSync([0, 1, 2, 3]);
      final looseFile = File(p.join(snap.path, 'AnimeAce Regular.ttf'))
        ..writeAsBytesSync([4, 5, 6, 7]);
      File(p.join(snap.path, 'index.json')).writeAsStringSync(
        jsonEncode({
          'schema_version': 3,
          'families': [
            {
              'family_name': 'CCWildWords',
              'weights': [
                {
                  'weight': 400,
                  'fonts': [
                    {'file_name': 'CCWildWords Regular.otf'},
                    {'file_name': 'CCWildWords Bold.otf'}, // missing on disk
                  ],
                },
              ],
            },
          ],
        }),
      );

      final foundExact = await KoharuFontLoader.findCachedFontFiles(
        'CCWildWords',
        snapshotRoots: [tmp],
      );
      expect(foundExact.map((f) => p.normalize(f.path)), [
        p.normalize(ccFile.path),
      ]);

      final foundSpaced = await KoharuFontLoader.findCachedFontFiles(
        'CC Wild Words',
        snapshotRoots: [tmp],
      );
      expect(foundSpaced.map((f) => p.normalize(f.path)), [
        p.normalize(ccFile.path),
      ]);

      final foundLoose = await KoharuFontLoader.findCachedFontFiles(
        'AnimeAce',
        snapshotRoots: [tmp],
      );
      expect(foundLoose.map((f) => p.normalize(f.path)), [
        p.normalize(looseFile.path),
      ]);

      final sig = await KoharuFontLoader.cachedFontFilesSignature(
        ['CCWildWords', 'MissingFont'],
        snapshotRoots: [tmp],
      );
      expect(sig, 'CCWildWords:CCWildWords Regular.otf|MissingFont:none');
    });
  });

  group('KoharuPageRenderer', () {
    test('parses balloonContour and isBubble from JSON and flattens cleanly', () async {
      final layer = KoharuTextLayer.fromJson({
        'id': 'layer-1',
        'contentId': 'content-1',
        'sourceText': 'どれも一匹だけで写っていますから考えにくいかと',
        'translation': 'Each one is pictured alone, so that seems unlikely.',
        'visible': true,
        'opacity': 1.0,
        'bounds': {'x': 40.0, 'y': 40.0, 'width': 180.0, 'height': 240.0},
        'angleDegrees': 0.0,
        'layoutKind': 'paragraph',
        'autoFit': true,
        'color': [0, 0, 0, 255],
        'writingMode': 'horizontal',
        'isBubble': true,
        'balloonContour': [
          [90.0, 0.0],
          [165.0, 40.0],
          [180.0, 120.0],
          [165.0, 200.0],
          [90.0, 240.0],
          [15.0, 200.0],
          [0.0, 120.0],
          [15.0, 40.0],
        ],
      });

      expect(layer.isBubble, isTrue);
      expect(layer.isPointText, isFalse);
      expect(layer.balloonContour.length, 8);

      final scene = KoharuPageScene(
        projectPath: '/tmp/test.khr',
        projectRevision: 1,
        pageId: 'page-1',
        pageIndex: 0,
        label: '001.png',
        width: 260,
        height: 320,
        textLayers: [layer],
      );

      final basePng = await _solidPng(260, 320);
      const renderer = KoharuPageRenderer();
      final rendered = await renderer.flattenPageToPngBytes(
        baseRasterBytes: basePng,
        scene: scene,
        fallbackFonts: const ['CCWildWords'],
      );
      expect(rendered, isNotEmpty);
      expect(rendered, isNot(equals(basePng)));
    });

    test('renders real converted houses .khr project page 0 with balloon contours', () async {
      final projPath = p.join(
        const KoharuSettings().resolvedProjectsDirectory,
        'houses u should\'nt photograph.khr',
      );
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
      if (dylibPath == null || !File(projPath).existsSync()) {
        return;
      }

      final bridge = KoharuNativeBridge(overrideLibraryPath: dylibPath);
      final scene = await bridge.getPageScene(projPath, 0);
      expect(scene.textLayers.length, 13);
      for (final layer in scene.textLayers) {
        expect(layer.isVertical, isFalse);
        expect(layer.isBubble, isTrue);
        expect(layer.balloonContour.length, greaterThanOrEqualTo(3));
      }

      final rasterBytes = await bridge.compositePageRaster(projPath, 0);
      const metaReader = KoharuMetadataReader();
      final appConfig = await metaReader.readConfigToml(
        const KoharuSettings().resolvedConfigTomlPath,
      );

      const renderer = KoharuPageRenderer();
      final flattened = await renderer.flattenPageToPngBytes(
        baseRasterBytes: rasterBytes,
        scene: scene,
        fallbackFonts: appConfig.fontFamilies,
      );
      expect(flattened, isNotEmpty);
    });

    test('renders real houses project page 0 with decomposed balloons', () async {
      final projPath =
          '/Users/me/Documents/Koharu/houses u should\'nt photograph.khrproj';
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
      if (dylibPath == null || !Directory(projPath).existsSync()) {
        return;
      }

      final bridge = KoharuNativeBridge(overrideLibraryPath: dylibPath);
      final scene = await bridge.getPageScene(projPath, 0);
      expect(scene.textLayers.length, 13);
      for (final layer in scene.textLayers) {
        expect(layer.isVertical, isFalse);
        expect(layer.isBubble, isTrue);
        expect(layer.balloonContour.length, greaterThanOrEqualTo(3));
      }

      final rasterBytes = await bridge.compositePageRaster(projPath, 0);
      const metaReader = KoharuMetadataReader();
      final cfgPath = p.join(
        Platform.environment['HOME'] ?? '',
        '.better-koharu-gcp',
        'config.toml',
      );
      final appConfig = await metaReader.readConfigToml(cfgPath);

      const renderer = KoharuPageRenderer();
      final flattened = await renderer.flattenPageToPngBytes(
        baseRasterBytes: rasterBytes,
        scene: scene,
        fallbackFonts: appConfig.fontFamilies,
      );
      expect(flattened, isNotEmpty);

      final previewPath = Platform.environment['KOHARU_PREVIEW_OUT'];
      if (previewPath != null && previewPath.isNotEmpty) {
        final outFile = File(previewPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(flattened, flush: true);
      }
    });
  });
}

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/subsampling_image_resolver.dart';
import 'package:mangayomi/services/http/custom_extended_image_provider.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';
import 'package:mangayomi/utils/extensions/others.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationCachePath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

UChapDataPreload _networkPage(String url) =>
    UChapDataPreload(null, null, PageUrl(url), false, null, 0, null, 0);

UChapDataPreload _archivePage(Uint8List bytes) =>
    UChapDataPreload(null, null, PageUrl(''), true, bytes, 0, null, 0);

void main() {
  late Directory directory;
  late PathProviderPlatform previousPaths;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('others_extensions');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
  });

  tearDown(() {
    PathProviderPlatform.instance = previousPaths;
    directory.deleteSync(recursive: true);
  });

  /// Writes [url]'s page where the image provider caches it.
  File writeAsProviderDoes(String url) {
    final key = keyToMd5(
      CustomExtendedNetworkImageProvider.normalizeCacheUrl(url.trim()),
    );
    return File(p.join(directory.path, 'cacheimagemanga', key))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
  }

  group('cached network pages are found under the provider key', () {
    test('a loopback proxy page served on another port', () async {
      final file = writeAsProviderDoes('http://127.0.0.1:1111/image/token');
      final page = _networkPage('http://127.0.0.1:2222/image/token');

      expect(await page.getLocalFilePath, file.path);
      expect(await page.getImageBytes, [1, 2, 3]);
      expect(
        (await findCachedImageFile(
          'http://127.0.0.1:2222/image/token',
          'cacheimagemanga',
        ))?.path,
        file.path,
      );
    });

    test('a url with surrounding whitespace', () async {
      final file = writeAsProviderDoes('https://cdn.example.com/p/1.jpg');
      final page = _networkPage(' https://cdn.example.com/p/1.jpg\n');

      expect(await page.getLocalFilePath, file.path);
    });
  });

  group('archive pages', () {
    Uint8List bytes(int length, int fill) =>
        Uint8List(length)..fillRange(0, length, fill);

    test('are copied under the image cache, not the system temp', () async {
      final path = await _archivePage(bytes(10, 1)).getLocalFilePath;

      expect(
        p.isWithin(p.join(directory.path, 'cacheimagemanga'), path!),
        isTrue,
      );
      expect(File(path).readAsBytesSync(), bytes(10, 1));
    });

    test('a replaced page is not served from the old copy', () async {
      final before = await _archivePage(bytes(10, 1)).getLocalFilePath;
      final after = await _archivePage(bytes(10, 2)).getLocalFilePath;
      final larger = await _archivePage(bytes(20000, 1)).getLocalFilePath;
      final changedTail = await _archivePage(bytes(20000, 1)..[19999] = 2)
          .getLocalFilePath;

      expect({before, after, larger, changedTail}, hasLength(4));
      expect(File(after!).readAsBytesSync(), bytes(10, 2));
    });
  });

  testWidgets('getBytes answers null for an image that cannot load', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    final missing = FileImage(File(p.join(directory.path, 'missing.png')));

    final bytes = await tester.runAsync(
      () => missing.getBytes(context).timeout(const Duration(seconds: 5)),
    );

    expect(bytes, isNull);
  });
}

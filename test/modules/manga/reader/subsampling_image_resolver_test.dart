// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/subsampling_image_resolver.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.cache, this.temp);
  final String cache;
  final String temp;
  @override
  Future<String?> getApplicationCachePath() async => cache;
  @override
  Future<String?> getTemporaryPath() async => temp;
}

void main() {
  late Directory cache;
  late Directory temp;
  late PathProviderPlatform previousPaths;

  setUp(() {
    cache = Directory.systemTemp.createTempSync('resolver_cache');
    temp = Directory.systemTemp.createTempSync('resolver_temp');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(cache.path, temp.path);
  });

  tearDown(() {
    PathProviderPlatform.instance = previousPaths;
    cache.deleteSync(recursive: true);
    temp.deleteSync(recursive: true);
  });

  test('a page in memory is copied once, under the reader cache rather than '
      'the system temp folder', () async {
    final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 1, 2, 3]);

    final (first, _, _) = await tryResolveFastPathProvider(MemoryImage(bytes));
    final (again, _, _) = await tryResolveFastPathProvider(
      MemoryImage(Uint8List.fromList(bytes)),
    );
    final (other, _, _) = await tryResolveFastPathProvider(
      MemoryImage(Uint8List.fromList([0xFF, 0xD8, 0xFF, 4])),
    );

    expect(
      p.isWithin(
        p.join(cache.path, 'cacheimagemanga', 'archive_pages'),
        first!,
      ),
      isTrue,
    );
    expect(await File(first).readAsBytes(), bytes);
    // The same page from another provider is the same copy.
    expect(again, first);
    expect(other, isNot(first));
    expect(temp.listSync(), isEmpty);
  });
}

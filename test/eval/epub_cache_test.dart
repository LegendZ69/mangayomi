import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/eval/javascript/utils.dart';
import 'package:path/path.dart' as p;

/// `parseEpub` and `parseEpubChapter` keep the book they download so that
/// reading it chapter by chapter downloads it once.
void main() {
  late Directory directory;
  // What a zip, and so an epub, starts with.
  final epub = Uint8List.fromList([0x50, 0x4B, 3, 4, 1, 2, 3]);

  setUp(() => directory = Directory.systemTemp.createTempSync('epub_cache'));
  tearDown(() => directory.deleteSync(recursive: true));

  test('the kept copy stays directly in the folder whatever the url', () {
    for (final url in [
      'https://example.test/Fate/Zero.epub',
      'https://example.test/../x.epub',
      'https://example.test/a:b?c="d"*',
    ]) {
      expect(p.dirname(epubCachePath(directory.path, url)), directory.path);
    }
    // Before, two books of the same title shared one file.
    expect(
      epubCachePath(directory.path, 'https://one.test/book.epub'),
      isNot(epubCachePath(directory.path, 'https://two.test/book.epub')),
    );
  });

  test('a book is downloaded once', () async {
    var downloads = 0;
    Future<http.Response> download() async {
      downloads++;
      return http.Response.bytes(epub, 200);
    }

    const url = 'https://example.test/book.epub';
    expect(await cachedEpubBytes(directory.path, url, download), epub);
    expect(await cachedEpubBytes(directory.path, url, download), epub);
    expect(downloads, 1);
  });

  // An error page used to be kept as the book, and every later read of it
  // failed until the app's storage was cleared.
  test('an error answer is not kept', () async {
    const url = 'https://example.test/book.epub';

    await expectLater(
      cachedEpubBytes(
        directory.path,
        url,
        () async => http.Response('Service unavailable', 503),
      ),
      throwsA(isA<Exception>()),
    );
    expect(directory.listSync(), isEmpty);

    expect(
      await cachedEpubBytes(
        directory.path,
        url,
        () async => http.Response.bytes(epub, 200),
      ),
      epub,
    );
  });

  test('a page that is not a book is not kept', () async {
    const url = 'https://example.test/book.epub';

    await cachedEpubBytes(
      directory.path,
      url,
      () async => http.Response('<html>Just a moment...</html>', 200),
    );

    expect(directory.listSync(), isEmpty);
  });
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/modules/more/about/providers/download_file_screen.dart';

final _url = Uri.parse('https://example.org/Mangayomi-v0.7.0-android.apk');

/// The bytes of a fake APK: each one says where it is.
List<int> _apk(int length) => [for (var i = 0; i < length; i++) i % 251];

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('apk_download_test');
    file = File('${dir.path}/Mangayomi-v0.7.0-android.apk');
  });

  tearDown(() async {
    await dir.delete(recursive: true);
  });

  test('writes the APK to disk as it arrives, then names it', () async {
    final body = _apk(300000);
    final chunks = StreamController<List<int>>();
    final client = MockClient.streaming(
      (request, _) async =>
          http.StreamedResponse(chunks.stream, 200, contentLength: body.length),
    );
    final download = ApkDownload(client: client, url: _url, file: file);
    final progress = <int>[];
    final run = download.run((received, total) => progress.add(received));

    chunks.add(body.sublist(0, 200000));
    // On disk before the end, and not under the APK's own name yet.
    await _until(
      () async =>
          await download.part.exists() &&
          await download.part.length() == 200000,
    );
    expect(await file.exists(), isFalse);

    chunks.add(body.sublist(200000));
    await chunks.close();
    expect(await run, isTrue);
    expect(await file.readAsBytes(), body);
    expect(await download.part.exists(), isFalse);
    expect(progress.last, body.length);
  });

  test(
    'a dropped connection keeps the part, and a retry continues it',
    () async {
      final body = _apk(300000);
      final ranges = <String?>[];
      var attempt = 0;
      final client = MockClient.streaming((request, _) async {
        ranges.add(request.headers['range']);
        if (attempt++ == 0) {
          // Half of it, then the connection drops.
          return http.StreamedResponse(
            _dropsAfter(body.sublist(0, 150000)),
            200,
            contentLength: body.length,
          );
        }
        return http.StreamedResponse(
          Stream.value(body.sublist(150000)),
          206,
          contentLength: 150000,
          headers: {'content-range': 'bytes 150000-299999/300000'},
        );
      });

      await expectLater(
        ApkDownload(client: client, url: _url, file: file).run((_, _) {}),
        throwsA(isA<http.ClientException>()),
      );
      final download = ApkDownload(client: client, url: _url, file: file);
      expect(await download.part.length(), 150000);
      expect(await file.exists(), isFalse);

      var total = 0;
      expect(await download.run((_, t) => total = t), isTrue);
      expect(ranges, [null, 'bytes=150000-']);
      expect(total, body.length);
      expect(await file.readAsBytes(), body);
    },
  );

  test('a server that sends it all again starts the file over', () async {
    final body = _apk(1000);
    final download = ApkDownload(
      client: MockClient.streaming(
        (request, _) async => http.StreamedResponse(
          Stream.value(body),
          200,
          contentLength: body.length,
        ),
      ),
      url: _url,
      file: file,
    );
    await download.part.writeAsBytes(_apk(400));

    expect(await download.run((_, _) {}), isTrue);
    expect(await file.readAsBytes(), body);
  });

  test('a refused request is an HttpException, with no file left', () async {
    final download = ApkDownload(
      client: MockClient((_) async => http.Response('Not Found', 404)),
      url: _url,
      file: file,
    );
    await expectLater(download.run((_, _) {}), throwsA(isA<HttpException>()));
    expect(await download.part.exists(), isFalse);
    expect(await file.exists(), isFalse);
  });

  test('cancelling drops what came', () async {
    final chunks = StreamController<List<int>>();
    addTearDown(chunks.close);
    final download = ApkDownload(
      client: MockClient.streaming(
        (request, _) async =>
            http.StreamedResponse(chunks.stream, 200, contentLength: 1000),
      ),
      url: _url,
      file: file,
    );
    final run = download.run((_, _) {});
    chunks.add(_apk(500));
    await _until(() => download.part.exists());

    await download.cancel();
    expect(await run, isFalse);
    expect(await download.part.exists(), isFalse);
    expect(await file.exists(), isFalse);
  });

  test('uses parallel Range workers when server advertises Accept-Ranges', () async {
    final body = _apk(256 * 1024);
    final seenRanges = <String?>[];
    final client = MockClient.streaming((request, _) async {
      final range = request.headers['range'];
      seenRanges.add(range);
      if (range == null) {
        return http.StreamedResponse(
          Stream.fromIterable([
            body.sublist(0, 128 * 1024),
            body.sublist(128 * 1024),
          ]),
          200,
          contentLength: body.length,
          headers: {'accept-ranges': 'bytes'},
        );
      }
      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2)!);
      final slice = body.sublist(start, end + 1);
      return http.StreamedResponse(
        Stream.value(slice),
        206,
        contentLength: slice.length,
        headers: {'content-range': 'bytes $start-$end/${body.length}'},
      );
    });

    final download = ResumableFileDownload(
      client: client,
      url: _url,
      file: file,
      maxConcurrency: 4,
      minParallelBytes: 64 * 1024,
    );
    var lastReceived = 0;
    var lastTotal = 0;
    expect(
      await download.run((received, total) {
        lastReceived = received;
        lastTotal = total;
      }),
      isTrue,
    );
    expect(seenRanges.length, greaterThanOrEqualTo(3));
    expect(seenRanges.first, isNull);
    expect(seenRanges.skip(1), everyElement(startsWith('bytes=')));
    expect(lastReceived, body.length);
    expect(lastTotal, body.length);
    expect(await file.readAsBytes(), body);
    expect(await download.part.exists(), isFalse);

    // Verified marker allows instant reuse without an extra HEAD request.
    var headCalled = false;
    final reuseClient = MockClient((_) async {
      headCalled = true;
      return http.Response('', 200);
    });
    expect(
      await ResumableFileDownload.reuseExistingFile(
        client: reuseClient,
        url: _url,
        file: file,
        expectedSize: body.length,
      ),
      isTrue,
    );
    expect(headCalled, isFalse);
  });

  test('falls back cleanly when server ignores Range despite Accept-Ranges header', () async {
    final body = _apk(128 * 1024);
    final client = MockClient.streaming((request, _) async {
      return http.StreamedResponse(
        Stream.fromIterable([
          body.sublist(0, 64 * 1024),
          body.sublist(64 * 1024),
        ]),
        200,
        contentLength: body.length,
        headers: {'accept-ranges': 'bytes'},
      );
    });

    final download = ResumableFileDownload(
      client: client,
      url: _url,
      file: file,
      maxConcurrency: 4,
      minParallelBytes: 64 * 1024,
    );
    expect(await download.run((_, _) {}), isTrue);
    expect(await file.readAsBytes(), body);
  });
}

Stream<List<int>> _dropsAfter(List<int> bytes) async* {
  yield bytes;
  throw http.ClientException('Connection closed while receiving data');
}

Future<void> _until(Future<bool> Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('timed out');
}

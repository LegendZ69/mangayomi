import 'dart:io';
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi/services/download_manager/m3u8/models/ts_info.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/download_manager/m3u8/m3u8_downloader.dart';

void main() {
  test('temporary paths stay short and distinguish stream variants', () {
    final url = 'https://example.com/${List.filled(300, 'episode').join()}';
    expect(m3u8TempDirectoryName(1, url).length, lessThan(32));
    expect(m3u8TempDirectoryName(1, url), m3u8TempDirectoryName(1, url));
    expect(
      m3u8TempDirectoryName(1, '$url/other'),
      isNot(m3u8TempDirectoryName(1, url)),
    );
  });

  test('merge uses playlist order and ignores leftover files', () async {
    final dir = await Directory.systemTemp.createTemp('hls_test');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/TS_2.ts').writeAsBytes([2]);
    await File('${dir.path}/TS_1.ts').writeAsBytes([1]);
    await File('${dir.path}/TS_3.ts').writeAsBytes([99]);
    final output = '${dir.path}/video.mp4';
    await mergeM3u8Segments(output, dir.path, 2);
    expect(await File(output).readAsBytes(), [1, 2]);
  });

  test('failed merge preserves output and removes partial output', () async {
    final dir = await Directory.systemTemp.createTemp('hls_test');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/TS_1.ts').writeAsBytes([1]);
    final output = '${dir.path}/video.mp4';
    await File(output).writeAsBytes([42]);
    await expectLater(mergeM3u8Segments(output, dir.path, 2), throwsStateError);
    expect(await File(output).readAsBytes(), [42]);
    expect(await File('$output.part').exists(), isFalse);
  });

  test(
    'segment retries HTTP errors and interrupted bodies before publishing',
    () async {
      final dir = await Directory.systemTemp.createTemp('hls_test');
      final port = ReceivePort();
      addTearDown(port.close);
      addTearDown(() => dir.delete(recursive: true));
      var attempts = 0;
      final client = MockClient.streaming((request, _) async {
        attempts++;
        if (attempts == 1) return http.StreamedResponse(Stream.value([0]), 503);
        if (attempts == 2) {
          return http.StreamedResponse(() async* {
            yield [9];
            throw http.ClientException('connection interrupted');
          }(), 200);
        }
        return http.StreamedResponse(
          Stream.value([1, 2, 3]),
          200,
          contentLength: 3,
        );
      });
      addTearDown(client.close);
      await processM3u8Download(
        M3u8DownloadParams(
          segments: [TsInfo('TS_1', 'https://example.com/1.ts')],
          tempDir: dir.path,
          key: null,
          iv: null,
          mediaSequence: null,
          headers: null,
          concurrentDownloads: 2,
          itemType: ItemType.anime,
        ),
        port.sendPort,
        client,
      );
      expect(attempts, 3);
      expect(await File('${dir.path}/TS_1.ts').readAsBytes(), [1, 2, 3]);
      expect(await File('${dir.path}/TS_1.ts.part').exists(), isFalse);
    },
  );

  test('free slots continue while another segment is stalled', () async {
    final dir = await Directory.systemTemp.createTemp('hls_test');
    final port = ReceivePort();
    addTearDown(port.close);
    addTearDown(() => dir.delete(recursive: true));
    final releaseFirst = Completer<void>();
    final thirdStarted = Completer<void>();
    final client = MockClient.streaming((request, _) async {
      if (request.url.path == '/1.ts') await releaseFirst.future;
      if (request.url.path == '/3.ts') thirdStarted.complete();
      return http.StreamedResponse(Stream.value([1]), 200);
    });
    addTearDown(client.close);
    final download = processM3u8Download(
      M3u8DownloadParams(
        segments: List.generate(
          3,
          (i) => TsInfo('TS_${i + 1}', 'https://example.com/${i + 1}.ts'),
        ),
        tempDir: dir.path,
        key: null,
        iv: null,
        mediaSequence: null,
        headers: null,
        concurrentDownloads: 2,
        itemType: ItemType.anime,
      ),
      port.sendPort,
      client,
    );
    try {
      await thirdStarted.future.timeout(const Duration(seconds: 5));
    } finally {
      releaseFirst.complete();
      await download;
    }
  });

  test('resolves ordinary playlist references relative to the playlist', () {
    expect(
      resolveM3u8Reference(
        'https://cdn.example/video/master.m3u8',
        'segments/1.ts',
      ),
      'https://cdn.example/video/segments/1.ts',
    );
    expect(
      resolveM3u8Reference(
        'https://cdn.example/video/master.m3u8',
        '/segments/1.ts',
      ),
      'https://cdn.example/segments/1.ts',
    );
  });

  test('roots Mihon video proxy references at the video route', () {
    expect(
      resolveM3u8Reference(
        'http://127.0.0.1:54758/video/master-token',
        'video/variant-token.m3u8',
      ),
      'http://127.0.0.1:54758/video/variant-token.m3u8',
    );
    expect(
      resolveM3u8Reference(
        'http://127.0.0.1:54758/video/master-token.m3u8',
        '/video/segment-token.ts',
      ),
      'http://127.0.0.1:54758/video/segment-token.ts',
    );
  });

  test('selects the highest-bandwidth master playlist variant', () {
    const body = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000
high/index.m3u8
''';

    expect(
      selectM3u8VariantUrl('https://cdn.example/master.m3u8', body),
      'https://cdn.example/high/index.m3u8',
    );
    expect(
      selectM3u8VariantUrl(
        'https://cdn.example/media.m3u8',
        '#EXTM3U\n#EXTINF:4,\nsegment.ts\n',
      ),
      isNull,
    );
  });

  test('reads tag attributes by name, in whatever order they come', () {
    expect(
      m3u8TagAttributes('#EXT-X-KEY:METHOD=AES-128,IV=0x0A0B,URI="k,1.bin"'),
      {'METHOD': 'AES-128', 'IV': '0x0A0B', 'URI': 'k,1.bin'},
    );
  });

  group('an episode download', () {
    late Directory dir;
    late HttpServer server;
    late Map<String, (int, List<int>)> routes;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('hls_episode');
      routes = {};
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        final (status, body) = routes[request.uri.path] ?? (404, <int>[]);
        request.response
          ..statusCode = status
          ..contentLength = body.length
          ..add(body)
          ..close();
      });
      M3u8Downloader.httpClient = http.Client();
      DownloadIsolatePool.configureForTesting();
    });

    tearDown(() async {
      DownloadIsolatePool.instance.dispose();
      M3u8Downloader.httpClient.close();
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    String url(String path) => 'http://127.0.0.1:${server.port}$path';
    void playlist(String body) => routes['/index.m3u8'] = (200, body.codeUnits);
    File output() => File('${dir.path}/Ep 1.mp4');

    Future<void> download({List<Track>? subtitles}) => M3u8Downloader(
      m3u8Url: url('/index.m3u8'),
      downloadDir: '${dir.path}/Ep 1',
      fileName: output().path,
      chapter: Chapter(id: 7, mangaId: 1, name: 'Ep 1')
        ..manga.value = Manga(
          source: 'Source',
          author: '',
          artist: '',
          genre: const [],
          imageUrl: '',
          lang: 'en',
          link: '',
          name: 'Series',
          status: Status.ongoing,
          description: '',
          sourceId: 1,
          itemType: ItemType.anime,
        ),
      subtitles: subtitles,
    ).download((_) {});

    test('an AES key that cannot be had fails it, not saves ciphertext', () async {
      playlist(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n#EXTINF:4,\n1.ts\n',
      );
      routes['/1.ts'] = (200, [1, 2, 3]);
      routes['/key.bin'] = (403, []);

      await expectLater(download(), throwsA(isA<M3u8DownloaderException>()));
      expect(output().existsSync(), isFalse);
    });

    test('a key whose IV comes before its URI still decrypts', () async {
      final key = List.generate(16, (i) => i);
      final iv = List.generate(16, (i) => 16 - i);
      final plain = List.generate(40, (i) => i * 3);
      final cipher = encrypt.Encrypter(
        encrypt.AES(
          encrypt.Key(Uint8List.fromList(key)),
          mode: encrypt.AESMode.cbc,
        ),
      ).encryptBytes(plain, iv: encrypt.IV(Uint8List.fromList(iv))).bytes;
      final ivHex = iv.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      playlist(
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,IV=0x$ivHex,URI="key.bin"\n'
        '#EXTINF:4,\n1.ts\n',
      );
      routes['/1.ts'] = (200, cipher);
      routes['/key.bin'] = (200, key);

      await download();
      expect(await output().readAsBytes(), plain);
    });

    test('an fMP4 stream is saved with its initialization segment', () async {
      playlist(
        '#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n'
        '#EXTINF:4,\n1.m4s\n#EXTINF:4,\n2.m4s\n',
      );
      routes['/init.mp4'] = (200, [0]);
      routes['/1.m4s'] = (200, [1]);
      routes['/2.m4s'] = (200, [2]);

      await download();
      expect(await output().readAsBytes(), [0, 1, 2]);
    });

    test('a subtitle that cannot be had leaves no empty file behind', () async {
      playlist('#EXTM3U\n#EXTINF:4,\n1.ts\n');
      routes['/1.ts'] = (200, [1]);

      await download(
        subtitles: [
          Track(file: url('/missing.srt'), label: 'en'),
          Track(file: '1\n00:00:00,000 --> 00:00:01,000\nHi\n', label: 'fr'),
        ],
      );
      final subtitles = '${dir.path}/Ep 1_subtitles';
      expect(File('$subtitles/en.srt').existsSync(), isFalse);
      expect(File('$subtitles/fr.srt').readAsStringSync(), contains('Hi'));
    });

    test('what an earlier link of the episode left is removed', () async {
      final stale = File('${dir.path}/.tmp_hls_7_0123456789abcdef/TS_1.ts')
        ..createSync(recursive: true);
      final otherEpisode = File('${dir.path}/.tmp_hls_8_0123456789abcdef/x')
        ..createSync(recursive: true);
      playlist('#EXTM3U\n#EXTINF:4,\n1.ts\n');
      routes['/1.ts'] = (200, [1]);

      await download();
      expect(stale.existsSync(), isFalse);
      expect(otherEpisode.existsSync(), isTrue);
      expect(
        dir.listSync().where((e) => e.path.contains('.tmp_hls_7_')),
        isEmpty,
      );
    });
  });
}

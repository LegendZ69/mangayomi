import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi/services/download_manager/m_downloader.dart';

void main() {
  test('subtitles that cannot be had neither fail the download nor leave an '
      'empty file to be skipped next time', () async {
    final dir = await Directory.systemTemp.createTemp('m_downloader');
    addTearDown(() => dir.delete(recursive: true));
    MDownloader.httpClient = MockClient(
      (request) async => http.Response('', 404),
    );
    DownloadIsolatePool.configureForTesting();
    addTearDown(() => DownloadIsolatePool.instance.dispose());

    // The video is already on disk: nothing is left to fetch but subtitles.
    await MDownloader(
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
      pageUrls: [],
      subtitles: [
        Track(file: 'https://subs.example/missing.srt', label: 'en'),
        // What an extension may hand over: the subtitle itself, not a link.
        Track(file: '1\n00:00:00,000 --> 00:00:01,000\nHi\n', label: 'fr'),
      ],
      subDownloadDir: '${dir.path}/Ep 1',
    ).download((_) {});

    final subtitles = '${dir.path}/Ep 1_subtitles';
    expect(File('$subtitles/en.srt').existsSync(), isFalse);
    expect(File('$subtitles/fr.srt').readAsStringSync(), contains('Hi'));
  });

  test(
    'a subtitle is kept in the subtitles folder, whatever its label',
    () async {
      final dir = await Directory.systemTemp.createTemp('m_downloader');
      addTearDown(() => dir.delete(recursive: true));
      DownloadIsolatePool.configureForTesting();
      addTearDown(() => DownloadIsolatePool.instance.dispose());
      const srt = '1\n00:00:00,000 --> 00:00:01,000\nHi\n';

      await MDownloader(
        chapter: Chapter(id: 8, mangaId: 1, name: 'Ep 2')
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
        pageUrls: [],
        subtitles: [
          // As a site may label its tracks.
          Track(file: srt, label: '../escaped'),
          Track(file: srt, label: 'English/Forced'),
          Track(file: srt, label: 'English: CC'),
        ],
        subDownloadDir: '${dir.path}/Ep 2',
      ).download((_) {});

      expect(File('${dir.path}/escaped.srt').existsSync(), isFalse);
      final kept = Directory('${dir.path}/Ep 2_subtitles')
          .listSync()
          .map((e) => e.path.split(Platform.pathSeparator).last)
          .toSet();
      expect(kept, {'.._escaped.srt', 'English_Forced.srt', 'English_ CC.srt'});
    },
  );
}

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart' as aidoku;
import 'package:mangayomi/eval/aidoku/service.dart';
import 'package:mangayomi/models/source.dart';

/// The key the fixture package declares, which namespaces its settings.
const fixtureSourceKey = 'test.fixture';

/// An .aix package as the store serves it, base64 as it is installed: a
/// source.json, a placeholder main.wasm (the fake runner never reads it),
/// and the given settings and filters.
String fixtureAix({
  List<Map<String, dynamic>>? settings,
  List<Map<String, dynamic>>? filters,
}) {
  final archive = Archive();
  void add(String name, List<int> bytes) =>
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
  add(
    'Payload/source.json',
    utf8.encode(
      jsonEncode({
        'info': {
          'id': fixtureSourceKey,
          'name': 'Fixture',
          'version': 1,
          'url': 'https://fixture.example',
          'languages': ['en'],
        },
      }),
    ),
  );
  add('Payload/main.wasm', [0, 0x61, 0x73, 0x6d]);
  if (settings != null) {
    add('Payload/settings.json', utf8.encode(jsonEncode(settings)));
  }
  if (filters != null) {
    add('Payload/filters.json', utf8.encode(jsonEncode(filters)));
  }
  return base64Encode(ZipEncoder().encode(archive));
}

Source fixtureSource(String sourceCode, {int id = 1, String? headers}) =>
    Source(
        id: id,
        name: 'Fixture',
        lang: 'en',
        baseUrl: 'https://fixture.example',
        sourceCode: sourceCode,
      )
      ..sourceCodeLanguage = SourceCodeLanguage.aidoku
      ..headers = headers;

/// An engine that answers from Dart: no WASM, no network.
class FakeRunner implements aidoku.AidokuRunner {
  FakeRunner({
    this.features = const aidoku.SourceFeatures(),
    this.onMangaUpdate,
  });

  @override
  final aidoku.SourceFeatures features;

  /// What a detail load answers; the manga it was asked about by default.
  final aidoku.Manga Function(aidoku.Manga manga)? onMangaUpdate;

  /// Every manga the service asked about, in order.
  final askedManga = <aidoku.Manga>[];
  int filterCalls = 0;

  @override
  Future<aidoku.Manga> getMangaUpdate(
    aidoku.Manga manga, {
    bool needsDetails = false,
    bool needsChapters = false,
  }) async {
    askedManga.add(manga.copyWith());
    return onMangaUpdate?.call(manga) ?? manga;
  }

  @override
  Future<List<aidoku.Filter>> getSearchFilters() async {
    filterCalls++;
    return [];
  }

  @override
  Future<List<aidoku.Page>> getPageList(
    aidoku.Manga manga,
    aidoku.Chapter chapter,
  ) async => [];

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// An [AidokuExtensionService] whose engine is [runner] (or [runnerError],
/// thrown when the engine is made) and whose network is [client].
class FixtureAidokuService extends AidokuExtensionService {
  FixtureAidokuService(
    super.source, {
    FakeRunner? runner,
    this.runnerError,
    this.client,
  }) : runner = runner ?? FakeRunner();

  final FakeRunner runner;
  final Object? runnerError;
  final http.Client? client;

  @override
  Future<aidoku.AidokuRunner> createRunner(
    Uint8List wasmBytes,
    String sourceKey,
  ) async {
    if (runnerError != null) throw runnerError!;
    return runner;
  }

  @override
  http.Client createHttpClient() => client ?? super.createHttpClient();
}

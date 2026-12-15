import 'dart:io';

import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/eval/lib.dart';
import 'package:mangayomi/eval/lnreader/service.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/db_write_queue.dart';

void main() {
  late Directory directory;

  Source jsSource(int id, String code) => Source(
    id: id,
    name: 'Test source $id',
    lang: 'en',
    baseUrl: 'https://example.test',
    sourceCode: code,
  )..sourceCodeLanguage = SourceCodeLanguage.javascript;

  const working = '''
class DefaultExtension extends MProvider {
    getHeaders(url) {
        return { "referer": url };
    }
    async getPopular(page) {
        throw new Error("the site is down");
    }
}
''';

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

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('js_service');
    isar = await Isar.open(
      [SourceSchema, SourcePreferenceSchema, SourcePreferenceStringValueSchema],
      directory: directory.path,
      name: 'js_service_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    await dbWriteQueue.run(() async {});
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  group('freeing the engine', () {
    // Every call through withExtensionService made an engine with the whole
    // source in it, and dispose() never freed it.
    test('dispose frees the engine of a JS source', () {
      final service = JsExtensionService(jsSource(1, working));
      expect(service.getHeaders(), {'referer': 'https://example.test'});
      final id = service.runtime.getEngineInstanceId();

      service.dispose();

      expect(JavascriptRuntime.channelFunctionsRegistered, isNot(contains(id)));
    });

    test('dispose frees the engine of an LNReader plugin', () {
      final service = LNReaderExtensionService(
        Source(id: 2, name: 'Test plugin', sourceCode: 'exports.default = {};')
          ..sourceCodeLanguage = SourceCodeLanguage.lnreader,
      );
      service.getHeaders();
      final id = service.runtime.getEngineInstanceId();

      service.dispose();

      expect(JavascriptRuntime.channelFunctionsRegistered, isNot(contains(id)));
    });

    test('calls through withExtensionService leave no engine behind', () async {
      final source = jsSource(3, working);
      final engines = JavascriptRuntime.channelFunctionsRegistered.length;

      for (var i = 0; i < 20; i++) {
        await withExtensionService(
          source,
          '',
          (service) async => service.getHeaders(),
        );
      }

      expect(JavascriptRuntime.channelFunctionsRegistered.length, engines);
    });

    test('a source that fails to load frees its engine', () {
      final service = JsExtensionService(jsSource(4, 'this is not code'));
      final engines = JavascriptRuntime.channelFunctionsRegistered.length;

      for (var i = 0; i < 3; i++) {
        expect(service.getHeaders, throwsA(isA<Exception>()));
      }

      expect(JavascriptRuntime.channelFunctionsRegistered.length, engines);
    });
  });

  // A rejected promise used to bypass the message naming the source.
  test('a failing call says which source failed and why', () async {
    final service = JsExtensionService(jsSource(5, working));
    addTearDown(service.dispose);

    await expectLater(
      service.getPopular(1),
      throwsA(
        predicate(
          (e) =>
              '$e'.contains('Test source 5') &&
              '$e'.contains('getPopular') &&
              '$e'.contains('the site is down'),
        ),
      ),
    );
  });

  // Reading a setting with nothing stored asks the cached service for the
  // source's settings, and that service, still loading, loaded the source
  // again, which read the setting again: a stack overflow.
  test('a source reading a setting while it loads fails instead of '
      'recursing', () async {
    const code = '''
class DefaultExtension extends MProvider {
    constructor() {
        super();
        this.lang = new SharedPreferences().get("lang");
    }
    getHeaders(url) {
        return { "lang": this.lang };
    }
    getSourcePreferences() {
        return [{
            key: "lang",
            editTextPreference: {
                title: "Language",
                summary: "",
                value: "en",
                dialogTitle: "Language",
                dialogMessage: "",
            },
        }];
    }
}
''';
    final source = jsSource(6, code);
    await isar.writeTxn(() => isar.sources.put(source));
    final service = JsExtensionService(source);
    addTearDown(service.dispose);

    // The setting cannot be read yet, so the source fails to load, but it
    // fails once, with an error of its own.
    expect(service.getHeaders, throwsA(isNot(isA<StackOverflowError>())));
  });
}

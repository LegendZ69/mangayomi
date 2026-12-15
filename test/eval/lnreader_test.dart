import 'package:flutter_qjs/flutter_qjs.dart' show JavascriptRuntime;
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/lnreader/js_cheerio.dart';
import 'package:mangayomi/eval/lnreader/service.dart';
import 'package:mangayomi/models/source.dart';

void main() {
  group('LNReader JsCheerio Optimizations', () {
    test('ElementCollection batch find, text, and eq work properly', () async {
      final runtime = getJavascriptRuntime();
      final cheerio = JsCheerio(runtime)..init();

      const html = '''
        <div class="chapters">
          <a class="chap" href="/c1">Chapter 1</a>
          <a class="chap" href="/c2">Chapter 2</a>
          <a class="chap" href="/c3">Chapter 3</a>
        </div>
      ''';

      runtime.evaluate('''
        const \$ = load(${jsonStringEscape(html)});
        const links = \$(".chap");
        const joinedText = links.text();
        const firstText = links.eq(0).text();
        const lastText = links.eq(-1).text();
        const secondText = links.eq(1).text();
      ''');

      final joinedText = runtime.evaluate('joinedText').stringResult;
      expect(joinedText, contains('Chapter 1'));
      expect(joinedText, contains('Chapter 2'));
      expect(joinedText, contains('Chapter 3'));

      final firstText = runtime.evaluate('firstText').stringResult;
      expect(firstText.trim(), 'Chapter 1');

      final secondText = runtime.evaluate('secondText').stringResult;
      expect(secondText.trim(), 'Chapter 2');

      final lastText = runtime.evaluate('lastText').stringResult;
      expect(lastText.trim(), 'Chapter 3');

      cheerio.dispose();
      try {
        runtime.dispose();
      } catch (_) {}
    });

    test('ElementCollection each can break early on returning false', () async {
      final runtime = getJavascriptRuntime();
      final cheerio = JsCheerio(runtime)..init();

      const html = '''
        <ul>
          <li>Item 1</li>
          <li>Item 2</li>
          <li>Item 3</li>
        </ul>
      ''';

      runtime.evaluate('''
        const \$ = load(${jsonStringEscape(html)});
        let count = 0;
        \$("li").each((i, el) => {
          count++;
          if (i === 1) return false;
        });
      ''');

      final count = runtime.evaluate('count').rawResult;
      expect(count, 2);

      cheerio.dispose();
      try {
        runtime.dispose();
      } catch (_) {}
    });
  });

  // Plugins are the compiled LNReader code and use cheerio's API as
  // documented; where the shim differed it gave other results, not errors.
  group('LNReader JsCheerio follows cheerio', () {
    late JavascriptRuntime runtime;
    late JsCheerio cheerio;

    setUp(() {
      runtime = getJavascriptRuntime();
      cheerio = JsCheerio(runtime)..init();
      addTearDown(() {
        cheerio.dispose();
        try {
          runtime.dispose();
        } catch (_) {}
      });
    });

    dynamic eval(String code) {
      final result = runtime.evaluate(code);
      expect(result.isError, isFalse, reason: result.stringResult);
      return result.rawResult;
    }

    const html = '''
      <ul>
        <li><a class="chap" href="/c1">One</a></li>
        <li><a class="chap" href="/c2">Two</a></li>
        <li><a class="chap" href="/c3">Three</a></li>
      </ul>
    ''';

    test('length is a property', () {
      eval('var \$ = load(${jsonStringEscape(html)});');

      expect(eval('\$(".chap").length'), 3);
      expect(eval('\$(".none").length === 0'), true);
      expect(eval('\$(\$(".chap").get(0)).length'), 1);
    });

    test('map(...).get() is the list of values', () {
      eval('var \$ = load(${jsonStringEscape(html)});');

      expect(
        eval('\$(".chap").map((i, el) => \$(el).attr("href")).get().join(",")'),
        '/c1,/c2,/c3',
      );
      expect(eval('\$(".chap").get(-1) instanceof \$.Element'), true);
    });

    test('callbacks get the element as this', () {
      eval('''
        var \$ = load(${jsonStringEscape(html)});
        var names = [];
        \$("li").each(function () { names.push(\$(this).find("a").text()); });
        var kept = \$(".chap").filter(function () {
          return \$(this).text() !== "Two";
        }).length;
      ''');

      expect(eval('names.join(",")'), 'One,Two,Three');
      expect(eval('kept'), 2);
    });

    test('a missing element is an empty selection, not a crash', () {
      eval('var \$ = load(${jsonStringEscape(html)});');

      expect(eval('\$("li").eq(2).next().text()'), '');
      expect(eval('\$("li").eq(0).prev().length'), 0);
      expect(eval('\$(".none").first().find("a").length'), 0);
      expect(eval('\$(".none").last().next().attr("href")'), '');
      expect(eval('\$("li").eq(0).next().find("a").text()'), 'Two');
    });

    // Starting the keys from 0 again made a handle from an earlier document
    // answer for an element of the next one.
    test('handles of an earlier document never point into a later one', () {
      eval('''
        var \$a = load("<h1>Novel</h1><p>Summary</p>");
        var heading = \$a("h1");
        var \$pages = load("<div>" + "<i>x</i>".repeat(6000) + "</div>");
        \$pages("i");
        var \$b = load("<h1>Chapter page</h1>");
        var later = \$b("h1").text();
      ''');

      expect(eval('later'), 'Chapter page');
      expect(eval('heading.text()'), isNot('Chapter page'));
      expect(eval('\$a("h1").text()'), isNot('Chapter page'));
    });
  });

  group('LNReaderExtensionService storage and headers', () {
    test('storage get and set persist within session', () async {
      final source = Source()
        ..id = 12345
        ..name = 'TestNovelSource'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode = '''
          const storage = require("@libs/storage").storage;
          storage.set("token", "my_secret_token");
          exports.default = {
            headers: {
              "Authorization": "Bearer " + storage.get("token"),
              "Referer": "https://example.com"
            }
          };
        ''';

      final service = LNReaderExtensionService(source);
      final headers = service.getHeaders();
      expect(headers['Authorization'], 'Bearer my_secret_token');
      expect(headers['Referer'], 'https://example.com');

      service.dispose();
    });

    test('imageRequestInit headers take precedence', () async {
      final source = Source()
        ..id = 12345
        ..name = 'TestNovelSource'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode = '''
          exports.default = {
            headers: {
              "User-Agent": "LegacyUA"
            },
            imageRequestInit: {
              headers: {
                "User-Agent": "CustomLNReaderUA",
                "Referer": "https://novel.com"
              }
            }
          };
        ''';

      final service = LNReaderExtensionService(source);
      final headers = service.getHeaders();
      expect(headers['User-Agent'], 'CustomLNReaderUA');
      expect(headers['Referer'], 'https://novel.com');

      service.dispose();
    });

    test(
      'storage full API supports delete, clearAll, and getAllKeys',
      () async {
        final source = Source()
          ..id = 999
          ..name = 'StorageSource'
          ..sourceCodeLanguage = SourceCodeLanguage.lnreader
          ..sourceCode = '''
          const storageLib = require("@libs/storage");
          const storage = storageLib.storage;
          storage.set("k1", "val1");
          storage.set("k2", "val2");
          const val1 = storage.get("k1");
          const allBefore = storage.getAllKeys();
          storage.delete("k1");
          const afterDelete = storage.getAllKeys();
          storage.clearAll();
          const afterClear = storage.getAllKeys();

          exports.default = {
            val1: val1,
            allBefore: allBefore,
            afterDelete: afterDelete,
            afterClear: afterClear
          };
        ''';

        final service = LNReaderExtensionService(source);
        service.getHeaders(); // triggers _init
        final res = service.runtime
            .evaluate('JSON.stringify(extension)')
            .stringResult;
        expect(res, contains('val1'));
        expect(res, contains('"afterClear":[]'));

        service.dispose();
      },
    );

    test('@libs/fetch exports fetchText and fetchApi', () async {
      final source = Source()
        ..id = 888
        ..name = 'FetchSource'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode = '''
          const fetchLib = require("@libs/fetch");
          exports.default = {
            hasFetchApi: typeof fetchLib.fetchApi === "function",
            hasFetchText: typeof fetchLib.fetchText === "function"
          };
        ''';

      final service = LNReaderExtensionService(source);
      service.getHeaders();
      final res = service.runtime
          .evaluate('JSON.stringify(extension)')
          .stringResult;
      expect(res, contains('"hasFetchApi":true'));
      expect(res, contains('"hasFetchText":true'));

      service.dispose();
    });

    test('@libs/novelStatus includes STUB and Inactive', () async {
      final source = Source()
        ..id = 777
        ..name = 'StatusSource'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode = '''
          const statusLib = require("@libs/novelStatus");
          exports.default = {
            stub: statusLib.NovelStatus.STUB,
            inactive: statusLib.NovelStatus.Inactive,
            finished: statusLib.NovelStatus.PublishingFinished
          };
        ''';

      final service = LNReaderExtensionService(source);
      service.getHeaders();
      final res = service.runtime
          .evaluate('JSON.stringify(extension)')
          .stringResult;
      expect(res, contains('"stub":"STUB"'));
      expect(res, contains('"inactive":"Inactive"'));
      expect(res, contains('"finished":"Publishing Finished"'));

      service.dispose();
    });

    test('getDetail handles totalPages pagination and scanlator', () async {
      final source = Source()
        ..id = 555
        ..name = 'PagedNovelSource'
        ..baseUrl = 'https://pagednovel.com'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode = '''
          exports.default = {
            parseNovel: async (url) => {
              return {
                name: "Test Novel",
                path: url,
                cover: "https://cover.jpg",
                status: "Publishing Finished",
                totalPages: 2,
                chapters: [
                  { name: "Chapter 1", path: "/c1", scanlator: "Group A" }
                ]
              };
            },
            parsePage: async (novelPath, page) => {
              if (page === "2") {
                return {
                  chapters: [
                    { name: "Chapter 2", path: "/c2", scanlator: ["Group B", "Group C"] }
                  ]
                };
              }
              return { chapters: [] };
            }
          };
        ''';

      final service = LNReaderExtensionService(source);
      final manga = await service.getDetail('/novel/1');
      expect(manga.name, 'Test Novel');
      expect(manga.chapters!.length, 2);
      // reversed order: Chapter 2 first, Chapter 1 second
      expect(manga.chapters![0].name, 'Chapter 2');
      expect(manga.chapters![0].scanlator, 'Group B, Group C');
      expect(manga.chapters![1].name, 'Chapter 1');
      expect(manga.chapters![1].scanlator, 'Group A');

      service.dispose();
    });

    test(
      'getSourcePreferences maps LNReader pluginSettings correctly',
      () async {
        final source = Source()
          ..id = 444
          ..name = 'SettingsNovelSource'
          ..sourceCodeLanguage = SourceCodeLanguage.lnreader
          ..sourceCode = '''
          exports.default = {
            pluginSettings: {
              enableRomance: {
                label: "Enable Romance Filter",
                value: true,
                type: "Switch"
              },
              theme: {
                label: "Reader Theme",
                value: "dark",
                type: "Select",
                options: [
                  { label: "Light Theme", value: "light" },
                  { label: "Dark Theme", value: "dark" }
                ]
              },
              tags: {
                label: "Select Tags",
                value: ["isekai"],
                type: "CheckboxGroup",
                options: [
                  { label: "Isekai", value: "isekai" },
                  { label: "Fantasy", value: "fantasy" }
                ]
              },
              apiKey: {
                label: "Custom API Key",
                value: "abc-123",
                type: "Text"
              }
            }
          };
        ''';

        final service = LNReaderExtensionService(source);
        final prefs = service.getSourcePreferences();

        expect(prefs.length, 4);

        final switchPref = prefs.firstWhere((p) => p.key == 'enableRomance');
        expect(switchPref.switchPreferenceCompat, isNotNull);
        expect(
          switchPref.switchPreferenceCompat!.title,
          'Enable Romance Filter',
        );
        expect(switchPref.switchPreferenceCompat!.value, true);

        final selectPref = prefs.firstWhere((p) => p.key == 'theme');
        expect(selectPref.listPreference, isNotNull);
        expect(selectPref.listPreference!.title, 'Reader Theme');
        expect(selectPref.listPreference!.entries, [
          'Light Theme',
          'Dark Theme',
        ]);
        expect(selectPref.listPreference!.entryValues, ['light', 'dark']);
        expect(selectPref.listPreference!.valueIndex, 1);

        final checkPref = prefs.firstWhere((p) => p.key == 'tags');
        expect(checkPref.multiSelectListPreference, isNotNull);
        expect(checkPref.multiSelectListPreference!.title, 'Select Tags');
        expect(checkPref.multiSelectListPreference!.entries, [
          'Isekai',
          'Fantasy',
        ]);
        expect(checkPref.multiSelectListPreference!.values, ['isekai']);

        final textPref = prefs.firstWhere((p) => p.key == 'apiKey');
        expect(textPref.editTextPreference, isNotNull);
        expect(textPref.editTextPreference!.title, 'Custom API Key');
        expect(textPref.editTextPreference!.value, 'abc-123');

        service.dispose();
      },
    );

    test(
      'storage.get falls back to pluginSettings default if not overridden',
      () async {
        final source = Source()
          ..id = 333
          ..name = 'FallbackSource'
          ..sourceCodeLanguage = SourceCodeLanguage.lnreader
          ..sourceCode = '''
          const storage = require("@libs/storage").storage;
          exports.default = {
            pluginSettings: {
              serverUrl: {
                label: "Server URL",
                value: "https://fallback.domain.com",
                type: "Text"
              }
            },
            getServerUrl: () => storage.get("serverUrl")
          };
        ''';

        final service = LNReaderExtensionService(source);
        service.getHeaders(); // triggers _init
        final res = service.runtime
            .evaluate('extension.getServerUrl()')
            .stringResult;
        expect(res, 'https://fallback.domain.com');

        service.dispose();
      },
    );
  });

  LNReaderExtensionService serviceFor(String sourceCode) {
    final service = LNReaderExtensionService(
      Source()
        ..id = 2024
        ..name = 'FixtureNovels'
        ..baseUrl = 'https://novels.example'
        ..sourceCodeLanguage = SourceCodeLanguage.lnreader
        ..sourceCode = sourceCode,
    );
    addTearDown(service.dispose);
    return service;
  }

  // Every failure used to be answered with the call's default, so being
  // offline, a blocked site, an exception in the plugin and a plugin that
  // never loaded were all "No results", or "a novel with no path".
  group('LNReaderExtensionService failures reach the reader', () {
    test('a plugin that fails to load says so', () async {
      final service = serviceFor('''
        throw new Error("dayjs.extend is not a function");
        exports.default = { popularNovels: async () => [] };
      ''');

      await expectLater(
        service.getPopular(1),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('FixtureNovels') &&
                '$e'.contains('loading the plugin') &&
                '$e'.contains('dayjs.extend is not a function'),
          ),
        ),
      );
    });

    test('an error in a listing is not an empty listing', () async {
      final service = serviceFor('''
        exports.default = {
          popularNovels: async () => { throw new Error("boom"); },
          searchNovels: async () => { throw new Error("blocked"); }
        };
      ''');

      for (final (call, said) in [
        (() => service.getPopular(1), 'boom'),
        (() => service.getLatestUpdates(1), 'boom'),
        (() => service.search('query', 1, []), 'blocked'),
      ]) {
        await expectLater(
          call(),
          throwsA(
            predicate(
              (e) => '$e'.contains('FixtureNovels') && '$e'.contains(said),
            ),
          ),
        );
      }
    });

    test('an error opening a novel is not a novel with no path', () async {
      final service = serviceFor('''
        exports.default = {
          parseNovel: async () => { throw new Error("offline"); }
        };
      ''');

      await expectLater(
        service.getDetail('/novel/1'),
        throwsA(
          predicate(
            (e) =>
                '$e'.contains('FixtureNovels') &&
                '$e'.contains('offline') &&
                !'$e'.contains('no path'),
          ),
        ),
      );
    });

    test('a plugin that answers nothing still gives an empty page', () async {
      final service = serviceFor('''
        exports.default = { popularNovels: async () => undefined };
      ''');

      final page = await service.getPopular(1);

      expect(page.list, isEmpty);
    });

    test('a failed chapter page is not the last page', () async {
      final service = serviceFor('''
        exports.default = {
          parseNovel: async (url) => ({
            name: "Paged",
            path: url,
            totalPages: 3,
            chapters: [{ name: "Chapter 1", path: "/c1" }]
          }),
          parsePage: async (path, page) => {
            if (page === "3") throw new Error("HTTP 503");
            return { chapters: [{ name: "Chapter " + page, path: "/c" + page }] };
          }
        };
      ''');

      await expectLater(
        service.getDetail('/novel/1'),
        throwsA(predicate((e) => '$e'.contains('HTTP 503'))),
      );
    });

    test('without a page count, a failing page ends the walk', () async {
      final service = serviceFor('''
        exports.default = {
          parseNovel: async (url) => ({ name: "Walked", path: url }),
          parsePage: async (path, page) => {
            if (page === "3") throw new Error("HTTP 404");
            return {
              chapters: [1, 2, 3, 4, 5].map((n) => ({
                name: "Chapter " + page + "." + n,
                path: "/c" + page + "-" + n
              }))
            };
          }
        };
      ''');

      final manga = await service.getDetail('/novel/1');

      expect(manga.chapters, hasLength(10));
      expect(manga.chapters!.first.name, 'Chapter 2.5');
      expect(manga.chapters!.last.name, 'Chapter 1.1');
    });

    test('a plugin with no parsePage keeps the chapters it listed', () async {
      final service = serviceFor('''
        exports.default = {
          parseNovel: async (url) => ({
            name: "Whole",
            path: url,
            totalPages: 3,
            chapters: [{ name: "Chapter 1", path: "/c1" }]
          })
        };
      ''');

      final manga = await service.getDetail('/novel/1');

      expect(manga.chapters!.single.name, 'Chapter 1');
    });
  });

  group('LNReaderExtensionService listings end', () {
    // The plugin API has no "has next page": an empty page is the end. Always
    // answering true left "Load more" up for good.
    test('an empty page has no next page, a filled one has', () async {
      final service = serviceFor('''
        const novels = (page) => page > 2
          ? []
          : [{ name: "Novel " + page, path: "/novel/" + page }];
        exports.default = {
          popularNovels: async (page) => novels(page),
          searchNovels: async (query, page) => novels(page)
        };
      ''');

      expect((await service.getPopular(2)).hasNextPage, isTrue);
      expect((await service.getPopular(3)).hasNextPage, isFalse);
      expect((await service.getLatestUpdates(2)).hasNextPage, isTrue);
      expect((await service.getLatestUpdates(3)).hasNextPage, isFalse);
      expect((await service.search('q', 2, [])).hasNextPage, isTrue);
      expect((await service.search('q', 3, [])).hasNextPage, isFalse);
    });
  });

  // One page after another, a long novel took longer than the caller waits
  // for the worker (40 s), so it could never be opened.
  group('LNReaderExtensionService chapter pages', () {
    const slowPages = '''
      let inFlight = 0;
      let mostInFlight = 0;
      const lastPage = LAST_PAGE;
      exports.default = {
        mostInFlight: () => mostInFlight,
        parseNovel: async (url) => ({
          name: "Long",
          path: url,
          totalPages: 9,
          chapters: [{ name: "Chapter 1", path: "/c1" }]
        }),
        parsePage: (path, page) => new Promise((resolve) => {
          inFlight++;
          mostInFlight = Math.max(mostInFlight, inFlight);
          // Later pages answer first, so order has to come from the page
          // number and not from who answered first.
          setTimeout(() => {
            inFlight--;
            resolve({
              chapters: Number(page) > lastPage
                ? []
                : [{ name: "Chapter " + page, path: "/c" + page }]
            });
          }, 100 - Number(page) * 10);
        })
      };
    ''';

    test('are asked for a few at a time and kept in order', () async {
      final service = serviceFor(slowPages.replaceFirst('LAST_PAGE', '9'));

      final manga = await service.getDetail('/novel/1');

      expect(manga.chapters!.map((c) => c.name), [
        for (var page = 9; page >= 1; page--) 'Chapter $page',
      ]);
      final mostInFlight = service.runtime
          .evaluate('extension.mostInFlight()')
          .rawResult;
      expect(mostInFlight, 4);
    });

    test('stop at the first empty page', () async {
      final service = serviceFor(slowPages.replaceFirst('LAST_PAGE', '3'));

      final manga = await service.getDetail('/novel/1');

      expect(manga.chapters!.map((c) => c.name), [
        'Chapter 3',
        'Chapter 2',
        'Chapter 1',
      ]);
    });
  });
}

String jsonStringEscape(String s) {
  return '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';
}

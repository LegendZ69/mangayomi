import 'package:d4rt/d4rt.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/dart/bridge/bridge_cast.dart';
import 'package:mangayomi/eval/dart/bridge/m_chapter.dart';
import 'package:mangayomi/eval/dart/bridge/m_provider.dart';
import 'package:mangayomi/eval/dart/bridge/registrer.dart';
import 'package:mangayomi/eval/model/filter.dart';
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/models/video.dart';

/// Runs [body] as an extension's `main()` with the app's bridges registered,
/// and hands back what it returned.
Object? _run(String body) {
  final interpreter = D4rt();
  RegistrerBridge.registerBridge(interpreter);
  return interpreter.execute(
    source:
        '''
import 'package:mangayomi/bridge_lib.dart';
main() {
  $body
}
''',
  );
}

/// A runtime that records what was done to it, standing in for QuickJS, which
/// has no native library under `flutter test`.
class _FakeRuntime extends FlutterJsPlatformEmpty {
  _FakeRuntime({this.throws = false});

  final bool throws;
  int disposed = 0;

  @override
  JsEvalResult evaluate(String code, {String? sourceUrl}) {
    if (throws) throw StateError('engine failed');
    return JsEvalResult('token=$code', <String, Object>{'raw': code});
  }

  @override
  Future<JsEvalResult> evaluateAsync(String code, {String? sourceUrl}) async =>
      evaluate(code);

  @override
  void dispose() => disposed++;

  @override
  String getEngineInstanceId() => 'fake-${identityHashCode(this)}';
}

void main() {
  group('a list of bridged objects', () {
    test('built with a literal reaches the app as chapters', () {
      final manga = _run('''
return MManga(name: 'x', chapters: [MChapter(name: 'a', url: '/a')]);
''') as MManga;

      expect(manga.chapters!.single.name, 'a');
      expect(manga.toJson()['chapters'], hasLength(1));
    });

    test('built with map(...).toList() and assigned is read as chapters', () {
      final manga = _run('''
final m = MManga(name: 'x');
m.chapters = ['a', 'b'].map((n) => MChapter(name: n)).toList();
return m;
''') as MManga;

      expect(manga.chapters!.map((c) => c.name), ['a', 'b']);
    });

    test('stays the script\'s list when filled after the assignment', () {
      final manga = _run('''
final m = MManga(name: 'x');
final chapters = <MChapter>[];
m.chapters = chapters;
chapters.add(MChapter(name: 'late'));
return m;
''') as MManga;

      expect(manga.chapters!.single.name, 'late');
    });

    test('given to MPages is a list of manga', () {
      final pages = _run(
        "return MPages([MManga(name: 'a', link: '/a')], false);",
      ) as MPages;

      expect(pages.list.single.name, 'a');
      expect(pages.hasNextPage, isFalse);
    });

    test('given to MVideo as subtitles and audios is a list of tracks', () {
      final video = _run('''
return MVideo('u', 'q', 'o',
    subtitles: [MTrack(file: 'a.vtt', label: 'en')],
    audios: []);
''') as Video;

      expect(video.subtitles!.single.file, 'a.vtt');
      expect(video.audios, isEmpty);
    });

    test('assigned to a video\'s subtitles is a list of tracks', () {
      final video = _run('''
final v = MVideo('u', 'q', 'o');
v.subtitles = [MTrack(file: 'a.vtt', label: 'en')];
return v;
''') as Video;

      expect(video.subtitles!.single.label, 'en');
    });

    test('unwraps without the interpreter too', () {
      final chapter = MChapter(name: 'a');
      final wrapped = BridgedInstance(
        MChapterBridge().mChapterBridgedClass,
        chapter,
      );

      expect(
        asBridgedList<MChapter>(<Object?>[wrapped], 'MManga.chapters')!.single,
        same(chapter),
      );
    });
  });

  group('MChapter(...)', () {
    test('keeps each named argument in its own field', () {
      final withScanlator = _run(
        "return MChapter(name: 'a', url: 'b', scanlator: 'G');",
      ) as MChapter;
      expect(withScanlator.scanlator, 'G');
      expect(withScanlator.thumbnailUrl, isNull);
      expect(withScanlator.description, isNull);
      expect(withScanlator.downloadSize, isNull);
      expect(withScanlator.duration, isNull);

      final episode = _run('''
return MChapter(name: 'a', thumbnailUrl: 't.jpg', description: 'd',
    downloadSize: '1 MB', duration: '24:00');
''') as MChapter;
      expect(episode.scanlator, isNull);
      expect(episode.thumbnailUrl, 't.jpg');
      expect(episode.description, 'd');
      expect(episode.downloadSize, '1 MB');
      expect(episode.duration, '24:00');
    });
  });

  group('filters', () {
    test('a CheckBoxFilter starts in the state the extension gave it', () {
      expect(
        (_run(
          "return CheckBoxFilter('Safe', 'safe', state: true);",
        ) as CheckBoxFilter).state,
        isTrue,
      );
      expect(
        (_run(
          "return CheckBoxFilter('Safe', 'safe');",
        ) as CheckBoxFilter).state,
        isFalse,
      );
    });

    test('a TriStateFilter starts in the state the extension gave it', () {
      final filter = _run(
        "return TriStateFilter('Action', 'action', 'genre', state: 2);",
      ) as TriStateFilter;

      expect(filter.state, 2);
      expect(filter.type, 'genre');
    });

    test('a SeparatorFilter\'s type is its type', () {
      expect(_run("return SeparatorFilter('x').type;"), 'x');
    });
  });

  test('decryptAESGCM takes the tag as optional', () {
    // Not valid ciphertext: MBridge hands it back unchanged, which is all
    // that matters here, the point being that the call gets that far.
    expect(
      _run("return decryptAESGCM('AAAA', '${'00' * 16}', '${'00' * 12}');"),
      'AAAA',
    );
  });

  group('evalJs', () {
    test('gives the script a String and frees the runtime', () async {
      final runtime = _FakeRuntime();
      final channels = JavascriptRuntime.channelFunctionsRegistered;
      channels[runtime.getEngineInstanceId()] = {};

      final result = await evalJsAsString('1', newRuntime: () => runtime);

      expect(result, isA<String>());
      expect(result, 'token=1');
      expect(runtime.disposed, 1);
      expect(channels, isNot(contains(runtime.getEngineInstanceId())));
    });

    test('the synchronous one does the same', () {
      final runtime = _FakeRuntime();

      expect(evalJsSyncAsString('2', newRuntime: () => runtime), 'token=2');
      expect(runtime.disposed, 1);
    });

    test('frees the runtime when the evaluation throws', () async {
      final runtime = _FakeRuntime(throws: true);

      await expectLater(
        evalJsAsString('x', newRuntime: () => runtime),
        throwsStateError,
      );
      expect(runtime.disposed, 1);
      expect(
        () => evalJsSyncAsString('x', newRuntime: () => runtime),
        throwsStateError,
      );
      expect(runtime.disposed, 2);
    });
  });
}

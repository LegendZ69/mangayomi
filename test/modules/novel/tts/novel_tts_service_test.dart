import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/novel/tts/novel_tts_service.dart';

/// The read-aloud service against a stand-in for the platform's engine, which
/// answers on flutter_tts' channel and reports back as the real one does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final tts = NovelTtsService.instance;
  const channel = MethodChannel('flutter_tts');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// Every call the engine was sent, as `method` or `method:argument`.
  final calls = <String>[];

  /// Delays the engine's answer to a method, when set.
  final pending = <String, Completer<void>>{};

  /// Whether a speak is reported started and finished at once, as a short
  /// line is.
  var finishAtOnce = false;

  Future<void> report(String method) async {
    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
      (_) {},
    );
  }

  setUp(() {
    calls.clear();
    pending.clear();
    finishAtOnce = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(
        call.arguments == null
            ? call.method
            : '${call.method}:${call.arguments}',
      );
      await pending[call.method]?.future;
      if (call.method == 'speak' && finishAtOnce) {
        scheduleMicrotask(() async {
          await report('speak.onStart');
          await report('speak.onComplete');
        });
      }
      return 1;
    });
  });

  tearDown(() async {
    await tts.stop();
    messenger.setMockMethodCallHandler(channel, null);
  });

  // Real time, but far inside the half second a manual stop is given.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 10));

  const chapter =
      '<div id="readerViewContent"><p>One, a longer line.</p>'
      '<p>Yes.</p><p>Three, after it.</p><p>Four.</p></div>';

  group('paragraphs', () {
    test('bare text between <br>s is one paragraph a line', () {
      expect(
        tts.extractParagraphs(
          '<div id="readerViewContent">One.<br><br>Two.<br>Three.</div>',
        ),
        ['One.', 'Two.', 'Three.'],
      );
    });

    test('text beside <p>s is read too, in its place', () {
      expect(
        tts.extractParagraphs(
          '<div id="readerViewContent">An intro <b>in bold</b>'
          '<p>First.</p>Between.<p>Last.</p></div>',
        ),
        ['An intro in bold', 'First.', 'Between.', 'Last.'],
      );
    });

    test('a chapter of <p>s is read as before', () {
      expect(tts.extractParagraphs(chapter), [
        'One, a longer line.',
        'Yes.',
        'Three, after it.',
        'Four.',
      ]);
      final (html, count) = tts.highlightHtml(chapter, 1);
      expect(count, 4);
      expect(html, isNot(contains('data-tts-unit')));
    });

    test('the highlight marks the same line the voice reads', () {
      const html = '<div id="readerViewContent">One.<br>Two.<br>Three.</div>';
      final (marked, count) = tts.highlightHtml(html, 1);
      expect(count, 3);
      expect(
        marked,
        contains('data-tts-index="1" data-tts-active="true">Two.</span>'),
      );
    });
  });

  test('a short line after a skip still leads on to the next', () async {
    await tts.speak(chapter);
    expect(tts.currentIndex, 0);

    // 'Yes.' is over well within the window a skip opens.
    finishAtOnce = true;
    await tts.skipNext();
    await settle();
    await settle();

    expect(tts.currentIndex, greaterThanOrEqualTo(2));
    expect(calls, contains('speak:Three, after it.'));
  }, skip: Platform.isLinux ? 'no engine on Linux' : false);

  test(
    'a stop while the engine is set up keeps the voice from starting',
    () async {
      pending['setPitch'] = Completer<void>();
      final speaking = tts.speak(chapter);
      await settle();
      expect(calls, contains('setPitch:1.0'));

      // The reader closes now.
      await tts.stop();
      pending['setPitch']!.complete();
      await speaking;

      expect(tts.state, TtsState.stopped);
      expect(calls.where((c) => c.startsWith('speak:')), isEmpty);
    },
    skip: Platform.isLinux ? 'no engine on Linux' : false,
  );

  test(
    'back to the default language, the chosen one is not spoken again',
    () async {
      await tts.setLanguage('ja-JP');
      await tts.clearLanguage();
      calls.clear();

      await tts.speak(chapter);

      expect(calls, isNot(contains('setLanguage:ja-JP')));
    },
    skip: Platform.isLinux ? 'no engine on Linux' : false,
  );

  test('the default language is the device one', () async {
    await tts.setLanguage('ja-JP');
    calls.clear();

    await tts.clearLanguage();

    final locale = PlatformDispatcher.instance.locale;
    expect(calls, ['setLanguage:${locale.toLanguageTag()}']);
  }, skip: Platform.isLinux ? 'no engine on Linux' : false);
}

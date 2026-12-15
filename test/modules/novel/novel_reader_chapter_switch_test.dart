import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/novel/novel_reader_view.dart';
import 'package:mangayomi/services/screen_brightness.dart';
import 'package:mangayomi/services/volume_keys.dart';
import 'package:material_ui/material_ui.dart';

import 'novel_reader_fixture.dart';

const _wakelockChannel =
    'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
const _volumeKeysChannel = MethodChannel('com.kodjodevf.mangayomi.volume_keys');
const _brightnessChannel = MethodChannel(
  'com.kodjodevf.mangayomi.screen_brightness',
);

/// Reads the wakelock plugin's message, its toggle written as a type of
/// its own (129) around a list.
class _WakelockCodec extends StandardMessageCodec {
  const _WakelockCodec();

  @override
  Object? readValueOfType(int type, ReadBuffer buffer) =>
      type == 129 ? readValue(buffer) : super.readValueOfType(type, buffer);
}

/// A chapter switch replaces the reader's route: the old reader is disposed
/// once the new one has taken the screen. A file of its own, as its readers
/// write (see [NovelReaderFixture]).
void main() {
  final fixture = NovelReaderFixture()..register();

  testWidgets('the next chapter keeps the screen as it set it', (tester) async {
    bool? wakelock;
    String? volumeKeys;
    String? brightness;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(_wakelockChannel, (message) async {
      final args = const _WakelockCodec().decodeMessage(message) as List;
      wakelock = (args.single as List).single as bool;
      return const StandardMessageCodec().encodeMessage(<Object?>[null]);
    });
    VolumeKeys.debugSupported = true;
    messenger.setMockMethodCallHandler(_volumeKeysChannel, (call) async {
      volumeKeys = call.method;
      return null;
    });
    ScreenBrightness.debugSupported = true;
    messenger.setMockMethodCallHandler(_brightnessChannel, (call) async {
      brightness = call.method;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_volumeKeysChannel, null);
      messenger.setMockMethodCallHandler(_brightnessChannel, null);
      VolumeKeys.debugSupported = null;
      ScreenBrightness.debugSupported = null;
    });

    final first = fixture.chapter;
    final next = Chapter(mangaId: first.mangaId, name: 'Chapter 2', url: '/2');
    isar.writeTxnSync(() {
      isar.settings.putSync(
        isar.settings.getSync(227)!
          ..keepScreenOnReader = true
          ..volumeKeysPaging = true
          ..readerScreenBrightness = 50,
      );
      next.manga.value = first.manga.value;
      isar.chapters.putSync(next);
      next.manga.saveSync();
    });

    await fixture.open(tester, () => ('<p>Text</p>', null));
    expect((wakelock, volumeKeys, brightness), (true, 'enable', 'set'));

    // As the reader's next chapter does: the route replaced, with its
    // transition.
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => NovelReaderView(chapterId: next.id!),
            ),
          ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    final held = (wakelock, volumeKeys, brightness);
    final readers = find.byType(NovelReaderView).evaluate().length;

    // Closed by unmounting, as the fixture says; the last reader gives the
    // screen back.
    await tester.pumpWidget(const SizedBox());
    await fixture.settleWrites(tester);
    expect(readers, 1);
    expect(held, (true, 'enable', 'set'));
    expect((wakelock, volumeKeys, brightness), (false, 'disable', 'reset'));
  });
}

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/custom_button.dart';
import 'package:mangayomi/modules/anime/mixins/anime_mpv_bridge_mixin.dart';
import 'package:path/path.dart' as path;

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mangayomi-mpv-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  group('custom buttons script', () {
    test('is not written where mpv loads scripts by itself', () {
      final file = customButtonsScriptFile(directory);
      expect(path.dirname(file.path), directory.path);
      expect(path.split(file.path), isNot(contains('scripts')));
    });

    test('the copy an older version left in scripts/ is removed', () async {
      final scripts = Directory(path.join(directory.path, 'scripts'))
        ..createSync();
      final stale = File(path.join(scripts.path, 'init_custom_buttons.lua'))
        ..writeAsStringSync('-- old buttons');
      final bundled = File(path.join(scripts.path, 'chapter_titles.lua'))
        ..writeAsStringSync('-- bundled');

      await removeAutoLoadedCustomButtonsScript(directory);

      expect(stale.existsSync(), isFalse);
      expect(bundled.existsSync(), isTrue);
      // Nothing to remove is not an error.
      await removeAutoLoadedCustomButtonsScript(directory);
    });
  });

  test('a button changed from Lua is a new value for its listeners', () {
    final notifier = ValueNotifier<ActiveCustomButton?>(
      ActiveCustomButton(
        currentTitle: 'Skip',
        visible: true,
        button: CustomButton(title: 'Skip', codePress: '', pos: 0),
        onPress: () {},
        onLongPress: () {},
      ),
    );
    var notified = 0;
    notifier.addListener(() => notified++);

    notifier.value = updatedCustomButton(notifier.value!, currentTitle: 'Undo');
    notifier.value = updatedCustomButton(notifier.value!, visible: false);

    expect(notified, 2);
    expect(notifier.value!.currentTitle, 'Undo');
    expect(notifier.value!.visible, isFalse);
    expect(notifier.value!.button.title, 'Skip');
  });

  test('the bundled font is copied once per run', () async {
    final target = File(path.join(directory.path, 'fonts', 'subfont.ttf'));
    var loads = 0;
    Future<ByteData> load() async {
      loads++;
      return ByteData.sublistView(Uint8List.fromList([1, 2, 3]));
    }

    await copyBundledFont(target, load);
    await copyBundledFont(target, load);
    expect(loads, 1);
    expect(target.readAsBytesSync(), [1, 2, 3]);

    // Gone since: written again.
    target.deleteSync();
    await copyBundledFont(target, load);
    expect(loads, 2);
    expect(target.existsSync(), isTrue);
  });
}

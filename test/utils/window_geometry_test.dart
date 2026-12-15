// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/window_geometry.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

/// A laptop screen, with a menu bar or taskbar outside its visible area.
const _laptop = Rect.fromLTWH(0, 25, 1440, 875);

/// A monitor placed to the left of the laptop.
const _leftMonitor = Rect.fromLTWH(-1920, 0, 1920, 1080);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const windowChannel = MethodChannel('window_manager');
  const screenChannel = MethodChannel(
    'dev.leanflutter.plugins/screen_retriever',
  );

  late Directory directory;
  late File file;
  late List<MethodCall> calls;
  late List<Rect> displays;
  var bounds = const Rect.fromLTWH(100, 100, 800, 600);
  var fullScreen = false;
  var minimized = false;
  var maximized = false;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('window_geometry');
    file = File('${directory.path}/window_geometry.json');
    PathProviderPlatform.instance = _Paths(directory.path);
    WindowGeometry.debugReset();
    calls = [];
    displays = [_laptop];
    bounds = const Rect.fromLTWH(100, 100, 800, 600);
    fullScreen = minimized = maximized = false;
    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'isFullScreen' => fullScreen,
        'isMinimized' => minimized,
        'isMaximized' => maximized,
        'getBounds' => {
          'x': bounds.left,
          'y': bounds.top,
          'width': bounds.width,
          'height': bounds.height,
        },
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(screenChannel, (call) async {
      if (call.method != 'getAllDisplays') return null;
      return {
        'displays': [
          for (final (i, d) in displays.indexed)
            {
              'id': '$i',
              'size': {'width': d.width, 'height': d.height},
              'visiblePosition': {'dx': d.left, 'dy': d.top},
              'visibleSize': {'width': d.width, 'height': d.height},
            },
        ],
      };
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(windowChannel, null);
    messenger.setMockMethodCallHandler(screenChannel, null);
    directory.deleteSync(recursive: true);
  });

  Map<String, dynamic> saved() =>
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

  /// The positions restore() asked the window to move to.
  List<Offset> movedTo() => [
    for (final call in calls)
      if (call.method == 'setBounds' && call.arguments['x'] != null)
        Offset(call.arguments['x'] as double, call.arguments['y'] as double),
  ];

  group('restorablePosition', () {
    test('keeps a position whose title bar is on a display', () {
      const inside = Rect.fromLTWH(200, 100, 800, 600);
      expect(
        WindowGeometry.restorablePosition(inside, [_laptop]),
        inside.topLeft,
      );
      const onLeft = Rect.fromLTWH(-1500, 50, 800, 600);
      expect(
        WindowGeometry.restorablePosition(onLeft, [_laptop, _leftMonitor]),
        onLeft.topLeft,
      );
    });

    test('drops a position on no connected display', () {
      expect(
        WindowGeometry.restorablePosition(
          const Rect.fromLTWH(2600, 100, 800, 600),
          [_laptop],
        ),
        isNull,
      );
      expect(
        WindowGeometry.restorablePosition(
          const Rect.fromLTWH(-1500, 50, 800, 600),
          [_laptop],
        ),
        isNull,
      );
      // Windows' position for a minimized window.
      expect(
        WindowGeometry.restorablePosition(
          const Rect.fromLTWH(-32000, -32000, 160, 28),
          [_laptop],
        ),
        isNull,
      );
    });

    test('drops a position that leaves only a sliver on screen', () {
      // 40 px of the window's width.
      expect(
        WindowGeometry.restorablePosition(
          const Rect.fromLTWH(1400, 100, 800, 600),
          [_laptop],
        ),
        isNull,
      );
      // The title bar above the top of the visible area.
      expect(
        WindowGeometry.restorablePosition(
          const Rect.fromLTWH(100, -500, 800, 600),
          [_laptop],
        ),
        isNull,
      );
    });

    test('keeps the position when no display is known', () {
      const anywhere = Rect.fromLTWH(2600, 100, 800, 600);
      expect(
        WindowGeometry.restorablePosition(anywhere, const []),
        anywhere.topLeft,
      );
    });
  });

  group('restore', () {
    test('moves the window back onto a display that is still there', () async {
      file.writeAsStringSync(
        jsonEncode({'width': 800, 'height': 600, 'x': 200, 'y': 100}),
      );
      await WindowGeometry.restore();
      expect(movedTo(), [const Offset(200, 100)]);
    });

    test('leaves the window in place when its display is gone', () async {
      file.writeAsStringSync(
        jsonEncode({'width': 800, 'height': 600, 'x': 2600, 'y': 100}),
      );
      await WindowGeometry.restore();
      expect(movedTo(), isEmpty);
      // The size is still restored.
      expect(
        calls.where(
          (c) => c.method == 'setBounds' && c.arguments['width'] == 800.0,
        ),
        hasLength(1),
      );
    });
  });

  group('save', () {
    test('writes the window bounds', () async {
      await WindowGeometry.save();
      expect(saved(), {
        'width': 800.0,
        'height': 600.0,
        'x': 100.0,
        'y': 100.0,
        'isMaximized': false,
      });
    });

    test('keeps the last geometry while full screen or minimized', () async {
      await WindowGeometry.save();
      final before = file.readAsStringSync();

      fullScreen = true;
      bounds = const Rect.fromLTWH(0, 0, 1440, 900);
      await WindowGeometry.save();
      expect(file.readAsStringSync(), before);

      fullScreen = false;
      minimized = true;
      bounds = const Rect.fromLTWH(-32000, -32000, 160, 28);
      await WindowGeometry.save();
      expect(file.readAsStringSync(), before);
    });

    test('saves the normal bounds of a maximized window', () async {
      await WindowGeometry.save();
      maximized = true;
      bounds = const Rect.fromLTWH(-8, -8, 1456, 916);
      await WindowGeometry.save();
      expect(saved(), {
        'width': 800.0,
        'height': 600.0,
        'x': 100.0,
        'y': 100.0,
        'isMaximized': true,
      });
    });

    test('a burst of saves runs one at a time and keeps the last', () async {
      final saves = <Future<void>>[];
      for (var i = 0; i < 20; i++) {
        bounds = Rect.fromLTWH(i * 37.5, 100, 800 + i * 1000.25, 600);
        saves.add(WindowGeometry.save());
      }
      await Future.wait(saves);
      // The first save, then one more for everything asked for meanwhile;
      // never two writes at once.
      expect(calls.where((c) => c.method == 'getBounds'), hasLength(2));
      expect(saved()['x'], 19 * 37.5);
      expect(saved()['width'], 800 + 19 * 1000.25);
    });
  });
}

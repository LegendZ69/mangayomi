import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/manga/reader/widgets/double_page_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_view/photo_view.dart';

/// The reader keeps a spread's page turns off while it is zoomed, and turns
/// them back on from what the spread reports.
void main() {
  late Directory directory;

  setUpAll(() async {
    // The binding answers every request with a 400: step out of it for the
    // one download of the Isar core.
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('double_page_zoom');
    isar = await Isar.open(
      [SettingsSchema, SourceSchema],
      directory: directory.path,
      name: 'double_page_zoom_${directory.path.hashCode}',
    );
    isar.writeTxnSync(() => isar.settings.putSync(Settings()..id = 227));
  });

  tearDown(() async {
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('resetting a zoomed spread reports it no longer zoomed', (
    tester,
  ) async {
    final zoomed = <bool>[];
    late PhotoViewController controller;
    await tester.pumpWidget(
      MaterialApp(
        home: DoublePageView.paged(
          pages: const [],
          backgroundColor: BackgroundColor.black,
          scrollDirection: Axis.horizontal,
          onZoomChanged: zoomed.add,
          onControllerChanged: (c, attached) {
            if (attached) controller = c;
          },
        ),
      ),
    );

    controller.scale = 2;
    await tester.pump();
    expect(zoomed.last, isTrue);

    // What the zoom-out and zoom-reset keys do. The initial value has no
    // scale, and reading it threw: the reader stayed "zoomed", its pages
    // no longer turning.
    controller.reset();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(zoomed.last, isFalse);
  });
}

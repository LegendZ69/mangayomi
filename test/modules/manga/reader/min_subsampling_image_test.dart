import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/src/min_subsampling_image_view.dart';
import 'package:mangayomi/modules/manga/reader/subsampling_scale_image_view/subsampling_scale_image_view.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/services/reader/u_chap_data_preload.dart';
import 'package:material_ui/material_ui.dart';

class _Black extends BackgroundColorState {
  @override
  BackgroundColor build() => BackgroundColor.black;
}

void main() {
  tearDown(() => ffiImageDecoder.stop());

  testWidgets('a page the decoder cannot read, cropped, ends on the error '
      'state instead of loading for good', (tester) async {
    // No such file: the decoder answers with null, as it does a cancel.
    final page = UChapDataPreload(
      null,
      null,
      PageUrl(''),
      true,
      null,
      0,
      null,
      0,
    )..resolvedFilePath = '/nonexistent/mangayomi/page.jpg';
    final failed = Completer<void>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [backgroundColorStateProvider.overrideWith(_Black.new)],
        child: MaterialApp(
          home: MinSubsamplingImage(
            data: page,
            fit: BoxFit.contain,
            cropBorders: true,
            isHorizontal: false,
            failedToLoadImage: (value) {
              if (value && !failed.isCompleted) failed.complete();
            },
            loadStateChanged: (state) => Text(state.loadState.name),
          ),
        ),
      ),
    );

    // The decoder isolate answers in real time, and what follows its answer
    // runs in the test's own time: both are let run, in turns.
    for (var i = 0; i < 200 && !failed.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pump();

    expect(find.text(LoadState.failed.name), findsOneWidget);
  });
}

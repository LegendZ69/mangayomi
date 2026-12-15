import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/modules/more/data_and_storage/widgets/download_index_tile.dart';
import 'package:mangayomi/router/router.dart';
import 'package:mangayomi/services/download_index.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

void main() {
  DownloadIndexDiff? applied;

  Future<void> pump(
    WidgetTester tester,
    Future<DownloadIndexDiff> Function() check,
  ) async {
    applied = null;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        builder: BotToastInit(),
        navigatorObservers: [BotToastNavigatorObserver()],
        theme: buildShioriTheme(
          brightness: Brightness.light,
          colors: FlexColor.schemesList[2].light,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: DownloadIndexTile(
            check: check,
            apply: (diff) async => applied = diff,
          ),
        ),
      ),
    );
  }

  /// Lets the toast in and then times it out, so no timer outlives the test.
  Future<void> settleToast(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> dismissToast(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
  }

  testWidgets('says every download is there when nothing is wrong', (
    tester,
  ) async {
    await pump(tester, () async => const DownloadIndexDiff(checked: 412));
    await tester.tap(find.text('Check downloads'));
    await settleToast(tester);

    expect(find.text('All 412 downloads are on disk'), findsOneWidget);
    expect(applied, isNull);
    await dismissToast(tester);
  });

  testWidgets('shows it is working while the disk is read', (tester) async {
    final done = Completer<DownloadIndexDiff>();
    await pump(tester, () => done.future);
    await tester.tap(find.text('Check downloads'));
    await tester.pump();

    expect(find.byType(ShioriLoading), findsOneWidget);
    final tile = tester.widget<ListTile>(find.byType(ListTile));
    expect(tile.enabled, isFalse);

    done.complete(const DownloadIndexDiff(checked: 0));
    await settleToast(tester);
    expect(find.byType(ShioriLoading), findsNothing);
    expect(find.text('Nothing is marked as downloaded'), findsOneWidget);
    await dismissToast(tester);
  });

  testWidgets('asks with the numbers before fixing, then fixes', (
    tester,
  ) async {
    final diff = DownloadIndexDiff(
      checked: 40,
      staleIds: List.generate(37, (i) => i),
      restorable: List.generate(
        4,
        (i) => Chapter(mangaId: 1, name: 'Chapter $i'),
      ),
    );
    await pump(tester, () async => diff);
    await tester.tap(find.text('Check downloads'));
    await tester.pumpAndSettle();

    expect(find.text('Fix the downloaded marks?'), findsOneWidget);
    expect(
      find.text(
        '37 chapters marked as downloaded are no longer on disk. '
        '4 chapters found on disk are not marked. No file is deleted.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Fix'));
    await settleToast(tester);

    expect(applied, same(diff));
    expect(find.text('Downloaded marks fixed'), findsOneWidget);
    await dismissToast(tester);
  });

  testWidgets('changes nothing when the fix is declined', (tester) async {
    await pump(
      tester,
      () async => const DownloadIndexDiff(checked: 1, staleIds: [1]),
    );
    await tester.tap(find.text('Check downloads'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        '1 chapter marked as downloaded is no longer on disk. '
        'No file is deleted.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(applied, isNull);
  });

  testWidgets('warns and changes nothing when the folder is out of reach', (
    tester,
  ) async {
    await pump(tester, () async => const DownloadIndexDiff.unreachable());
    await tester.tap(find.text('Check downloads'));
    await settleToast(tester);

    expect(
      find.text(
        "The download folder can't be reached, so nothing was changed.",
      ),
      findsOneWidget,
    );
    expect(applied, isNull);
    await dismissToast(tester);
  });
}

import 'dart:async';

import 'package:bot_toast/bot_toast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/widgets/library_update_runner.dart';
import 'package:mangayomi/services/library_updater.dart';
import 'package:mangayomi/services/update_errors_provider.dart';
import 'package:material_ui/material_ui.dart';

/// A run that lasts until the test ends it, as a large library's does.
class _SlowUpdate extends LibraryUpdateNotifier {
  final finish = Completer<LibraryUpdateResult>();
  void Function(int done, int failed, int total)? onProgress;

  @override
  Future<LibraryUpdateResult> runUpdate({
    required List<Manga> mangaList,
    required String itemtype,
    bool wholeLibrary = false,
    void Function(int done, int failed, int total)? onProgress,
  }) {
    this.onProgress = onProgress;
    return finish.future;
  }
}

/// The real one reads and writes the Settings row.
class _Errors extends UpdateErrorsNotifier {
  List<UpdateError>? saved;

  @override
  List<UpdateError> build() => const [];

  @override
  void set(List<UpdateError> errors) => state = saved = errors;
}

Manga _manga() => Manga(
  source: 'src',
  author: '',
  artist: '',
  genre: const [],
  imageUrl: '',
  lang: 'en',
  link: '/a',
  name: 'A',
  status: Status.unknown,
  description: '',
  sourceId: 1,
  favorite: true,
);

void main() {
  late _SlowUpdate update;
  late _Errors errors;

  /// The call the button made.
  late Future<void> run;

  /// The app with [starter] on screen, or without it once it is false: a
  /// category tab left, a library body rebuilt.
  Widget app({required bool starter}) => ProviderScope(
    overrides: [
      libraryUpdateProvider.overrideWith(() => update),
      updateErrorsProvider.overrideWith(() => errors),
    ],
    child: MaterialApp(
      builder: BotToastInit(),
      navigatorObservers: [BotToastNavigatorObserver()],
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: starter
            ? Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => run = updateLibrary(
                    ref: ref,
                    context: context,
                    mangaList: [_manga()],
                    itemType: ItemType.manga,
                  ),
                  child: const Text('update'),
                ),
              )
            : const SizedBox(),
      ),
    ),
  );

  /// Pumps the app with the button that starts a run, and hands back the
  /// container. The run's completer is made here, inside the test's own
  /// clock: one made in setUp would never be heard from.
  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    update = _SlowUpdate();
    errors = _Errors();
    await tester.pumpWidget(app(starter: true));
    return ProviderScope.containerOf(tester.element(find.text('update')));
  }

  testWidgets('a run ends after the widget that started it is gone', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    await tester.tap(find.text('update'));
    await tester.pump();
    expect(container.read(libraryUpdateProvider).running, isTrue);

    await tester.pumpWidget(app(starter: false));
    expect(find.text('update'), findsNothing);

    // Progress is still shown: the run did not stop with its widget.
    update.onProgress!(1, 1, 1);
    await tester.pump();
    await tester.pump();
    expect(find.text('Updating library (1 / 1) - Failed: 1'), findsOne);

    final failure = UpdateError(mangaId: 1, name: 'A', error: 'offline');
    update.finish.complete(LibraryUpdateResult(failures: [failure]));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(container.read(libraryUpdateProvider).running, isFalse);

    // The toast's last second, after which the failures are kept.
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(errors.saved, [failure]);

    // The run ends on what it found, even with nothing on screen to start it.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('No new chapters'), findsOne);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('a run that throws is ended all the same', (tester) async {
    final container = await pumpApp(tester);

    await tester.tap(find.text('update'));
    await tester.pump();
    expect(container.read(libraryUpdateProvider).running, isTrue);

    update.finish.completeError(StateError('database closed'));
    await expectLater(run, throwsStateError);

    expect(container.read(libraryUpdateProvider).running, isFalse);

    // The "0 / 0" toast times out.
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
  });
}

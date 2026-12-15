import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/extension/widgets/source_preference_widget.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

/// An extension's settings are what its code returns, every field optional.
/// One incomplete preference used to fail the whole group.
void main() {
  Future<void> pump(WidgetTester tester, List<SourcePreference> prefs) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildShioriTheme(
          brightness: Brightness.dark,
          colors: FlexColor.schemesList[2].dark,
          tintSurfaces: false,
          blendLevel: 10,
          density: ShioriDensity.phone,
        ),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SourcePreferenceWidget(
              sourcePreference: prefs,
              source: Source(id: 1, name: 'Demo', lang: 'en'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('incomplete preferences still show, each as a row', (
    tester,
  ) async {
    await pump(tester, [
      SourcePreference(
        key: 'switch',
        switchPreferenceCompat: SwitchPreferenceCompat(title: 'No value'),
      ),
      SourcePreference(
        key: 'list',
        listPreference: ListPreference(title: 'No index', entries: ['One']),
      ),
      SourcePreference(
        key: 'untitled',
        checkBoxPreference: CheckBoxPreference(value: true),
      ),
      SourcePreference(
        key: 'bare',
        listPreference: ListPreference(title: 'No entries'),
      ),
    ]);

    expect(tester.takeException(), isNull);
    expect(find.text('No value'), findsOneWidget);
    expect(find.text('No index'), findsOneWidget);
    expect(find.text('No entries'), findsOneWidget);
    // Without a title, the key names it.
    expect(find.text('untitled'), findsOneWidget);
  });

  testWidgets('a multi-select offers only the entries that have a value', (
    tester,
  ) async {
    await pump(tester, [
      SourcePreference(
        key: 'multi',
        multiSelectListPreference: MultiSelectListPreference(
          title: 'Genres',
          entries: ['Action', 'Comedy'],
          entryValues: ['action'],
        ),
      ),
    ]);

    await tester.tap(find.text('Genres'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Action'), findsOneWidget);
    expect(find.text('Comedy'), findsNothing);
  });

  // A Mihon list's summary is "%s", filled in with the entry chosen when the
  // preferences were read. Shown as it came, it named the old entry under the
  // new one (#1165).
  testWidgets('a list summary does not repeat a stale value', (tester) async {
    await pump(tester, [
      SourcePreference(
        key: 'resolved',
        listPreference: ListPreference(
          title: 'Display',
          entries: ['Alpha', 'Beta'],
          valueIndex: 1,
          summary: 'Alpha',
        ),
      ),
      SourcePreference(
        key: 'placeholder',
        listPreference: ListPreference(
          title: 'Quality',
          entries: ['Low', 'High'],
          valueIndex: 1,
          summary: '%s',
        ),
      ),
      SourcePreference(
        key: 'described',
        listPreference: ListPreference(
          title: 'Sort',
          entries: ['Newest', 'Oldest'],
          valueIndex: 0,
          summary: 'Order of the chapter list',
        ),
      ),
      SourcePreference(
        key: 'multi',
        multiSelectListPreference: MultiSelectListPreference(
          title: 'Languages',
          entries: ['English', 'French', 'German'],
          entryValues: ['en', 'fr', 'de'],
          values: ['en', 'de'],
          summary: '%s',
        ),
      ),
    ]);

    expect(tester.takeException(), isNull);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.textContaining('Alpha'), findsNothing);
    expect(find.text('High'), findsOneWidget);
    expect(find.textContaining('%s'), findsNothing);
    expect(find.text('Newest\nOrder of the chapter list'), findsOneWidget);
    expect(find.text('English, German'), findsOneWidget);
  });
}

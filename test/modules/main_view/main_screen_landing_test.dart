import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/modules/main_view/main_screen.dart';
import 'package:material_ui/material_ui.dart';

/// MainScreen goes home on its first frame, except when the router already
/// shows a tab the user can see: the first run lands a user who just added a
/// repository on Browse before MainScreen exists, and going home afterwards
/// dropped them on an empty library.
void main() {
  // Shaped like the app's router: the tabs are branches of one shell route,
  // the other screens are pushed over it.
  GoRouter buildRouter(String initialLocation) {
    GoRoute tab(String path) =>
        GoRoute(path: path, builder: (_, _) => Text(path));
    return GoRouter(
      initialLocation: initialLocation,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => shell,
          branches: [
            for (final path in ['/MangaLibrary', '/AnimeLibrary', '/browse'])
              StatefulShellBranch(routes: [tab(path)]),
          ],
        ),
        tab('/general'),
      ],
    );
  }

  Future<GoRouter> pumpRouter(WidgetTester tester, String location) async {
    final router = buildRouter(location);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    return router;
  }

  const visible = ['/AnimeLibrary', '/browse'];

  testWidgets('a visible tab is kept', (tester) async {
    final router = await pumpRouter(tester, '/browse');
    expect(
      isOnVisibleTab(router.routerDelegate.currentConfiguration, visible),
      isTrue,
    );
  });

  testWidgets('a tab hidden from the bar is left', (tester) async {
    // The anime-only TV layout hides the manga library the router opens on.
    final router = await pumpRouter(tester, '/MangaLibrary');
    expect(
      isOnVisibleTab(router.routerDelegate.currentConfiguration, visible),
      isFalse,
    );
  });

  testWidgets('a screen pushed over a visible tab is left', (tester) async {
    // Running the first run again from General settings.
    final router = await pumpRouter(tester, '/browse');
    router.push('/general');
    await tester.pumpAndSettle();
    expect(
      isOnVisibleTab(router.routerDelegate.currentConfiguration, visible),
      isFalse,
    );
  });
}

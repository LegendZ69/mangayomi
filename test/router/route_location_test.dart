import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/providers/reader_state_provider.dart';
import 'package:mangayomi/router/router.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/services/crash_route_observer.dart';
import 'package:material_ui/material_ui.dart';

class _Order extends NavigationOrderState {
  @override
  List<String> build() => ['/more'];
}

class _Hidden extends HideItemsState {
  @override
  List<String> build() => [];
}

void main() {
  testWidgets('the screen a page is on reaches the error reports', (
    tester,
  ) async {
    // The pages were built without a name, so every report said "Screen:
    // not recorded".
    final container = ProviderContainer(
      overrides: [
        navigationOrderStateProvider.overrideWith(_Order.new),
        hideItemsStateProvider.overrideWith(_Hidden.new),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(CrashReports.resetForTest);
    final router = container.read(routerProvider);
    final route = router.configuration.routes.whereType<GoRoute>().firstWhere(
      (r) => r.name == 'mangaReaderView',
    );
    await tester.pumpWidget(const SizedBox());
    final context = tester.element(find.byType(SizedBox));

    final page = route.pageBuilder!(
      context,
      GoRouterState(
        router.configuration,
        uri: Uri.parse('/mangaReaderView'),
        matchedLocation: '/mangaReaderView',
        name: route.name,
        path: route.path,
        fullPath: route.path,
        pathParameters: const {},
        extra: 1234,
        pageKey: const ValueKey('/mangaReaderView'),
      ),
    );
    CrashRouteObserver().didPush(page.createRoute(context), null);
    CrashReports.record(source: 'test', error: 'boom');

    expect(CrashReports.latest!.screen, '/mangaReaderView');
  });

  group('the current location', () {
    late GoRouter router;
    late ProviderContainer container;

    Future<void> pump(WidgetTester tester) async {
      router = GoRouter(
        initialLocation: '/a',
        routes: [
          GoRoute(path: '/a', builder: (_, _) => const Text('a')),
          GoRoute(path: '/b', builder: (_, _) => const Text('b')),
        ],
      );
      addTearDown(router.dispose);
      container = ProviderContainer(
        overrides: [routerProvider.overrideWithValue(router)],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
    }

    testWidgets('is where the app opened, before any navigation', (
      tester,
    ) async {
      await pump(tester);
      container.read(routerCurrentLocationStateProvider);
      await tester.pump();

      expect(container.read(routerCurrentLocationStateProvider), '/a');
    });

    testWidgets('is published once per navigation however often it is '
        'refreshed', (tester) async {
      await pump(tester);
      container.read(routerCurrentLocationStateProvider);
      await tester.pump();
      final notifier = container.read(
        routerCurrentLocationStateProvider.notifier,
      );
      for (var i = 0; i < 3; i++) {
        notifier.refresh();
      }
      final seen = <String?>[];
      container.listen(
        routerCurrentLocationStateProvider,
        (_, next) => seen.add(next),
      );

      router.go('/b');
      await tester.pumpAndSettle();

      expect(seen, ['/b']);
    });
  });
}

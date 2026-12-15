import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late GoRouter router;

  Future<void> pump(WidgetTester tester) async {
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('home')),
        GoRoute(path: '/page', builder: (_, _) => const Text('page')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) =>
            MouseBackButtonHandler(router: router, child: child!),
      ),
    );
    router.push('/page');
    await tester.pumpAndSettle();
  }

  Future<void> pressBack(WidgetTester tester) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: kBackMouseButton,
    );
    await gesture.down(tester.getCenter(find.byType(Navigator).first));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('the back button goes back a page', (tester) async {
    await pump(tester);

    await pressBack(tester);

    expect(find.text('home'), findsOneWidget);
    expect(find.text('page'), findsNothing);
  });

  testWidgets('the back button leaves a dialog that may not be dismissed', (
    tester,
  ) async {
    await pump(tester);
    // As the busy dialog of a restore.
    showDialog<void>(
      context: tester.element(find.text('page')),
      barrierDismissible: false,
      builder: (_) =>
          const PopScope(canPop: false, child: Text('restoring backup')),
    );
    await tester.pumpAndSettle();

    await pressBack(tester);

    expect(find.text('restoring backup'), findsOneWidget);
    expect(find.text('page'), findsOneWidget);
  });
}

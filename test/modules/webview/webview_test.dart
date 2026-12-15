import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/modules/webview/webview.dart';
import 'package:material_ui/material_ui.dart';

/// A Linux webview on [href], holding [cookies] for the page it is on.
class _FakeWebview implements Webview {
  _FakeWebview(this.href, this.cookies);

  String href;
  Map<String, String> cookies;

  @override
  Future<Object?> evaluateJavaScript(String javaScript) async =>
      javaScript == 'location.href' ? href : 'Mozilla/5.0 Test';

  @override
  Future<List<WebviewCookie>> getAllCookies() async => [
    for (final MapEntry(:key, :value) in cookies.entries)
      WebviewCookie(
        name: key,
        value: value,
        domain: Uri.parse(href).host,
        path: '/',
        expires: null,
        secure: true,
        httpOnly: false,
        sessionOnly: true,
      ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('DesktopCookiePoll', () {
    test(
      'saves the cookies under the host of the page they are from',
      () async {
        final saved = <(String, String)>[];
        final webview = _FakeWebview('https://source.example/manga/1', {
          'cf_clearance': 'a',
        });
        final poll = DesktopCookiePoll(
          webview,
          save: (url, ua, cookie) async => saved.add((url, cookie)),
        );

        expect(await poll.tick(), 'https://source.example/manga/1');
        // Off to a login on another site: its cookies are its own.
        webview
          ..href = 'https://login.example/auth'
          ..cookies = {'session': 'b'};
        expect(await poll.tick(), 'https://login.example/auth');

        expect(saved, [
          ('https://source.example/manga/1', 'cf_clearance=a'),
          ('https://login.example/auth', 'session=b'),
        ]);
      },
    );

    test('an unchanged page is not saved again', () async {
      var saves = 0;
      final webview = _FakeWebview('https://source.example/', {'a': '1'});
      final poll = DesktopCookiePoll(
        webview,
        save: (url, ua, cookie) async => saves++,
      );

      await poll.tick();
      await poll.tick();
      expect(saves, 1);
      webview.cookies = {'a': '2'};
      await poll.tick();
      expect(saves, 2);
    });

    test('a page that is not a web page is not saved', () async {
      var saves = 0;
      final poll = DesktopCookiePoll(
        _FakeWebview('about:blank', {'a': '1'}),
        save: (url, ua, cookie) async => saves++,
      );

      expect(await poll.tick(), 'about:blank');
      expect(saves, 0);
    });
  });

  group('handOffAppLink', () {
    late List<Uri> launched;

    Future<BuildContext> pump(WidgetTester tester) async {
      launched = [];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: SizedBox()),
        ),
      );
      return tester.element(find.byType(SizedBox));
    }

    Future<NavigationActionPolicy> handOff(BuildContext context, String url) =>
        handOffAppLink(
          context,
          Uri.parse(url),
          canLaunch: (_) async => true,
          launch: (uri) async {
            launched.add(uri);
            return true;
          },
        );

    testWidgets('a web page loads in the webview', (tester) async {
      final context = await pump(tester);
      expect(
        await handOff(context, 'https://source.example/'),
        NavigationActionPolicy.ALLOW,
      );
      expect(find.byType(Dialog), findsNothing);
      expect(launched, isEmpty);
    });

    testWidgets('another app opens only once the reader agrees', (
      tester,
    ) async {
      final context = await pump(tester);
      final l10n = AppLocalizations.of(context)!;

      final refused = handOff(context, 'vnc://attacker.example');
      await tester.pumpAndSettle();
      expect(find.text(l10n.webview_open_app_title), findsOneWidget);
      expect(find.text('vnc://attacker.example'), findsOneWidget);
      await tester.tap(
        find.text(MaterialLocalizations.of(context).cancelButtonLabel),
      );
      await tester.pumpAndSettle();
      expect(await refused, NavigationActionPolicy.CANCEL);
      expect(launched, isEmpty);

      final agreed = handOff(context, 'mailto:someone@example.org');
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.webview_open_app));
      await tester.pumpAndSettle();
      expect(await agreed, NavigationActionPolicy.CANCEL);
      expect(launched, [Uri.parse('mailto:someone@example.org')]);
    });
  });
}

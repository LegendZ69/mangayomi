import 'dart:convert';

import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mangayomi/modules/novel/widgets/novel_html_content.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';

final _theme = buildShioriTheme(
  brightness: Brightness.dark,
  colors: FlexColor.schemesList[2].dark,
  tintSurfaces: false,
  blendLevel: 10,
  density: ShioriDensity.phone,
);

/// A 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

NovelHtmlContent _content(String html, {EpubNovel? epubBook}) =>
    NovelHtmlContent(
      htmlData: '<div id="readerViewContent">$html</div>',
      fontFamily: null,
      fontSize: 16,
      lineHeight: 1.5,
      padding: 16,
      textAlign: TextAlign.start,
      removeExtraSpacing: false,
      textColor: Colors.white,
      backgroundColor: Colors.black,
      showTts: false,
      tts: (paragraph: -1, wordStart: -1, wordEnd: -1),
      epubBook: epubBook,
    );

/// The reader page over a route the web view would open on top of.
GoRouter _router(Widget content) => GoRouter(
  routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => Scaffold(body: SingleChildScrollView(child: content)),
    ),
    GoRoute(path: '/mangawebview', builder: (_, _) => const Text('webview')),
  ],
);

void main() {
  testWidgets('a web chapter draws its network image', (tester) async {
    // The <img> extension used to take every image and draw an empty box
    // for any the EPUB did not hold, which is every web chapter's.
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: _content('<p>Before</p><img src="https://x.test/a.png">'),
          ),
        ),
      ),
    );
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<NetworkImage>());
    expect((image.image as NetworkImage).url, 'https://x.test/a.png');
  });

  testWidgets('an EPUB chapter draws the picture the book holds', (
    tester,
  ) async {
    final book = EpubNovel(
      name: 'Book',
      chapters: const [],
      images: [EpubResource(name: 'OEBPS/Images/a.png', content: _png)],
      stylesheets: const [],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: _theme,
        home: Scaffold(
          body: SingleChildScrollView(
            child: _content('<img src="../Images/a.png">', epubBook: book),
          ),
        ),
      ),
    );
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<MemoryImage>());
  });

  testWidgets('only a web address opens the web view', (tester) async {
    final router = _router(
      _content('<p><a href="../Text/notes.xhtml#n3">1</a></p>'),
    );
    await tester.pumpWidget(
      MaterialApp.router(theme: _theme, routerConfig: router),
    );
    final onLinkTap = tester.widget<Html>(find.byType(Html)).onLinkTap!;

    // An EPUB footnote in another file: no page the web view can load.
    onLinkTap('../Text/notes.xhtml#n3', const {}, null);
    await tester.pumpAndSettle();
    expect(find.text('webview'), findsNothing);

    onLinkTap('https://x.test/page', const {}, null);
    await tester.pumpAndSettle();
    expect(find.text('webview'), findsOneWidget);
  });
}

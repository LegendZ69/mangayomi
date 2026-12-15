import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/custom_extended_image_provider.dart';
import 'package:mangayomi/utils/extensions/string_extensions.dart';

void main() {
  group('StringExtensions.getUrlWithoutDomain (Issue #961)', () {
    test('extracts path and query from normal HTTP URL', () {
      expect(
        'https://example.com/manga/chapter-1?page=2#top'.getUrlWithoutDomain,
        '/manga/chapter-1?page=2#top',
      );
    });

    test('extracts path from relative URL', () {
      expect('/chapter-1'.getUrlWithoutDomain, '/chapter-1');
    });

    test('does not throw on invalid URI / JSON string payload', () {
      const jsonPayload =
          '{"showId":"srGrP23qJnjsHrRYD","translationType":["sub"],"episodeString":"20"}';
      expect(jsonPayload.getUrlWithoutDomain, jsonPayload);
    });

    test('does not throw on invalid characters or schemes', () {
      const invalid = ':::not-a-valid-uri:::';
      expect(invalid.getUrlWithoutDomain, invalid);
    });
  });

  // Share and the TV's "Open in browser" glued the two parts together, which
  // gave `https://site.commanga/slug` for a link stored without its slash.
  group('sourcePageUrl', () {
    test('puts one slash between the site and the path', () {
      const expected = 'https://site.com/manga/slug';
      expect(sourcePageUrl('https://site.com', '/manga/slug'), expected);
      expect(sourcePageUrl('https://site.com/', '/manga/slug'), expected);
      expect(sourcePageUrl('https://site.com', 'manga/slug'), expected);
      expect(sourcePageUrl('https://site.com/', 'manga/slug'), expected);
    });

    test('takes the path of a full link', () {
      expect(
        sourcePageUrl('https://mirror.site.com', 'https://site.com/m/1?p=2'),
        'https://mirror.site.com/m/1?p=2',
      );
    });

    test('is null for a source without a base URL', () {
      expect(sourcePageUrl(null, '/manga/slug'), isNull);
      expect(sourcePageUrl('', '/manga/slug'), isNull);
    });
  });

  group('StringExtensions.isMediaVideo', () {
    test('torrent file names with URL-like characters are videos', () {
      for (final name in [
        'Is the Order a Rabbit? - 01.mkv',
        'Show Episode #01.mp4',
        '/Users/me/Anime/Show #2/ep1.mp4',
        '[Group] Kaguya-sama wa Kokurasetai? - 01 [1080p].MKV',
        'Re:Zero - 01.webm',
      ]) {
        expect(name.isMediaVideo(), isTrue, reason: name);
      }
    });

    test('URLs with a query or fragment are still videos', () {
      expect(
        'https://cdn.example.com/v/ep1.mp4?token=abc'.isMediaVideo(),
        isTrue,
      );
      expect('https://cdn.example.com/v/ep1.mp4#t=10'.isMediaVideo(), isTrue);
    });

    test('a name merely ending in an extension word is not', () {
      expect('flashmp4'.isMediaVideo(), isFalse);
      expect('https://cdn.example.com/v/page.html?x=1'.isMediaVideo(), isFalse);
    });
  });

  group('CustomExtendedNetworkImageProvider.tryDecodeDataUri (Issue #953)', () {
    test('decodes valid base64 gif data URI', () {
      const uri =
          'data:image/gif;base64,R0lGODdhAQABAPAAAMPDwwAAACwAAAAAAQABAAACAkQBADs=';
      final bytes = CustomExtendedNetworkImageProvider.tryDecodeDataUri(uri);
      expect(bytes, isNotNull);
      expect(bytes!.isNotEmpty, isTrue);
      // Verify first bytes of GIF header "GIF87a" or "GIF89a"
      expect(utf8.decode(bytes.sublist(0, 3)), 'GIF');
    });

    test('decodes plain text data URI', () {
      const uri = 'data:text/plain;charset=utf-8,Hello%20World';
      final bytes = CustomExtendedNetworkImageProvider.tryDecodeDataUri(uri);
      expect(bytes, isNotNull);
      expect(utf8.decode(bytes!), 'Hello World');
    });

    test('returns null for non-data URIs', () {
      expect(
        CustomExtendedNetworkImageProvider.tryDecodeDataUri(
          'https://example.com/image.png',
        ),
        isNull,
      );
    });

    test('returns null for malformed data URI', () {
      expect(
        CustomExtendedNetworkImageProvider.tryDecodeDataUri(
          'data:invalid-format',
        ),
        isNull,
      );
    });
  });
}

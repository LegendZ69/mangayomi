import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mangayomi/src/rust/api/epub.dart';
import 'package:html/parser.dart';
import 'package:mangayomi/eval/lib.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/services/local_folders.dart';
import 'package:mangayomi/services/source_not_installed.dart';
import 'package:mangayomi/providers/browse_state_provider.dart';
import 'package:mangayomi/providers/storage_provider.dart';
import 'package:mangayomi/utils/utils.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:mangayomi/utils/log/logger.dart';
part 'get_html_content.g.dart';

@riverpod
Future<(String, EpubNovel?)> getHtmlContent(
  Ref ref, {
  required Chapter chapter,
}) async {
  final keepAlive = ref.keepAlive();
  (String, EpubNovel?)? result;
  try {
    if (!chapter.manga.isLoaded) {
      chapter.manga.loadSync();
    }
    if (chapter.archivePath != null && chapter.archivePath!.isNotEmpty) {
      final archivePath = await resolveLocalArchivePath(chapter.archivePath!);
      try {
        final book = await parseEpubFromPath(
          epubPath: archivePath,
          fullData: true,
        );
        String htmlContent = "";
        if (chapter.url != null && chapter.url!.isNotEmpty) {
          // Load specific chapter by its spine idref
          final matches = book.chapters.where((c) => c.path == chapter.url);
          if (matches.isNotEmpty) {
            htmlContent = matches.first.content;
          } else {
            // Fallback: try via Rust direct access
            htmlContent = await getChapterContent(
              epubPath: archivePath,
              chapterPath: chapter.url!,
            );
          }
        } else {
          // Legacy: no chapter url, concatenate all (old single-chapter imports)
          for (var subChapter in book.chapters) {
            htmlContent += "\n<hr/>\n${subChapter.content}";
          }
        }
        result = (_buildHtml(htmlContent), book);
      } catch (e, st) {
        // Swallowed, so the reader shows the not-found placeholder below with
        // no clue that parsing was what actually failed.
        AppLogger.log(
          'getHtmlContent: epub parse failed: $e\n$st',
          logLevel: LogLevel.error,
        );
      }

      result ??= (_buildHtml("Local epub file not found!"), null);
    }
    if (result == null) {
      final storageProvider = StorageProvider();
      final mangaMainDirectory = await storageProvider.getMangaMainDirectory(
        chapter,
      );
      final chapterDirectory = (await storageProvider.getMangaChapterDirectory(
        chapter,
        mangaMainDirectory: mangaMainDirectory,
      ))!;

      // Locate the downloaded file by globbing for the single *.html in the
      // chapter directory rather than reconstructing its name. The downloader
      // sanitises forbidden characters to spaces while getMangaChapterDirectory
      // uses underscores, and the old lookup used the raw chapter.name, so any
      // title containing a colon (etc.) never matched: htmlFile.exists() was
      // always false and offline reading fell through to the network and hung.
      // A folder holds exactly one file, so a glob is correct regardless of
      // which sanitiser wrote it. See #817.
      File? localFile;
      if (chapterDirectory.existsSync()) {
        for (final entity in chapterDirectory.listSync()) {
          if (entity is File && entity.path.toLowerCase().endsWith('.html')) {
            localFile = entity;
            break;
          }
        }
      }

      if (localFile != null) {
        // Downloaded: render straight from disk, so it works fully offline with
        // no extension service or network. The file holds the raw getHtmlContent
        // output (quote-wrapped, like the network path); routing it back through
        // cleanHtmlContent renders a blank page, so it is decoded here the
        // same way as the network path's.
        final raw = await localFile.readAsString();
        result = (chapterHtmlFromWire(raw), null);
      } else {
        // Not downloaded: fetch from the source (needs network).
        final source = getSource(
          chapter.manga.value!.lang!,
          chapter.manga.value!.source!,
          chapter.manga.value!.sourceId,
          installedOnly: true,
        );
        if (source == null) {
          throw SourceNotInstalledException(chapter.manga.value!.source!);
        }
        final proxyServer = ref.read(androidProxyServerStateProvider);
        final html = await withExtensionService(
          source,
          proxyServer,
          (service) async => await service.getHtmlContent(
            chapter.manga.value!.name!,
            chapter.url!,
          ),
        );
        result = (chapterHtmlFromWire(html), null);
      }
    }

    keepAlive.close();
    return result;
  } catch (e) {
    keepAlive.close();
    rethrow;
  }
}

/// The reader's HTML for a chapter as an extension service returned it, or
/// as the downloader saved it.
///
/// The JavaScript and LNReader runtimes hand the chapter over as a JSON
/// string literal, so it is decoded as one. Patching the escapes with string
/// replaces instead dropped every line break (gluing together the two words
/// a site had wrapped a line between), left "\r" and "\uXXXX" in the text
/// and mistook an escaped backslash before an "n" for a line break. Anything
/// that is not such a literal (a Dart extension's plain HTML) keeps the old
/// handling.
@visibleForTesting
String chapterHtmlFromWire(String raw) {
  if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is String) return _buildHtml(decoded, escaped: false);
    } catch (_) {
      // Quoted, but not JSON: handled as before, below.
    }
    return _buildHtml(raw.substring(1, raw.length - 1));
  }
  return _buildHtml(raw);
}

String _buildHtml(String input, {bool escaped = true}) {
  String cleaned = input;
  if (escaped) {
    // Decode basic escapes
    cleaned = cleaned
        .replaceAll("\\n", "")
        .replaceAll("\\t", "")
        .replaceAll("\\\"", "\"")
        .replaceAll("\\'", "'");
  }
  cleaned = cleaned.replaceAll("\\&quot;", "\"").replaceAll("&quot;", "\"");

  // Parse HTML to clean it
  final document = parse(cleaned);

  // Remove unwanted elements (ads, tracking, etc.)
  document.querySelectorAll('iframe').forEach((el) => el.remove());
  document.querySelectorAll('script').forEach((el) => el.remove());
  document.querySelectorAll('[data-aa]').forEach((el) => el.remove());

  // Improve styles for EPUB tables
  document.querySelectorAll('table').forEach((table) {
    table.attributes['style'] =
        '${table.attributes['style'] ?? ''} border-collapse: collapse; width: 100%; margin: 10px 0;';
  });

  document.querySelectorAll('td, th').forEach((cell) {
    cell.attributes['style'] =
        '${cell.attributes['style'] ?? ''} border: 1px solid #ddd; padding: 8px;';
  });

  // Improve citations/blockquotes
  document.querySelectorAll('blockquote').forEach((quote) {
    quote.attributes['style'] =
        '${quote.attributes['style'] ?? ''} border-left: 4px solid #ccc; padding-left: 15px; margin: 10px 0; font-style: italic;';
  });

  // Get cleaned HTML
  String htmlContent = document.body?.innerHtml ?? cleaned;

  // Decode HTML entities while keeping HTML tags
  htmlContent = _decodeHtmlEntities(htmlContent);

  return '''<div id="readerViewContent">$htmlContent</div>''';
}

String _decodeHtmlEntities(String html) {
  // Decode numeric HTML entities (&#8220;, &#8217;, etc.)
  String decoded = html.replaceAllMapped(RegExp(r'&#(\d+);'), (match) {
    final charCode = int.tryParse(match.group(1)!);
    return charCode != null ? String.fromCharCode(charCode) : match.group(0)!;
  });

  // Decode hexadecimal HTML entities (&#x2019;, etc.)
  decoded = decoded.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (match) {
    final charCode = int.tryParse(match.group(1)!, radix: 16);
    return charCode != null ? String.fromCharCode(charCode) : match.group(0)!;
  });

  // Decode common named HTML entities. Not &amp;, &lt;, &gt; and &quot;:
  // the serialiser writes those for a literal character in the text or in
  // an attribute, and the reader parses this again, so decoding them made
  // "<Skill: Fireball>" a tag and its text vanish.
  final entities = {
    '&nbsp;': ' ',
    '&apos;': "'",
    '&ldquo;': '"',
    '&rdquo;': '"',
    '&lsquo;': ''',
    '&rsquo;': ''',
    '&mdash;': '—',
    '&ndash;': '–',
    '&hellip;': '…',
  };

  entities.forEach((entity, replacement) {
    decoded = decoded.replaceAll(entity, replacement);
  });

  return decoded;
}

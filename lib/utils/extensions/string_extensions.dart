import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:html/parser.dart' show parseFragment;

extension StringExtensions on String {
  String substringAfter(String pattern) {
    final startIndex = indexOf(pattern);
    if (startIndex == -1) return substring(0);

    final start = startIndex + pattern.length;
    return substring(start);
  }

  String substringAfterLast(String pattern) {
    return split(pattern).last;
  }

  String substringBefore(String pattern) {
    final endIndex = indexOf(pattern);
    if (endIndex == -1) return substring(0);

    return substring(0, endIndex);
  }

  String substringBeforeLast(String pattern) {
    final endIndex = lastIndexOf(pattern);
    if (endIndex == -1) return substring(0);

    return substring(0, endIndex);
  }

  String substringBetween(String left, String right) {
    int startIndex = 0;
    int index = indexOf(left, startIndex);
    if (index == -1) return "";
    int leftIndex = index + left.length;
    int rightIndex = indexOf(right, leftIndex);
    if (rightIndex == -1) return "";
    startIndex = rightIndex + right.length;
    return substring(leftIndex, rightIndex);
  }

  String replaceForbiddenCharacters(String source) {
    return replaceAll(
      RegExp(r'[\\/:*?"<>|\0]|(^CON$|^PRN$|^AUX$|^NUL$|^COM[1-9]$|^LPT[1-9]$)'),
      source,
    );
  }

  /// This name as one folder inside a downloads folder.
  ///
  /// [replaceForbiddenCharacters] leaves a blank name, `.` and `..` as they
  /// are, and joined to a folder those are the folder itself or the one above
  /// it: a chapter's folder was then the series folder, and deleting the
  /// chapter deleted the series. Windows drops trailing dots and spaces, so
  /// there a name made only of them is the parent too. Such a name becomes
  /// `_`, as one made only of forbidden characters already does.
  String get asFolderName => RegExp(r'^[.\s]*$').hasMatch(this) ? '_' : this;

  String get getUrlWithoutDomain {
    try {
      final uri = Uri.parse(replaceAll(' ', '%20'));
      String out = uri.path;
      if (uri.query.isNotEmpty) {
        out += '?${uri.query}';
      }
      if (uri.fragment.isNotEmpty) {
        out += '#${uri.fragment}';
      }
      return out.isEmpty ? this : out;
    } catch (_) {
      return this;
    }
  }

  String htmlToPlainText() {
    if (trim().isEmpty) return '';
    final withBreaks = replaceAll(
      RegExp(r'<br\s*/?>', caseSensitive: false),
      ' ',
    );
    final text = parseFragment(withBreaks).text ?? '';
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  bool isMediaVideo() {
    // Match against the URL path too — query strings (e.g. AnimeGG's
    // `?for=...`) and fragments must not defeat the suffix check — and
    // against the whole string, as torrent file names are not URLs and may
    // carry a `?` or `#` of their own. Use a leading `.` so e.g. `flashmp4`
    // doesn't accidentally match.
    final candidates = {toLowerCase(), ?Uri.tryParse(this)?.path.toLowerCase()};
    return const [
      "3gp",
      "avi",
      "mpg",
      "mpeg",
      "webm",
      "ogg",
      "flv",
      "m4v",
      "mvp",
      "mp4",
      "wmv",
      "mkv",
      "mov",
    ].any(
      (extension) =>
          candidates.any((candidate) => candidate.endsWith(".$extension")),
    );
  }
}

/// A series' [link] on its source's site: the path of [link] after [baseUrl],
/// with one slash between them whether either side brings it or not (some
/// extensions store `manga/slug` or a bare id). Null for a source without a
/// base URL, which has no page to point at.
String? sourcePageUrl(String? baseUrl, String link) {
  if (baseUrl == null || baseUrl.isEmpty) return null;
  final path = link.getUrlWithoutDomain;
  if (baseUrl.endsWith('/') && path.startsWith('/')) {
    return baseUrl + path.substring(1);
  }
  if (!baseUrl.endsWith('/') && !path.startsWith('/')) return '$baseUrl/$path';
  return '$baseUrl$path';
}

extension DefaultValueExtension on String? {
  String? trimmedOrDefault(String? defaultValue) {
    if (this?.trim().isNotEmpty ?? false) {
      return this!.trim();
    }
    return defaultValue;
  }
}

extension NativeStringExtensions on List<String> {
  Pointer<Pointer<Int8>> strListToPointer() {
    final strings = this;
    List<Pointer<Int8>> int8PointerList = strings
        .map((str) => str.toNativeUtf8().cast<Int8>())
        .toList();

    final Pointer<Pointer<Int8>> pointerPointer = malloc.allocate(
      int8PointerList.length,
    );

    strings.asMap().forEach((index, utf) {
      pointerPointer[index] = int8PointerList[index];
    });

    return pointerPointer;
  }
}

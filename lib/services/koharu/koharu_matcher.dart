import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/services/koharu/koharu_models.dart';

/// Stable key used to persist manual manga -> Koharu project links in [KoharuSettings].
String koharuMangaKey(Manga manga) {
  if (manga.id != null) return 'id:${manga.id}';
  return 'src:${manga.source ?? ""}:${manga.link ?? manga.name ?? ""}';
}

/// Stable key used to persist manual chapter -> Koharu project links in [KoharuSettings].
String koharuChapterKey(Chapter chapter) {
  if (chapter.id != null) return 'chap:${chapter.id}';
  final mangaName = chapter.manga.value?.name ?? '';
  return 'chap_name:$mangaName::${chapter.name ?? ""}';
}

/// Matches Mangayomi [Manga] and [Chapter] rows with Koharu `.khr` projects
/// (and vice versa) using explicit manual links first, then exact/gallery-ID/normalized matching.
class KoharuMatcher {
  const KoharuMatcher();

  static final RegExp _galleryIdRegex = RegExp(
    r'\b(nhentai|eh|exhentai|hitomi|pixiv)[-_ ]?(\d{4,})\b',
    caseSensitive: false,
  );

  /// Finds the best matching Koharu project for [manga], preferring explicit links.
  KoharuProjectInfo? matchProjectForManga(
    Manga manga,
    List<KoharuProjectInfo> projects,
    KoharuSettings settings,
  ) {
    if (projects.isEmpty) return null;

    // 1. Explicit manual link always wins.
    final explicit = settings.mangaProjectLinks[koharuMangaKey(manga)];
    if (explicit != null && explicit.isNotEmpty) {
      final linked = _findByExactOrFoldedName(projects, explicit);
      if (linked != null) return linked;
    }

    final title = (manga.name ?? '').trim();
    if (title.isEmpty) return null;

    return matchProjectByTitle(title, projects);
  }

  /// Finds a Koharu project dedicated to a specific [chapter] (e.g. `<Manga> - <Chapter>`).
  KoharuProjectInfo? matchProjectForChapter(
    Manga manga,
    Chapter chapter,
    List<KoharuProjectInfo> projects,
    KoharuSettings settings,
  ) {
    if (projects.isEmpty) return null;

    final explicit = settings.chapterProjectLinks[koharuChapterKey(chapter)];
    if (explicit != null && explicit.isNotEmpty) {
      final linked = _findByExactOrFoldedName(projects, explicit);
      if (linked != null) return linked;
    }

    final mangaName = (manga.name ?? '').trim();
    final chapName = (chapter.name ?? '').trim();
    if (mangaName.isEmpty || chapName.isEmpty) return null;

    final combined = '$mangaName - $chapName';
    final exactCombined = _findByExactOrFoldedName(projects, combined);
    if (exactCombined != null) return exactCombined;

    // Also try normalized combined match.
    final normCombined = normalizeTitle(combined);
    if (normCombined.length >= 6) {
      for (final proj in projects) {
        if (normalizeTitle(proj.name) == normCombined) return proj;
      }
    }

    return null;
  }

  /// Finds the best matching Koharu project for a raw title string.
  KoharuProjectInfo? matchProjectByTitle(
    String title,
    List<KoharuProjectInfo> projects,
  ) {
    final cleanedTitle = _stripTranslatedSuffix(title);

    // 1. Exact or Unicode-folded name match.
    final exact =
        _findByExactOrFoldedName(projects, title) ??
        _findByExactOrFoldedName(projects, cleanedTitle);
    if (exact != null) return exact;

    // 2. Gallery ID match (e.g. `nhentai-694266` even when long names are truncated).
    final targetGalleryId = extractGalleryId(title);
    if (targetGalleryId != null) {
      for (final proj in projects) {
        if (extractGalleryId(proj.name) == targetGalleryId) {
          return proj;
        }
      }
    }

    // 3. Normalized title equality or prefix match (handles filesystem filename truncation).
    final normTitle = normalizeTitle(cleanedTitle);
    if (normTitle.length < 3) return null;

    KoharuProjectInfo? bestPrefix;
    var bestScore = 0;

    for (final proj in projects) {
      final normProj = normalizeTitle(proj.name);
      if (normProj.isEmpty) continue;
      if (normProj == normTitle) return proj;

      // Prefix match for truncated long titles (require >= 18 normalized chars).
      final shorter = normTitle.length < normProj.length ? normTitle : normProj;
      final longer = normTitle.length < normProj.length ? normProj : normTitle;
      if (shorter.length >= 18 && longer.startsWith(shorter)) {
        if (shorter.length > bestScore) {
          bestScore = shorter.length;
          bestPrefix = proj;
        }
      }
    }

    return bestPrefix;
  }

  /// Reverse lookup: finds all Mangayomi [Manga] entries matching a Koharu project.
  /// Excludes internal hidden `source == 'koharu'` reader entries.
  List<Manga> matchMangasForProject(
    KoharuProjectInfo project,
    List<Manga> mangas,
    KoharuSettings settings,
  ) {
    final matches = <Manga>[];
    final seenIds = <int>{};
    final visibleMangas = mangas.where((m) => m.source != 'koharu');

    // 1. Explicitly linked mangas first.
    for (final manga in visibleMangas) {
      final explicit = settings.mangaProjectLinks[koharuMangaKey(manga)];
      if (explicit != null && _fold(explicit) == _fold(project.name)) {
        if (manga.id == null || seenIds.add(manga.id!)) {
          matches.add(manga);
        }
      }
    }

    // 2. Automatic title/gallery-id matches.
    for (final manga in visibleMangas) {
      if (manga.id != null && seenIds.contains(manga.id)) continue;
      final matched = matchProjectForManga(manga, [project], settings);
      if (matched != null && matched.path == project.path) {
        if (manga.id == null || seenIds.add(manga.id!)) {
          matches.add(manga);
        }
      }
    }

    return matches;
  }

  /// Suggests a filesystem-safe `.khr` project stem for a manga (and optional chapter).
  String suggestProjectName(Manga manga, {Chapter? chapter}) {
    final base = (manga.name ?? 'Untitled').trim();
    final raw = chapter == null || (chapter.name?.trim().isEmpty ?? true)
        ? base
        : '$base - ${chapter.name!.trim()}';
    return sanitizeKoharuProjectName(raw);
  }

  static String sanitizeKoharuProjectName(String raw) {
    var s = raw
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    // Strip trailing dots/spaces (Koharu rejects them for cross-platform safety).
    s = s.replaceAll(RegExp(r'[.\s]+$'), '');
    if (s.length > 120) {
      s = s.substring(0, 120).trimRight().replaceAll(RegExp(r'[.\s]+$'), '');
    }
    return s.isEmpty ? 'Untitled' : s;
  }

  static String? extractGalleryId(String text) {
    final match = _galleryIdRegex.firstMatch(text);
    if (match == null) return null;
    return '${match.group(1)!.toLowerCase()}-${match.group(2)!}';
  }

  static String _stripTranslatedSuffix(String title) {
    return title
        .replaceAll(
          RegExp(r'\s*[\(\[](koharu|translated|en)[\)\]]\s*$', caseSensitive: false),
          '',
        )
        .trim();
  }

  /// Normalizes a title across macOS NFC/NFD differences, fullwidth punctuation,
  /// and whitespace so Japanese/Chinese/English titles match reliably.
  static String normalizeTitle(String input) {
    // Decompose-insensitive fold: remove combining marks and normalize punctuation/whitespace.
    return _fold(input)
        .replaceAll(RegExp(r'[\s_\-–—~～・:：;；!！?？,，.。/／\\|｜"“”‘’' "'" r']'), '')
        .replaceAll(RegExp(r'[\(\)（）\[\]【】『』「」]'), '');
  }

  static String _fold(String s) {
    return s
        .replaceAll(RegExp(r'[\u0300-\u036f\u3099\u309a\u200b\u200c\u200d\ufeff]'), '')
        .toLowerCase()
        .trim();
  }

  static KoharuProjectInfo? _findByExactOrFoldedName(
    List<KoharuProjectInfo> projects,
    String targetName,
  ) {
    final folded = _fold(targetName);
    for (final p in projects) {
      if (p.name == targetName || _fold(p.name) == folded) {
        return p;
      }
    }
    return null;
  }
}

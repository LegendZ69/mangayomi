import 'package:mangayomi/models/category.dart';

/// The names of the categories a series is filed in ([ids], its
/// `Manga.categories`), in the library's own tab order: by position, then by
/// id as the library lists ties. An id whose category was deleted since is
/// dropped, since the row keeps it. Hidden categories are named too: they
/// explain why a series shows on no visible tab.
List<String> libraryCategoryNames(List<int>? ids, List<Category> all) {
  if (ids == null || ids.isEmpty) return const [];
  final wanted = ids.toSet();
  final filed =
      all
          .where(
            (c) =>
                wanted.contains(c.id) && (c.name?.trim().isNotEmpty ?? false),
          )
          .toList()
        ..sort((a, b) {
          final byPos = (a.pos ?? 0).compareTo(b.pos ?? 0);
          return byPos != 0 ? byPos : (a.id ?? 0).compareTo(b.id ?? 0);
        });
  return [for (final c in filed) c.name!];
}

/// The heart's tooltip for a series filed in [names]: [inLibrary] (the
/// "In library" its label no longer says) and every name. A screen reader
/// reads it too, so the control still says what it is and that a tap takes
/// the series out. Null when filed nowhere: the label says "In library".
String? libraryCategoryTooltip(String inLibrary, List<String> names) =>
    names.isEmpty ? null : '$inLibrary: ${names.join(', ')}';

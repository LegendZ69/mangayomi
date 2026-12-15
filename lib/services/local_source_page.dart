import 'dart:math';

import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/models/manga.dart';

/// A page of results from the on-device "local" source, which bypasses the
/// extension pipeline entirely - paginating and mapping straight from the
/// manga table instead of going through `getIsolateService`. Every entry
/// point (popular/latest updates/search) shares this shape; only which
/// repository query backs a given page differs.
Future<MPages> localSourcePage(
  Future<List<Manga>> Function(int offset, int limit) fetch,
  int page,
) async {
  const pageSize = 50;
  final result = (await fetch(
    max(0, page - 1) * pageSize,
    pageSize,
  )).map((e) => MManga(name: e.name)).toList();
  // A short page is the last one; saying otherwise asked for the same empty
  // page again on every scroll to the end.
  return MPages(list: result, hasNextPage: result.length == pageSize);
}

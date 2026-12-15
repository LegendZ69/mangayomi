import 'dart:async';

import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/utils/extensions/chapter_extensions.dart';
import 'package:mangayomi/utils/localized_message.dart';
import 'package:shiori/shiori.dart';

/// What being in the library writes on a series: the flag, when it joined
/// (the Date added sort) and where it is filed.
typedef LibraryMembership = ({
  bool favorite,
  int? dateAdded,
  List<int>? categories,
});

LibraryMembership membershipOf(Manga manga) => (
  favorite: manga.favorite ?? false,
  dateAdded: manga.dateAdded,
  // A copy: the caller goes on to change the row it came from.
  categories: manga.categories == null ? null : List.of(manga.categories!),
);

void applyMembership(Manga manga, LibraryMembership membership) {
  manga
    ..favorite = membership.favorite
    ..dateAdded = membership.dateAdded
    ..categories = membership.categories == null
        ? null
        : List.of(membership.categories!);
}

/// Puts [manga] in the library or takes it out at once, and returns what
/// takes it back: the row as it was before, re-read so that a change made
/// meanwhile elsewhere on it is kept. Taking back a series deleted meanwhile
/// does nothing.
///
/// Written at once rather than when the toast goes, so nothing is lost if the
/// app closes while it shows; Undo is a second write.
Future<Future<void> Function()> setInLibrary(
  Manga manga, {
  required bool inLibrary,
}) async {
  final before = membershipOf(manga);
  manga
    ..favorite = inLibrary
    // Now when it joins, 0 when it leaves, as the series page always did.
    ..dateAdded = inLibrary ? DateTime.now().millisecondsSinceEpoch : 0;
  await mangaRepository.save(manga);
  if (!inLibrary) {
    unawaited(cleanupEmptyDownloadDirectoryForManga(manga));
  }
  final id = manga.id;
  return () async {
    if (id == null) return;
    final current = await mangaRepository.findByIdAsync(id);
    if (current == null) return;
    applyMembership(current, before);
    await mangaRepository.save(current);
  };
}

/// [setInLibrary], said in a toast with Undo: a stray press on a cover or on
/// the heart no longer takes a series out of the library unnoticed.
Future<void> setInLibraryWithUndo(
  Manga manga, {
  required bool inLibrary,
}) async {
  // A second tap on the heart before the page redrew: the row is already
  // so, and a new snapshot of it would make the first toast's Undo, which
  // it replaces, an Undo that restores nothing.
  if ((manga.favorite ?? false) == inLibrary) return;
  final undo = await setInLibrary(manga, inLibrary: inLibrary);
  botToast(
    localizedMessage(
      (l10n) => inLibrary ? l10n.added_to_library : l10n.removed_from_library,
    ),
    second: 5,
    tone: ShioriToastTone.success,
    actions: [ShioriToastAction(localizedMessage((l10n) => l10n.undo), undo)],
  );
}

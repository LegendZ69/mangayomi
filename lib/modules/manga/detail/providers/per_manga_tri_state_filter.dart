// The read/write/cycle mechanics shared by the three chapter-list filter
// notifiers in state_providers.dart (downloaded/unread/bookmarked): each
// keeps a list of per-manga filter records in settings (defaulting to
// "off" when this manga has no record yet) and cycles its type through
// 0 (off) -> 1 (match) -> 2 (exclude) -> 0. The three notifiers used to
// copy this by hand, differing only in which settings list and record type
// they point at.
import 'package:riverpod_annotation/riverpod_annotation.dart';

/// Deliberately not constrained with `on Notifier<int>`: Riverpod's
/// generated family-notifier base class doesn't satisfy that constraint
/// cleanly, and it breaks the analyzer's override check on `build()`.
/// Declaring `state` directly is enough - the generated class already has
/// a matching getter/setter.
mixin PerMangaTriStateFilter<T> {
  int get mangaId;
  int get state;
  set state(int value);
  Ref get ref;

  /// The current list of filter records for every manga (from settings).
  List<T> currentList();

  int mangaIdOf(T entry);
  int typeOf(T entry);
  T create(int mangaId, int type);

  /// Stores the list [edit] makes of the stored one. [edit] runs inside the
  /// write transaction, on the list as it is then: a copy taken before the
  /// write queue reached it would undo the settings writes queued ahead.
  Future<void> persist(List<T> Function(List<T> stored) edit);

  int getType() {
    for (final entry in currentList()) {
      if (mangaIdOf(entry) == mangaId) return typeOf(entry);
    }
    return 0;
  }

  Future<void> setType(int type) async {
    await persist(
      (stored) => [
        for (final entry in stored)
          if (mangaIdOf(entry) != mangaId) entry,
        create(mangaId, type),
      ],
    );
    // The chapter list reads the filters back from settings, so the state
    // changes once they are stored: set before, the rebuild it caused while
    // the write queue was busy still filtered with the old ones.
    if (!ref.mounted) return;
    state = type;
  }

  Future<void> update() {
    if (state == 0) {
      return setType(1);
    } else if (state == 1) {
      return setType(2);
    } else {
      return setType(0);
    }
  }
}

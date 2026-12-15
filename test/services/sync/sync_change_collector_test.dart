import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/sync/sync_change_collector.dart';
import 'package:mangayomi_sync/mangayomi_sync.dart';

void main() {
  Map<String, dynamic> manga(int clientId, String name, String link) => {
    'clientId': clientId,
    'source': 'Demo',
    'link': link,
    'itemType': 'MANGA',
    'name': name,
    'description': 'd' * 12000,
    'updatedAt': 10,
  };

  ChangedRows rows(List<Map<String, dynamic>> manga) => ChangedRows.fromRows(
    categories: const [],
    manga: manga,
    chapters: const [],
    tracks: const [],
    histories: const [],
    updates: const [],
    deleted: null,
    settings: null,
    deletionsToClear: const [],
  );

  test('a row too long to send is left out, and the rest still goes', () {
    final changed = rows([
      manga(1, 'Fits', '/fits'),
      manga(2, 'Too long', 'x' * 70000),
    ]);

    expect([for (final m in changed.manga) m['clientId']], [1]);
    expect(changed.unsent.single.toString(), '"Too long" (link)');

    // What is sent passes the other end's checks: it is not refused whole.
    for (final chunk in changed.chunked(5000)) {
      expect(
        () => validateSyncRequest({'since': 0, ...chunk}),
        returnsNormally,
      );
    }
  });

  test('a long description is shortened, not a reason to leave out', () {
    final changed = rows([manga(1, 'Fits', '/fits')]);
    expect(changed.unsent, isEmpty);
    expect((changed.manga.single['description'] as String).length, 10000);
  });

  test('no row goes before the request with what it belongs to', () {
    // The other end drops a row whose manga or chapter it does not have
    // yet: a history went in the first request while most chapters, and
    // the one it names, came only later.
    Map<String, dynamic> chapter(int clientId) => {
      'clientId': clientId,
      'mangaClientId': 3,
      'name': 'Ch $clientId',
      'url': '/c$clientId',
      'updatedAt': 10,
    };
    final changed = ChangedRows.fromRows(
      categories: const [],
      manga: [for (var i = 1; i <= 3; i++) manga(i, 'Title $i', '/t$i')],
      chapters: [for (var i = 1; i <= 5; i++) chapter(i)],
      tracks: const [
        {
          'clientId': 41,
          'mangaClientId': 3,
          'itemType': 'MANGA',
          'updatedAt': 10,
        },
      ],
      histories: const [
        {
          'clientId': 31,
          'mangaClientId': 3,
          'chapterClientId': 5,
          'itemType': 'MANGA',
          'updatedAt': 10,
        },
      ],
      updates: const [],
      deleted: null,
      settings: null,
      deletionsToClear: const [],
    );

    final engine = SyncEngine(MemorySyncStore());
    for (final chunk in changed.chunked(2)) {
      engine.handle({'since': 0, ...chunk});
    }

    final all = engine.handle({});
    List<int> ids(String entity) => [
      for (final row in all[entity] as List) row['clientId'] as int,
    ];
    expect(ids('manga'), [1, 2, 3]);
    expect(ids('chapters'), [1, 2, 3, 4, 5]);
    expect(ids('tracks'), [41]);
    expect(ids('histories'), [31]);
  });

  test('the next since is never past when the rows were read', () {
    ChangedRows readAt(int collectedAt) => ChangedRows.fromRows(
      categories: const [],
      manga: const [],
      chapters: const [],
      tracks: const [],
      histories: const [],
      updates: const [],
      deleted: null,
      settings: null,
      deletionsToClear: const [],
      collectedAt: collectedAt,
    );

    // The other end stamps the end of the sync: what changed here while it
    // ran is older than that.
    expect(readAt(100).sinceAfter(200), 100);
    // Its clock behind this one's.
    expect(readAt(100).sinceAfter(50), 50);
  });
}

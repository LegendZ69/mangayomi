import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/modules/library/providers/file_scanner.dart';
import 'package:mangayomi/modules/library/providers/local_scan_report.dart';
import 'package:mangayomi/modules/onboarding/widgets/onboarding_local_folder_section.dart';

/// The first run says what the folder it just added holds. It looked for the
/// titles under the folder's own name and read the result of whatever scan was
/// at hand, so a folder that was full could be reported empty.
void main() {
  group('localLinkPrefix', () {
    test('a folder named local is looked for under the name it is kept '
        'under', () {
      final folders = normalizeLocalFolders([
        LocalFolder.fromPath(path: '/storage/Mangayomi/local'),
      ]);

      expect(localLinkPrefix(folders, '/storage/Mangayomi/local'), 'Local/');
    });

    test('a second folder of the same name is looked for under its own', () {
      final folders = normalizeLocalFolders([
        LocalFolder.fromPath(path: '/books/Manga'),
        LocalFolder.fromPath(path: '/comics/Manga'),
      ]);

      expect(localLinkPrefix(folders, '/books/Manga'), 'Manga/');
      expect(localLinkPrefix(folders, '/comics/Manga'), 'Manga 2/');
    });

    test('a folder already on the list keeps the name given to it', () {
      final folders = normalizeLocalFolders([
        LocalFolder(name: 'Comics', path: '/books/Manga'),
      ]);

      expect(localLinkPrefix(folders, '/books/Manga'), 'Comics/');
    });
  });

  group('scanWithCurrentFolders', () {
    late List<Completer<void>> scans;
    late ProviderContainer container;

    setUp(() {
      scans = [];
      container = ProviderContainer(
        overrides: [
          scanLocalLibraryProvider.overrideWith((ref) async {
            ref.keepAlive();
            final scan = Completer<void>();
            scans.add(scan);
            await scan.future;
          }),
        ],
      );
      addTearDown(container.dispose);
    });

    test(
      'waits out a scan under way, then runs one that sees the folder',
      () async {
        // Started before the folder was added: it read the list without it.
        unawaited(container.read(scanLocalLibraryProvider.future));
        container.read(localScanStateProvider.notifier).started();
        expect(scans, hasLength(1));

        var done = false;
        unawaited(scanWithCurrentFolders(container).then((_) => done = true));
        await pumpEventQueue();
        expect(scans, hasLength(1));

        scans[0].complete();
        container.read(localScanStateProvider.notifier).finished(null);
        await pumpEventQueue();
        expect(scans, hasLength(2));
        expect(done, isFalse);

        scans[1].complete();
        await pumpEventQueue();
        expect(done, isTrue);
      },
    );

    test('does not hand back a scan that has just ended', () async {
      unawaited(container.read(scanLocalLibraryProvider.future));
      scans[0].complete();
      await pumpEventQueue();

      var done = false;
      unawaited(scanWithCurrentFolders(container).then((_) => done = true));
      await pumpEventQueue();
      expect(scans, hasLength(2));
      expect(done, isFalse);

      scans[1].complete();
      await pumpEventQueue();
      expect(done, isTrue);
    });

    test('a failed scan under way does not stop the new one', () async {
      final first = container.read(scanLocalLibraryProvider.future);
      unawaited(first.then((_) {}, onError: (_) {}));
      container.read(localScanStateProvider.notifier).started();

      final run = scanWithCurrentFolders(container);
      scans[0].completeError(StateError('unreadable folder'));
      await pumpEventQueue();
      expect(scans, hasLength(2));

      scans[1].complete();
      await run;
    });
  });
}

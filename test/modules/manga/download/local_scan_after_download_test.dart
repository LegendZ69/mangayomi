import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/manga/download/providers/download_provider.dart';

/// A finished download rescans the local library only when what it wrote can
/// be in it: a scan walks every local folder and reads every cover again.
void main() {
  const series = '/storage/Mangayomi/downloads/Manga/Source (EN)/One Piece';

  test('a download outside every local folder does not rescan', () {
    expect(
      downloadTouchesLocalFolders(series, [
        '/storage/Mangayomi/local',
        '/storage/Comics',
      ]),
      isFalse,
    );
  });

  test('no local folder at all does not rescan', () {
    expect(downloadTouchesLocalFolders(series, const []), isFalse);
    expect(downloadTouchesLocalFolders(series, const ['']), isFalse);
  });

  test('a download inside a local folder rescans', () {
    expect(
      downloadTouchesLocalFolders(series, ['/storage/Mangayomi/downloads']),
      isTrue,
    );
    expect(downloadTouchesLocalFolders(series, [series]), isTrue);
  });

  test('a local folder inside the series folder rescans', () {
    expect(downloadTouchesLocalFolders(series, ['$series/Chapter 1']), isTrue);
  });

  test('a folder that only shares a prefix is not the same folder', () {
    expect(
      downloadTouchesLocalFolders(series, [
        '/storage/Mangayomi/downloads/Manga/Source (EN)/One',
      ]),
      isFalse,
    );
  });
}

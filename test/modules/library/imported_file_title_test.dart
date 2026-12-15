import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';

void main() {
  test('only the extension at the end of the name is dropped', () {
    expect(
      importedFileTitle('/videos/One.Piece.movie.01.mkv'),
      'One.Piece.movie.01',
    );
    expect(importedFileTitle('/comics/My.zipped.files.zip'), 'My.zipped.files');
    expect(importedFileTitle('/torrents/Show.mp4.torrent'), 'Show.mp4');
  });

  test('the extension is recognised in any case', () {
    expect(importedFileTitle('/comics/Vol 01.CBZ'), 'Vol 01');
    expect(importedFileTitle('/videos/Episode 1.MKV'), 'Episode 1');
  });

  test('every format the import picker offers loses its extension', () {
    for (final extension in ['cbz', 'zip', 'cbr', 'rar', 'cbt', 'tar']) {
      expect(importedFileTitle('/comics/Vol 01.$extension'), 'Vol 01');
    }
    expect(importedFileTitle('/novels/Book.epub'), 'Book');
  });

  test('a Windows path gives its file name', () {
    expect(importedFileTitle(r'C:\Users\me\Comics\b.zip'), 'b');
  });

  test('a name without a known extension is kept whole', () {
    expect(importedFileTitle('/files/README'), 'README');
    expect(importedFileTitle('/files/notes.v2'), 'notes.v2');
  });
}

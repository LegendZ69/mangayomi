import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/archive_reader/providers/archive_reader_providers.dart';
import 'package:mangayomi/src/rust/api/rar.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('archive_reader');
  });

  tearDown(() {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  Archive twoPages() => Archive()
    ..addFile(ArchiveFile('10.png', 2, [1, 0]))
    ..addFile(ArchiveFile('2.png', 1, [2]));

  File write(String name, List<int> bytes) =>
      File(p.join(directory.path, name))..writeAsBytesSync(bytes);

  Future<T> read<T>(Future<T> Function(ProviderContainer) body) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return body(container);
  }

  // Many .cbr files in the wild are ZIPs. Sent to the RAR reader by their
  // name, they failed to open although any comic reader opens them.
  test('a ZIP named .cbr opens as a ZIP', () async {
    final file = write('misnamed.cbr', ZipEncoder().encodeBytes(twoPages()));

    final archive = await read(
      (c) => c.read(getArchiveDataFromFileProvider(file.path).future),
    );
    expect(archive.images!.map((i) => i.name), ['2.png', '10.png']);

    final (name, _, cover, _) = await read(
      (c) => c.read(getArchivesDataFromFileProvider(file.path).future),
    );
    expect(name, 'misnamed');
    expect(cover, [2]);
  });

  // The archive package writes tars without the ustar magic, so this one is
  // recognised by its name alone, as it was before signatures were read.
  test('a tar without a signature still opens by its name', () async {
    final file = write('chapter.cbt', TarEncoder().encodeBytes(twoPages()));

    final archive = await read(
      (c) => c.read(getArchiveDataFromFileProvider(file.path).future),
    );
    expect(archive.images!.map((i) => i.name), ['2.png', '10.png']);
  });

  test('a correctly named ZIP still opens', () async {
    final file = write('chapter.cbz', ZipEncoder().encodeBytes(twoPages()));

    final archive = await read(
      (c) => c.read(getArchiveDataFromFileProvider(file.path).future),
    );
    expect(archive.images!.map((i) => i.name), ['2.png', '10.png']);
  });

  // The Rust reader hands RAR pages back in plain string order and keeps the
  // resource forks macOS packs next to every file.
  test('RAR pages are naturally ordered without resource forks', () {
    LocalRarImage page(String name) =>
        LocalRarImage(name: name, image: Uint8List(0));

    final pages = rarPagesInReaderOrder([
      page('10.jpg'),
      page('2.jpg'),
      page('__MACOSX/._1.jpg'),
      page('1.jpg'),
    ]);

    expect(pages.map((i) => i.name), ['1.jpg', '2.jpg', '10.jpg']);
  });

  // The Rust reader accepts more image types than the ZIP path, and those
  // pages were shown before the list was sorted here.
  test('RAR pages the Rust reader kept are not dropped', () {
    final pages = rarPagesInReaderOrder([
      LocalRarImage(name: '02.bmp', image: Uint8List(0)),
      LocalRarImage(name: '01.heic', image: Uint8List(0)),
    ]);

    expect(pages.map((i) => i.name), ['01.heic', '02.bmp']);
  });

  test('RAR page names drop their folder, as for a ZIP', () {
    final pages = rarPagesInReaderOrder([
      LocalRarImage(name: 'chapter/01.jpg', image: Uint8List.fromList([7])),
    ]);

    expect(pages.single.name, '01.jpg');
    expect(pages.single.image, [7]);
  });
}

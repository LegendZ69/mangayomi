import 'package:file_picker/file_picker.dart';
import 'package:mangayomi/models/chapter.dart';
import 'package:mangayomi/repositories/chapter_repository.dart';
import 'package:mangayomi/repositories/manga_repository.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/modules/library/providers/local_archive.dart';
import 'package:mangayomi/services/torrent_server.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
part 'add_torrent.g.dart';

@riverpod
Future addTorrentFromUrlOrFromFile(
  Ref ref,
  Manga? mManga, {
  required bool init,
  String? url,
}) async {
  List<PlatformFile>? files;
  if (url == null) {
    files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['torrent'],
      linuxOptions: const LinuxOptions(lockParentWindow: true),
    );
  }

  if (files?.isNotEmpty ?? false || url != null) {
    String torrentName = "";
    if (url != null) {
      torrentName = (await MTorrentServer().getTorrentPlaylist(
        url,
        null,
      )).$1.first.quality;
    }
    final dateNow = DateTime.now().millisecondsSinceEpoch;
    final manga =
        mManga ??
        Manga(
          favorite: true,
          source: 'torrent',
          author: '',
          itemType: ItemType.anime,
          genre: [],
          imageUrl: '',
          lang: '',
          link: '',
          name: url != null
              ? torrentName
              : importedFileTitle(files!.first.path!),
          dateAdded: dateNow,
          lastUpdate: dateNow,
          status: Status.unknown,
          description: '',
          isLocalArchive: true,
          artist: '',
          updatedAt: dateNow,
          sourceId: null,
        );

    // The cover is left alone: a new entry has none, and adding episodes to
    // an existing one used to throw away the cover the reader had set.
    if (url != null) {
      await mangaRepository.writeTransaction(() {
        mangaRepository.putSync(manga);
        final chapters = Chapter(
          name: torrentName,
          url: url,
          mangaId: manga.id,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        )..manga.value = manga;
        chapterRepository.putSync(chapters);
        chapters.manga.saveSync();
      });
    } else {
      for (var file in files!.reversed) {
        String name = importedFileTitle(file.path!);

        await mangaRepository.writeTransaction(() {
          mangaRepository.putSync(manga);
          final chapters = Chapter(
            name: name,
            archivePath: file.path,
            mangaId: manga.id,
            updatedAt: DateTime.now().millisecondsSinceEpoch,
          )..manga.value = manga;
          chapterRepository.putSync(chapters);
          chapters.manga.saveSync();
        });
      }
    }
  }
  return "";
}

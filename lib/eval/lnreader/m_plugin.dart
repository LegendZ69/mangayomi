/// [value] as a whole number, or null. "NaN" and "Infinity" parse as numbers
/// but have no integer, and toInt() on them throws.
int? _finiteInt(Object? value) {
  final number = num.tryParse(value?.toString() ?? '');
  return number != null && number.isFinite ? number.toInt() : null;
}

class ChapterItem {
  String name;
  String path;
  String? releaseTime;
  int? chapterNumber;
  String? page;
  String? scanlator;

  ChapterItem({
    required this.name,
    required this.path,
    this.releaseTime,
    this.chapterNumber,
    this.page,
    this.scanlator,
  });

  // Plugins are not typed at run time: a release time given as a number, a
  // chapter number as text or a page as a number failed the whole novel. A
  // missing path is still an error, not the text "null".
  factory ChapterItem.fromJson(Map<String, dynamic> json) {
    return ChapterItem(
      name: json['name']?.toString() ?? '',
      path: (json['path'] as Object).toString(),
      releaseTime: json['releaseTime']?.toString(),
      chapterNumber: _finiteInt(json['chapterNumber']),
      page: json['page']?.toString(),
      scanlator: json['scanlator'] is List
          ? (json['scanlator'] as List).join(', ')
          : json['scanlator']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'path': path,
      'releaseTime': releaseTime,
      'chapterNumber': chapterNumber,
      'page': page,
      'scanlator': scanlator,
    };
  }
}

class NovelItem {
  String name;
  String path;
  String? cover;

  NovelItem({required this.name, required this.path, this.cover});

  // A listing item without a name is still shown rather than failing the
  // whole listing.
  factory NovelItem.fromJson(Map<String, dynamic> json) {
    return NovelItem(
      name: json['name']?.toString() ?? '',
      path: (json['path'] as Object).toString(),
      cover: json['cover']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {'name': name, 'path': path, 'cover': cover};
  }
}

class SourceNovel extends NovelItem {
  String? genres;
  String? summary;
  String? author;
  String? artist;
  String? status;
  double? rating;
  List<ChapterItem>? chapters;
  int? totalPages;

  SourceNovel({
    required super.name,
    required super.path,
    super.cover,
    this.genres,
    this.summary,
    this.author,
    this.artist,
    this.status,
    this.rating,
    this.chapters,
    this.totalPages,
  });

  factory SourceNovel.fromJson(Map<String, dynamic> json) {
    if (json['path'] == null) {
      // Reported as "path is null" and filed as an app bug (#936), because a
      // bare string says nothing about whose fault it is. A novel with no
      // path came from the plugin, and the fix belongs wherever that plugin
      // is maintained.
      throw Exception(
        'The source returned a novel with no path, so it cannot be opened. '
        'This is the extension rather than Mangayomi'
        '${json['name'] is String ? ' (while reading "${json['name']}")' : ''}.',
      );
    }
    return SourceNovel(
      name: json['name']?.toString() ?? '',
      path: (json['path'] as Object).toString(),
      cover: json['cover']?.toString(),
      genres: json['genres'] is List
          ? (json['genres'] as List).join(',')
          : json['genres']?.toString(),
      summary: json['summary']?.toString(),
      author: json['author']?.toString(),
      artist: json['artist']?.toString(),
      status: json['status']?.toString(),
      rating: double.tryParse(json['rating']?.toString() ?? ''),
      chapters: (json['chapters'] as List<dynamic>?)
          ?.map((item) => ChapterItem.fromJson(item))
          .toList(),
      totalPages: json['totalPages'] is int
          ? json['totalPages'] as int
          : int.tryParse(json['totalPages']?.toString() ?? ''),
    );
  }

  @override
  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'path': path,
      'cover': cover,
      'genres': genres,
      'summary': summary,
      'author': author,
      'artist': artist,
      'status': status,
      'rating': rating,
      'chapters': chapters?.map((item) => item.toJson()).toList(),
      'totalPages': totalPages,
    };
  }
}

class SourcePage {
  List<ChapterItem> chapters;

  SourcePage({required this.chapters});

  factory SourcePage.fromJson(Map<String, dynamic> json) {
    return SourcePage(
      chapters:
          (json['chapters'] as List<dynamic>?)
              ?.map((item) => ChapterItem.fromJson(item))
              .toList() ??
          [],
    );
  }

  Map<String, dynamic> toJson() {
    return {'chapters': chapters.map((item) => item.toJson()).toList()};
  }
}

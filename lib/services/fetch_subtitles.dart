import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/utils/constant.dart';

// The services this file used are gone: api.imdbapi.dev no longer resolves,
// and the Wyzie proxy answers every search with "Invalid API key". Stremio's
// public add-ons serve the same three steps without a key: Cinemeta finds
// titles and lists episodes by IMDb id, its OpenSubtitles add-on lists the
// subtitle files of a film or an episode.
const _cinemeta = 'https://v3-cinemeta.strem.io';
const _openSubtitles = 'https://opensubtitles-v3.strem.io';
const _requestTimeout = Duration(seconds: 20);

// A failed lookup throws from all three functions below. They used to
// answer "nothing found" instead, which the sheet showed as "No result" for
// a dead host exactly as for a title nobody has subtitled.

/// The series and films matching [query], the best match of each first.
Future<List<ImdbTitle>> fetchImdbTitles(
  String query, {
  http.Client? client,
}) async {
  if (query.trim().isEmpty) return [];
  final http = client ?? MClient.init(reqcopyWith: {'useDartHttpClient': true});
  // Encoded as one component: the term sits in the path, where a raw "&",
  // "#" or "?" would end it early.
  final term = Uri.encodeComponent(query.trim());
  final found = await Future.wait([
    for (final type in const ['series', 'movie'])
      _getJson(
        http,
        Uri.parse('$_cinemeta/catalog/$type/top/search=$term.json'),
      ).then(
        (data) => [
          for (final meta in _list(data, 'metas'))
            if (meta is Map<String, dynamic> && meta['id'] is String)
              ImdbTitle.fromJson(meta),
        ],
      ),
  ]);
  final series = found[0];
  final movies = found[1];
  return [
    for (var i = 0; i < series.length || i < movies.length; i++) ...[
      if (i < series.length) series[i],
      if (i < movies.length) movies[i],
    ],
  ];
}

/// The episodes of the series [imdbId], in order with specials last; null
/// for a film, which has none to choose between: the sheet then lists its
/// subtitles at once, and goes back from them to the titles.
Future<List<ImdbEpisode>?> fetchImdbEpisodes(
  String imdbId, {
  http.Client? client,
}) async {
  final http = client ?? MClient.init(reqcopyWith: {'useDartHttpClient': true});
  // A film has no series entry: Cinemeta answers an empty object, or 404.
  final data = await _getJson(
    http,
    Uri.parse('$_cinemeta/meta/series/${Uri.encodeComponent(imdbId)}.json'),
    missingIsEmpty: true,
  );
  final meta = data['meta'];
  final videos = meta is Map<String, dynamic> ? meta['videos'] : null;
  final episodes = [
    if (videos is List)
      for (final video in videos)
        if (video is Map<String, dynamic> && video['id'] is String)
          ImdbEpisode.fromJson(video),
  ];
  int order(String number) => int.tryParse(number) ?? 0;
  // Season 0 holds the specials.
  int season(ImdbEpisode e) => order(e.season) == 0 ? 1 << 30 : order(e.season);
  episodes.sort((a, b) {
    final bySeason = season(a).compareTo(season(b));
    return bySeason != 0
        ? bySeason
        : order(a.episode).compareTo(order(b.episode));
  });
  return episodes.isEmpty ? null : episodes;
}

/// The subtitle files of [id]: a film's IMDb id, or an [ImdbEpisode.id].
Future<List<ImdbSubtitle>> fetchImdbSubtitles(
  String id, {
  http.Client? client,
}) async {
  final http = client ?? MClient.init(reqcopyWith: {'useDartHttpClient': true});
  // An episode id is "<series id>:<season>:<episode>".
  final type = id.contains(':') ? 'series' : 'movie';
  final data = await _getJson(
    http,
    Uri.parse(
      '$_openSubtitles/subtitles/$type/${Uri.encodeComponent(id)}.json',
    ),
  );
  return [
    for (final subtitle in _list(data, 'subtitles'))
      if (subtitle is Map<String, dynamic> && subtitle['url'] is String)
        ImdbSubtitle.fromJson(subtitle),
  ];
}

Future<Map<String, dynamic>> _getJson(
  http.Client http,
  Uri url, {
  bool missingIsEmpty = false,
}) async {
  final res = await http
      .get(
        url,
        headers: {
          "Accept": "application/json",
          "User-Agent": metadataApiUserAgent,
        },
      )
      .timeout(_requestTimeout);
  if (missingIsEmpty && res.statusCode == HttpStatus.notFound) return {};
  if (res.statusCode != HttpStatus.ok) {
    throw HttpException('HTTP ${res.statusCode}', uri: url);
  }
  final data = json.decode(utf8.decode(res.bodyBytes));
  if (data is! Map<String, dynamic>) {
    throw FormatException('Unexpected answer from ${url.host}');
  }
  return data;
}

/// The list under [key]. Its absence means the service answered something
/// else than a result (an error object with status 200, as the previous
/// subtitle service did), which is a failure and not an empty result.
List<dynamic> _list(Map<String, dynamic> data, String key) {
  final list = data[key];
  if (list is! List) {
    throw FormatException(
      'Unexpected answer: ${data['message'] ?? 'no "$key"'}',
    );
  }
  return list;
}

class ImdbTitle {
  final String id;
  final String? type;
  final String primaryTitle;
  final String? originalTitle;
  final String? primaryImage;
  final int? startYear;
  final int? endYear;
  final double? aggregateRating;
  final int? voteCount;

  ImdbTitle({
    required this.id,
    this.type,
    required this.primaryTitle,
    this.originalTitle,
    this.primaryImage,
    this.startYear,
    this.endYear,
    this.aggregateRating,
    this.voteCount,
  });

  /// From a Cinemeta catalog entry.
  factory ImdbTitle.fromJson(Map<String, dynamic> json) {
    // "2008", "2008–2013", or "2008–" while it still runs.
    final years = RegExp(r'\d{4}')
        .allMatches(json["releaseInfo"]?.toString() ?? '')
        .map((match) => int.parse(match[0]!))
        .toList();
    return ImdbTitle(
      id: json["id"],
      type: json["type"]?.toString(),
      primaryTitle: json["name"]?.toString() ?? "???",
      primaryImage: json["poster"] is String ? json["poster"] : null,
      startYear: years.isEmpty ? null : years.first,
      endYear: years.length > 1 ? years[1] : null,
      aggregateRating: double.tryParse(json["imdbRating"]?.toString() ?? ''),
    );
  }
}

class ImdbEpisode {
  /// "<series id>:<season>:<episode>", what [fetchImdbSubtitles] takes.
  final String id;
  final String title;
  final String? primaryImage;
  final String season;
  final String episode;

  ImdbEpisode({
    required this.id,
    required this.title,
    this.primaryImage,
    required this.season,
    required this.episode,
  });

  /// From a Cinemeta video entry.
  factory ImdbEpisode.fromJson(Map<String, dynamic> json) {
    return ImdbEpisode(
      id: json["id"],
      title: (json["name"] ?? json["title"])?.toString() ?? "???",
      primaryImage: json["thumbnail"] is String ? json["thumbnail"] : null,
      season: json["season"]?.toString() ?? "?",
      episode: (json["episode"] ?? json["number"])?.toString() ?? "?",
    );
  }
}

class ImdbSubtitle {
  final String id;
  final String? url;
  final String? flagUrl;
  final String? format;
  final String? encoding;
  final String? displayLang;
  final String? language;
  final String? name;
  final bool isHearingImpaired;

  ImdbSubtitle({
    required this.id,
    this.url,
    this.flagUrl,
    this.format,
    this.encoding,
    this.displayLang,
    this.language,
    this.name,
    required this.isHearingImpaired,
  });

  /// From an entry of Stremio's OpenSubtitles add-on.
  factory ImdbSubtitle.fromJson(Map<String, dynamic> json) {
    final language = json["lang"]?.toString();
    final fileName = json["subtitleFileName"]?.toString();
    final extension = fileName == null || !fileName.contains('.')
        ? null
        : fileName.substring(fileName.lastIndexOf('.') + 1).toLowerCase();
    return ImdbSubtitle(
      id: json["id"].toString(),
      url: json["url"],
      format: const {'srt', 'ass', 'ssa', 'sub', 'vtt'}.contains(extension)
          ? extension
          : null,
      // The url serves the file converted to UTF-8, whatever "SubEncoding"
      // says it was uploaded in.
      displayLang: language == null
          ? null
          : _languageNames[language] ?? language.toUpperCase(),
      language: language,
      name: fileName ?? json["movieReleaseName"]?.toString(),
      isHearingImpaired: false,
    );
  }
}

/// OpenSubtitles' language codes: ISO 639-2, plus a few of its own for
/// regional variants. A code missing here is shown as it is.
const _languageNames = {
  'alb': 'Albanian',
  'ara': 'Arabic',
  'arm': 'Armenian',
  'baq': 'Basque',
  'ben': 'Bengali',
  'bos': 'Bosnian',
  'bul': 'Bulgarian',
  'bur': 'Burmese',
  'cat': 'Catalan',
  'chi': 'Chinese (Simplified)',
  'cze': 'Czech',
  'dan': 'Danish',
  'dut': 'Dutch',
  'ell': 'Greek',
  'eng': 'English',
  'est': 'Estonian',
  'fin': 'Finnish',
  'fre': 'French',
  'geo': 'Georgian',
  'ger': 'German',
  'glg': 'Galician',
  'heb': 'Hebrew',
  'hin': 'Hindi',
  'hrv': 'Croatian',
  'hun': 'Hungarian',
  'ice': 'Icelandic',
  'ind': 'Indonesian',
  'ita': 'Italian',
  'jpn': 'Japanese',
  'kor': 'Korean',
  'lav': 'Latvian',
  'lit': 'Lithuanian',
  'mac': 'Macedonian',
  'mal': 'Malayalam',
  'may': 'Malay',
  'mon': 'Mongolian',
  'nor': 'Norwegian',
  'per': 'Persian',
  'pob': 'Portuguese (Brazil)',
  'pol': 'Polish',
  'por': 'Portuguese',
  'rum': 'Romanian',
  'rus': 'Russian',
  'scc': 'Serbian',
  'sin': 'Sinhala',
  'slo': 'Slovak',
  'slv': 'Slovenian',
  'spa': 'Spanish',
  'spl': 'Spanish (Latin America)',
  'spn': 'Spanish (Spain)',
  'srp': 'Serbian',
  'swe': 'Swedish',
  'tam': 'Tamil',
  'tel': 'Telugu',
  'tgl': 'Tagalog',
  'tha': 'Thai',
  'tur': 'Turkish',
  'ukr': 'Ukrainian',
  'urd': 'Urdu',
  'vie': 'Vietnamese',
  'zhe': 'Chinese (bilingual)',
  'zht': 'Chinese (Traditional)',
};

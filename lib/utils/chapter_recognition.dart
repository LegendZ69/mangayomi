import 'package:mangayomi/utils/log/logger.dart';

class ChapterRecognition {
  static final _unwanted = RegExp(
    r"\b(?:v|ver|vol|version|volume|season|staffel|saison|temporada|s|t)[^a-z]?[0-9]+",
  );
  static final _unwantedWhiteSpace = RegExp(r"\s(?=extra|special|omake)");
  static final _seasonKeyword = RegExp(
    r"\b(?:staffel|season|saison|temporada|s|t)\s*([0-9]+)",
  );
  static final _episodeKeyword = RegExp(
    r"\b(?:folge|episode|episodio|ep\.?)\s*([0-9]+(?:\.[0-9]+)?)",
  );
  // lookbehind for "ch." then zero or more spaces.
  static final _chNotation = RegExp(
    r"(?<=ch\.) *([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?",
  );
  static final _bareNumber = RegExp(r"([0-9]+)(\.[0-9]+)?(\.?[a-z]+)?");
  static final _anyNumber = RegExp(r"[0-9]+(?:\.[0-9]+)?");

  // Explicit CJK kanji numerals only when anchored to a chapter/part marker,
  // never inside arbitrary title words (e.g. "一等地", "三つの家").
  static final _kanjiOrdinalUnit = RegExp(
    r'第([〇零一二三四五六七八九十壱壹弐貳参參肆伍陸漆捌玖拾]+)(?=[話话談譚章節回幕編篇巻卷部集])',
  );
  static final _kanjiPartPrefix = RegExp(
    r'(其の|その|其之)([一二三四五六七八九十壱壹弐貳参參肆伍陸漆捌玖拾]+)(?=$|[\s.,\-_/・:：)\]）】〕〉》」』])',
  );
  static final _kanjiBracketed = RegExp(
    r'[(\[（【〔〈《「『]\s*([一二三四五六七八九十壱壹弐貳参參肆伍陸漆捌玖拾]+)\s*[)\]）】〕〉》」』]',
  );

  // Ordered tokens extracted left-to-right from a normalised chapter title:
  // numbers (preserving exact fractional digits so 1.1 != 1.10), CJK/Korean
  // part labels (前編/中編/後編, 上/中/下, ...), Roman numerals, and lettered
  // parts (Part A/B, (a)/(b), 1a/1b).
  static final _partTokenPattern = RegExp(
    r'(?<num>(?<numInt>[0-9]+)(?:\.(?<numFrac>[0-9]+))?(?:\.?(?<numAlpha>[a-z])(?![a-z]))?)'
    r'|(?:\b(?:part|pt\.?)\s*(?:(?<partRoman>viii|vii|xii|iii|iv|vi|ix|xi|ii|i|v|x)\b|(?<partAlpha>[a-z])(?![a-z])))'
    r'|(?<cjkFirst>前編|前篇|前半|上編|上篇|上巻|上卷|前話|전편|상편|상권)'
    r'|(?<cjkMid>中編|中篇|中盤|中巻|中卷|中話|중편|중권)'
    r'|(?<cjkLast>後編|後篇|后编|后篇|後半|后半|下編|下篇|下巻|下卷|後話|后话|후편|하편|하권)'
    r'|(?<cjkFinal>完結編|完結篇|完结篇|最終編|最终篇|완결편)'
    r'|(?:[(\[（【〔〈《「『]\s*(?<brCjkPart>[上中下前後后상중하])\s*[)\]）】〕〉》」』])'
    r'|(?:(?<=^|[\s._/・:：話话談譚章節回幕화0-9])(?<delimCjkPart>[上中下前後后])(?=$|[\s._/・:：)\]）】〕〉》」』]))'
    r'|(?:(?<=[\s._/・:：화0-9])(?<delimKoPart>[상중하])(?=$))'
    r'|(?:[(\[（【]\s*(?:(?<brRoman>viii|vii|xii|iii|iv|vi|ix|xi|ii|i|v|x)|(?<brAlpha>[a-z]))\s*[)\]）】])'
    r'|(?:(?<=[\s._/:：])(?<bareRoman>viii|vii|xii|iii|iv|vi|ix|xi|ii)(?=$|[\s._/:：)\]）】]))'
    r'|(?:(?<=(?:^|[^a-z])[\s._/:：])(?<endAlpha>[a-z])(?=$))',
  );

  static final _englishKind = RegExp(
    r"\b(?:ova|oad|special|sp|movie|film|extra|omake|bonus|side ?story|afterword|epilogue|prologue|preview|interlude|one\.?shot)\b",
  );
  static final _cjkKind = RegExp(
    r'番外編|番外篇|番外|特別編|特別篇|特别篇|特別読切|読切|読み切り|おまけ|オマケ|あとがき|予告|预告|試し読み|プロローグ|エピローグ|外伝|外傳|幕間|閑話|特典|序章|尾声|后记|외전|특별편|번외|후기|예고|프롤로그|에필로그',
  );

  static const _kanjiDigits = <String, int>{
    '〇': 0,
    '零': 0,
    '一': 1,
    '壱': 1,
    '壹': 1,
    '二': 2,
    '弐': 2,
    '貳': 2,
    '三': 3,
    '参': 3,
    '參': 3,
    '四': 4,
    '肆': 4,
    '五': 5,
    '伍': 5,
    '六': 6,
    '陸': 6,
    '七': 7,
    '漆': 7,
    '八': 8,
    '捌': 8,
    '九': 9,
    '玖': 9,
    '十': 10,
    '拾': 10,
  };

  static const _romanValues = <String, int>{
    'i': 1,
    'ii': 2,
    'iii': 3,
    'iv': 4,
    'v': 5,
    'vi': 6,
    'vii': 7,
    'viii': 8,
    'ix': 9,
    'x': 10,
    'xi': 11,
    'xii': 12,
  };

  // Dedup so a repeatedly-rebuilt chapter list doesn't spam the log file
  // with the same unrecognized name on every rebuild.
  static final Set<String> _loggedUnrecognized = {};

  /// Sort key for a single chapter with no list context. Always buckets by
  /// season when present: key = season * 100000 + episode.
  int parseChapterNumber(String mangaTitle, String chapterName) {
    final (season, ep) = rawSeasonAndNumber(mangaTitle, chapterName);
    return _withSeason(season, ep ?? 0).toInt();
  }

  /// Episode number within a season, for tracker updates (MAL/AniList/Kitsu)
  /// and AniSkip results. The tracker entry is already season-specific,
  /// so season is never applied.
  int parseEpisodeNumber(String mangaTitle, String chapterName) {
    final (_, ep) = rawSeasonAndNumber(mangaTitle, chapterName);
    return (ep ?? 0).toInt();
  }

  /// The key that answers "are these two the same chapter".
  ///
  /// Season is part of the answer. Without it, episode 1 of season 2 is the
  /// same chapter as episode 1 of season 1, and whichever arrives second is
  /// dropped before it reaches the library. A show with two seasons then
  /// displays one of them.
  ///
  /// Null when the name carries no number at all, because "Special" and
  /// "Prologue" are not all the same chapter either. Callers skip the
  /// composite check in that case rather than folding them together.
  ///
  /// Every part token in the name (all numbers with exact fractional digits,
  /// circled/full-width/kanji/Roman numerals, lettered parts, CJK/Korean part
  /// labels like 前編/中編/後編 and 上/中/下) and its kind (OVA, special,
  /// 番外編, ...) are part of it too, so split chapters never collapse to a
  /// single entry.
  ///
  /// [scanlator] is omitted by callers deciding whether read state carries
  /// over, since the same episode from a different group is still that
  /// episode.
  String? chapterIdentityKey(
    String mangaTitle,
    String chapterName, [
    String? scanlator,
  ]) {
    final (season, ep) = rawSeasonAndNumber(mangaTitle, chapterName);
    if (ep == null || ep <= 0) return null;
    final normalised = _normalised(mangaTitle, chapterName);
    final tokens = _extractPartTokens(normalised).map((t) => t.key).join(',');
    final kinds = _extractKinds(normalised);
    return '$season::$ep::$tokens ${kinds.join(',')}::${scanlator ?? ''}';
  }

  /// Every number in [chapterName], in order, the series title left out.
  ///
  /// The chapter number is only the first of them, so this is what tells
  /// apart, and orders, the parts of one chapter: "第1譚 自動描画(1)", "(2)"
  /// and "(3)", "第4話 ... ①".."④", or "Chapter 10 - Part 2".
  List<double> numbersIn(String mangaTitle, String chapterName) => [
    for (final m in _anyNumber.allMatches(_normalised(mangaTitle, chapterName)))
      double.parse(m[0]!),
  ];

  /// Sort key sequence for ordering parts that share a main chapter number:
  /// numbers (with fractional tie-breaker so 1.1 < 1.10), circled/kanji/Roman
  /// numerals, lettered parts, and CJK/Korean part markers (前編 < 中編 < 後編,
  /// 上 < 中 < 下), in order of appearance, followed by whether the chapter is
  /// an extra/special kind so a main chapter precedes its bonus.
  List<double> partSortKeys(String mangaTitle, String chapterName) {
    final normalised = _normalised(mangaTitle, chapterName);
    final keys = <double>[
      for (final token in _extractPartTokens(normalised)) ...token.sortKeys,
    ];
    final kinds = _extractKinds(normalised);
    if (kinds.isNotEmpty) {
      keys.add(1);
    }
    return keys;
  }

  List<String> _extractKinds(String normalised) {
    final kinds = <String>{
      for (final m in _englishKind.allMatches(normalised))
        m[0]!.replaceAll(' ', '').replaceAll('.', ''),
      for (final m in _cjkKind.allMatches(normalised)) m[0]!,
    }.toList()..sort();
    return kinds;
  }

  List<_PartToken> _extractPartTokens(String normalised) {
    final tokens = <_PartToken>[];
    for (final m in _partTokenPattern.allMatches(normalised)) {
      if (m.namedGroup('num') != null) {
        final rawInt = m.namedGroup('numInt')!;
        final rawFrac = m.namedGroup('numFrac');
        final alpha = m.namedGroup('numAlpha');
        final strippedInt = rawInt.replaceFirst(RegExp(r'^0+'), '');
        final intPart = strippedInt.isEmpty ? '0' : strippedInt;
        final hasNonZeroFrac =
            rawFrac != null && RegExp(r'[1-9]').hasMatch(rawFrac);
        final numValue =
            double.tryParse(rawFrac != null ? '$rawInt.$rawFrac' : rawInt) ??
            0.0;
        final fracTie = hasNonZeroFrac
            ? (double.tryParse(rawFrac) ?? 0.0)
            : 0.0;
        final alphaOrd = alpha == null
            ? null
            : (alpha.codeUnitAt(0) - 0x60).toDouble();
        final keyBuf = StringBuffer('n:$intPart');
        if (hasNonZeroFrac) keyBuf.write('.$rawFrac');
        if (alphaOrd != null) keyBuf.write('a${alphaOrd.toInt()}');
        tokens.add(
          _PartToken(keyBuf.toString(), [numValue, fracTie, ?alphaOrd]),
        );
      } else if (m.namedGroup('partRoman') case final r?) {
        final value = _romanValues[r]!;
        tokens.add(_PartToken('r:$value', [value.toDouble(), 0.0]));
      } else if (m.namedGroup('partAlpha') case final a?) {
        final value = a.codeUnitAt(0) - 0x60;
        tokens.add(_PartToken('a:$value', [value.toDouble(), 0.0]));
      } else if (m.namedGroup('cjkFirst') != null) {
        tokens.add(const _PartToken('p:1', [1.0, 0.0]));
      } else if (m.namedGroup('cjkMid') != null) {
        tokens.add(const _PartToken('p:2', [2.0, 0.0]));
      } else if (m.namedGroup('cjkLast') != null) {
        tokens.add(const _PartToken('p:3', [3.0, 0.0]));
      } else if (m.namedGroup('cjkFinal') != null) {
        tokens.add(const _PartToken('p:4', [4.0, 0.0]));
      } else if ((m.namedGroup('brCjkPart') ??
              m.namedGroup('delimCjkPart') ??
              m.namedGroup('delimKoPart'))
          case final part?) {
        final ord = switch (part) {
          '上' || '前' || '상' => 1,
          '中' || '중' => 2,
          _ => 3,
        };
        tokens.add(_PartToken('p:$ord', [ord.toDouble(), 0.0]));
      } else if ((m.namedGroup('brRoman') ?? m.namedGroup('bareRoman'))
          case final r?) {
        final value = _romanValues[r]!;
        tokens.add(_PartToken('r:$value', [value.toDouble(), 0.0]));
      } else if ((m.namedGroup('brAlpha') ?? m.namedGroup('endAlpha'))
          case final a?) {
        if (_romanValues.containsKey(a)) {
          final value = _romanValues[a]!;
          tokens.add(_PartToken('r:$value', [value.toDouble(), 0.0]));
        } else {
          final value = a.codeUnitAt(0) - 0x60;
          tokens.add(_PartToken('a:$value', [value.toDouble(), 0.0]));
        }
      }
    }
    return tokens;
  }

  /// Normalises full-width ASCII digits/letters/punctuation, ideographic
  /// spaces, enclosed/circled numbers, Unicode Roman numerals, and explicit
  /// kanji chapter/part ordinals into ASCII equivalents.
  static String _normalizeUnicode(String input) {
    final buf = StringBuffer();
    for (final code in input.runes) {
      if (code >= 0xFF10 && code <= 0xFF19) {
        buf.writeCharCode(code - 0xFF10 + 0x30);
      } else if (code >= 0xFF21 && code <= 0xFF3A) {
        buf.writeCharCode(code - 0xFF21 + 0x61);
      } else if (code >= 0xFF41 && code <= 0xFF5A) {
        buf.writeCharCode(code - 0xFF41 + 0x61);
      } else if (code == 0xFF0E) {
        buf.write('.');
      } else if (code == 0xFF0C) {
        buf.write(',');
      } else if (code == 0xFF0D || code == 0x2212) {
        buf.write('-');
      } else if (code == 0x3000) {
        buf.write(' ');
      } else if (code == 0x24EA || code == 0x24FF) {
        buf.write(' 0 ');
      } else if (code >= 0x2460 && code <= 0x2473) {
        buf.write(' ${code - 0x2460 + 1} ');
      } else if (code >= 0x3251 && code <= 0x325F) {
        buf.write(' ${code - 0x3251 + 21} ');
      } else if (code >= 0x32B1 && code <= 0x32BF) {
        buf.write(' ${code - 0x32B1 + 36} ');
      } else if (code >= 0x2474 && code <= 0x2487) {
        buf.write(' ${code - 0x2474 + 1} ');
      } else if (code >= 0x2488 && code <= 0x249B) {
        buf.write(' ${code - 0x2488 + 1} ');
      } else if (code >= 0x2776 && code <= 0x277F) {
        buf.write(' ${code - 0x2776 + 1} ');
      } else if (code >= 0x24EB && code <= 0x24F4) {
        buf.write(' ${code - 0x24EB + 11} ');
      } else if (code >= 0x24F5 && code <= 0x24FE) {
        buf.write(' ${code - 0x24F5 + 1} ');
      } else if (code >= 0x2780 && code <= 0x2789) {
        buf.write(' ${code - 0x2780 + 1} ');
      } else if (code >= 0x278A && code <= 0x2793) {
        buf.write(' ${code - 0x278A + 1} ');
      } else if (code >= 0x3280 && code <= 0x3289) {
        buf.write(' ${code - 0x3280 + 1} ');
      } else if (code >= 0x3220 && code <= 0x3229) {
        buf.write(' ${code - 0x3220 + 1} ');
      } else if (code >= 0x2160 && code <= 0x216B) {
        buf.write(' ${code - 0x2160 + 1} ');
      } else if (code >= 0x2170 && code <= 0x217B) {
        buf.write(' ${code - 0x2170 + 1} ');
      } else {
        buf.writeCharCode(code);
      }
    }
    var result = buf.toString();
    result = result.replaceAllMapped(_kanjiOrdinalUnit, (m) {
      final n = _parseKanjiNumber(m.group(1)!);
      return n == null ? m.group(0)! : '第$n';
    });
    result = result.replaceAllMapped(_kanjiPartPrefix, (m) {
      final n = _parseKanjiNumber(m.group(2)!);
      return n == null ? m.group(0)! : '${m.group(1)!} $n ';
    });
    result = result.replaceAllMapped(_kanjiBracketed, (m) {
      final n = _parseKanjiNumber(m.group(1)!);
      return n == null ? m.group(0)! : ' $n ';
    });
    return result;
  }

  static int? _parseKanjiNumber(String raw) {
    if (raw.isEmpty) return null;
    if (raw.length == 1) return _kanjiDigits[raw];
    var total = 0;
    var current = 0;
    for (var i = 0; i < raw.length; i++) {
      final val = _kanjiDigits[raw[i]];
      if (val == null) return null;
      if (val == 10) {
        total += (current == 0 ? 1 : current) * 10;
        current = 0;
      } else if (current > 0) {
        return null;
      } else {
        current = val;
      }
    }
    return total + current;
  }

  // Normalised as for the episode, so "12,5" is the number 12.5 here too.
  String _normalised(String mangaTitle, String chapterName) {
    final normTitle = _normalizeUnicode(mangaTitle).toLowerCase();
    final normChapter = _normalizeUnicode(chapterName).toLowerCase();
    final withoutTitle = normTitle.isEmpty
        ? normChapter
        : normChapter.replaceAll(normTitle, '');
    return withoutTitle.replaceAll(',', '.').replaceAll('-', '.');
  }

  /// Raw (season, episode) pair, unbucketed — season is 0 if none matched.
  /// Episode keeps its fractional part (e.g. 12.5) so callers needing exact
  /// chapter identity (dedup, stable sort of split chapters) don't collide
  /// at the same truncated integer. Episode is null when the name has no
  /// detectable number at all (e.g. "Special", "Prologue") — distinct from
  /// a genuine chapter 0, so callers can avoid treating every such chapter
  /// as a duplicate of every other one.
  (int, double?) rawSeasonAndNumber(String mangaTitle, String chapterName) {
    final name = _normalised(
      mangaTitle,
      chapterName,
    ).trim().replaceAll(_unwantedWhiteSpace, '');

    final season =
        int.tryParse(_seasonKeyword.firstMatch(name)?.group(1) ?? '') ?? 0;

    final epMatch = _episodeKeyword.firstMatch(name);
    if (epMatch != null) {
      return (season, double.parse(epMatch.group(1)!));
    }

    final stripped = name.replaceAll(_unwanted, '');
    final ep = _extractNumber(stripped);
    if (ep == null && _loggedUnrecognized.add('$mangaTitle|$chapterName')) {
      AppLogger.log(
        'ChapterRecognition: no number detected in "$chapterName" (manga: "$mangaTitle")',
        logLevel: LogLevel.warning,
      );
    }
    return (season, ep);
  }

  // Combines season + episode into a sortable number.
  double _withSeason(int season, double ep) =>
      season > 0 ? season * 100000 + ep : ep;

  double? _extractNumber(String name) {
    final chMatch = _chNotation.firstMatch(name);
    if (chMatch != null) return _fromMatch(chMatch);

    final numMatch = _bareNumber.firstMatch(name);
    if (numMatch != null) return _fromMatch(numMatch);

    return null;
  }

  double _fromMatch(Match match) {
    final base = double.parse(match.group(1)!);
    return base + _decimalAddition(match.group(2), match.group(3));
  }

  double _decimalAddition(String? decimal, String? alpha) {
    if (decimal != null && decimal.isNotEmpty) return double.parse(decimal);
    if (alpha != null && alpha.isNotEmpty) {
      if (alpha.contains("extra")) {
        return 0.99;
      }
      if (alpha.contains("omake")) {
        return 0.98;
      }
      if (alpha.contains("special")) {
        return 0.97;
      }
      final trimmedAlpha = alpha.replaceFirst('.', '');
      if (trimmedAlpha.length == 1) {
        return _parseAlphaPostFix(trimmedAlpha[0]);
      }
    }

    return 0.0;
  }

  double _parseAlphaPostFix(String alpha) {
    final number = alpha.codeUnitAt(0) - ('a'.codeUnitAt(0) - 1);
    if (number >= 10) return 0.0;
    return number / 10.0;
  }
}

class _PartToken {
  const _PartToken(this.key, this.sortKeys);

  final String key;
  final List<double> sortKeys;
}

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart' as aidoku;
import 'package:mangayomi/eval/interface.dart';
import 'package:mangayomi/eval/model/filter.dart' as m_filter;
import 'package:mangayomi/eval/model/m_chapter.dart';
import 'package:mangayomi/eval/model/m_manga.dart';
import 'package:mangayomi/eval/model/m_pages.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/models/video.dart';
import 'package:mangayomi/repositories/source_preference_repository.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/src/rust/api/aidoku_wasm.dart' as rust;

class AidokuExtensionService implements ExtensionService {
  @override
  late Source source;

  aidoku.Source? _aidokuSource;
  List<aidoku.Filter>? _cachedFilters;
  bool _isInitialized = false;

  AidokuExtensionService(this.source);

  /// Where this row keeps its Aidoku settings. Every language of a package
  /// is a row of its own with the same package id, so the id alone would
  /// give the French row the languages the English one set first.
  static String settingsNamespaceFor(Source source) => 'mangayomi.${source.id}';

  /// The client the engine's requests go through; a test gives its own.
  @visibleForTesting
  http.Client createHttpClient() {
    try {
      return MClient.init(source: source.toMSource());
    } catch (_) {
      return http.Client();
    }
  }

  /// Answers one request of the engine, as the engine itself would ask.
  @visibleForTesting
  Future<rust.AidokuNetResponse> handleRequest(rust.AidokuNetRequest req) =>
      _handleRustHttpRequest(req);

  /// The engine for [wasmBytes]; a test gives a fake one.
  @visibleForTesting
  Future<aidoku.AidokuRunner> createRunner(
    Uint8List wasmBytes,
    String sourceKey,
  ) => _runnerFactory(wasmBytes, sourceKey);

  Future<rust.AidokuNetResponse> _handleRustHttpRequest(
    rust.AidokuNetRequest req,
  ) async {
    try {
      aidoku.AidokuLogger.log(
        'AidokuService:HTTP',
        'Request: ${req.method} ${req.url} (headers: ${req.headers.length}, body: ${req.body?.length})',
      );
      final client = createHttpClient();
      final uri = Uri.parse(req.url);
      final request = http.Request(req.method.toUpperCase(), uri);
      for (final (k, v) in req.headers) {
        request.headers[k] = v;
      }
      if (req.body != null && req.body!.isNotEmpty) {
        request.bodyBytes = req.body!;
      }
      final timeout = req.timeoutMs > BigInt.zero
          ? Duration(milliseconds: req.timeoutMs.toInt())
          : const Duration(seconds: 60);
      // The body is inside the timeout too: send() completes once the
      // headers are in, and a server that stalls mid-body held the engine's
      // call, and the screen waiting on it, for good.
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      aidoku.AidokuLogger.log(
        'AidokuService:HTTP',
        'Response: ${response.statusCode} (${response.bodyBytes.length} bytes) for ${req.url}',
      );
      final headers = response.headers.entries
          .map((e) => (e.key, e.value))
          .toList();
      return rust.AidokuNetResponse(
        statusCode: response.statusCode,
        headers: headers,
        body: response.bodyBytes,
        error: null,
      );
    } catch (e, st) {
      aidoku.AidokuLogger.error(
        'AidokuService:HTTP',
        'Error fetching ${req.url}: $e',
        e,
        st,
      );
      return rust.AidokuNetResponse(
        statusCode: 0,
        headers: const [],
        body: Uint8List(0),
        error: e.toString(),
      );
    }
  }

  Future<aidoku.AidokuRunner> _runnerFactory(
    Uint8List wasmBytes,
    String sourceKey,
  ) async {
    return await aidoku.AidokuRustRunner.create(
      bytes: wasmBytes,
      sourceKey: sourceKey,
      requestHandler: _handleRustHttpRequest,
    );
  }

  Future<aidoku.Source> _ensureInitialized() async {
    if (_isInitialized && _aidokuSource != null) {
      return _aidokuSource!;
    }

    final namespace = settingsNamespaceFor(source);
    final code = source.sourceCode ?? '';
    if (code.isNotEmpty) {
      // Check if sourceCode is a file path
      final file = File(code);
      if (file.existsSync()) {
        _aidokuSource = await aidoku.Source.loadFromAix(
          file,
          runnerFactory: createRunner,
          defaultLanguage: source.lang,
          settingsNamespace: namespace,
        );
      } else {
        // Assume base64 encoded .aix archive bytes. Only a failed decode
        // means it is not: an error past that is the engine's own reason,
        // and retrying it as a path replaced it with "file name too long"
        // carrying the whole package.
        Uint8List? bytes;
        try {
          bytes = base64Decode(code);
        } on FormatException {
          bytes = null;
        }
        if (bytes != null) {
          _aidokuSource = await aidoku.Source.loadFromAixBytes(
            bytes,
            runnerFactory: createRunner,
            defaultLanguage: source.lang,
            settingsNamespace: namespace,
          );
        }
      }
    } else if (source.sourceCodeUrl != null &&
        source.sourceCodeUrl!.isNotEmpty) {
      final file = File(source.sourceCodeUrl!);
      if (file.existsSync()) {
        _aidokuSource = await aidoku.Source.loadFromAix(
          file,
          runnerFactory: createRunner,
          defaultLanguage: source.lang,
          settingsNamespace: namespace,
        );
      }
    }

    if (_aidokuSource == null) {
      throw StateError(
        'Failed to initialize Aidoku source "${source.name}": No valid .aix binary payload found.',
      );
    }

    _isInitialized = true;

    // What each saved key is, so its value goes back in the type the
    // source reads.
    final settingsByKey = <String, aidoku.SettingValue>{};
    void collect(List<aidoku.Setting> settings) {
      for (final s in settings) {
        final v = s.value;
        if (v is aidoku.GroupSetting) {
          collect(v.items);
        } else if (v is aidoku.PageSetting) {
          collect(v.items);
        } else if (s.key.isNotEmpty) {
          settingsByKey[s.key] = v;
        }
      }
    }

    collect(_aidokuSource!.staticSettings);

    // Restore any user-saved preferences from database into SettingsStore and Rust engine
    try {
      final savedPrefs = sourcePreferenceRepository.getAllForSource(source.id);
      for (final pref in savedPrefs) {
        if (pref.key == null || pref.key!.isEmpty) continue;
        final key = pref.key!;
        final setting = settingsByKey[key];
        dynamic val;
        if (pref.listPreference != null) {
          final p = pref.listPreference!;
          // A segment's value is its index. Rows saved before carry the
          // indices as strings, and '1' read as an i32 is -1.
          val = setting is aidoku.SegmentSetting
              ? p.valueIndex
              : (p.entryValues != null &&
                    p.valueIndex != null &&
                    p.valueIndex! < p.entryValues!.length)
              ? p.entryValues![p.valueIndex!]
              : p.valueIndex;
        } else if (pref.checkBoxPreference != null) {
          val = pref.checkBoxPreference!.value;
        } else if (pref.switchPreferenceCompat != null) {
          val = pref.switchPreferenceCompat!.value;
        } else if (pref.multiSelectListPreference != null) {
          val = pref.multiSelectListPreference!.values;
        } else if (pref.editTextPreference != null) {
          val = pref.editTextPreference!.value;
          // An optional text left empty is unset for the source, which then
          // takes its own fallback, as in Aidoku; '' would replace it.
          if (val == '' &&
              setting is aidoku.TextSetting &&
              setting.defaultValue == null) {
            aidoku.SettingsStore.shared.setValue('$namespace.$key', null);
            continue;
          }
        }
        if (val != null) {
          aidoku.SettingsStore.shared.setValue('$namespace.$key', val);
        }
      }
    } catch (_) {}
    // The engine gets these on other threads, in no set order: wait for
    // them before its first call, which may read them.
    await aidoku.SettingsStore.shared.flush();

    return _aidokuSource!;
  }

  /// Asked only where filters are used: dynamic ones run the source, which
  /// usually means a request, and every listing, detail and page list
  /// paid for it first.
  Future<void> _loadFilters(aidoku.Source s) async {
    if (_cachedFilters != null) return;
    try {
      _cachedFilters = await s.getSearchFilters();
    } catch (_) {}
  }

  Future<m_filter.FilterList> fetchFilterList() async {
    await _loadFilters(await _ensureInitialized());
    return getFilterList();
  }

  @override
  String get sourceBaseUrl =>
      _aidokuSource?.urls.firstOrNull ?? source.baseUrl ?? '';

  @override
  bool get supportsLatest => _aidokuSource?.features.providesListings ?? true;

  @override
  void dispose() {
    _aidokuSource?.dispose();
    _aidokuSource = null;
    _cachedFilters = null;
    _isInitialized = false;
  }

  @override
  Map<String, String> getHeaders() {
    final headers = <String, String>{};

    // Saved at install from this very method: what is worked out below is
    // newer, the user's choice of address included, and goes over it.
    if (source.headers != null && source.headers!.isNotEmpty) {
      try {
        final decoded = jsonDecode(source.headers!);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k != null && v != null) {
              headers[k.toString()] = v.toString();
            }
          });
        }
      } catch (_) {}
    }

    final activeUrl = _chosenBaseUrl();
    final baseUrl = (activeUrl != null && activeUrl.isNotEmpty)
        ? activeUrl
        : (sourceBaseUrl.isNotEmpty ? sourceBaseUrl : (source.baseUrl ?? ''));

    if (baseUrl.isNotEmpty) {
      headers['Referer'] = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
      try {
        final uri = Uri.parse(baseUrl);
        if (uri.hasScheme && uri.hasAuthority) {
          headers['Origin'] = '${uri.scheme}://${uri.host}';
        }
      } catch (_) {}
    }

    headers['User-Agent'] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
    headers['Accept'] =
        'image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8';

    return headers;
  }

  /// This source's own choice of address, if it made one. Never the bare
  /// 'url' key: every Aidoku source with a mirror setting writes that one,
  /// so it holds whichever source ran last.
  String? _chosenBaseUrl() {
    if (_aidokuSource != null) {
      return aidoku.SettingsStore.shared
          .object('${settingsNamespaceFor(source)}.url')
          ?.toString();
    }
    // Before the engine runs its saved values are not restored yet, but the
    // source's saved row is its own.
    if (source.id == null) return null;
    final pref = sourcePreferenceRepository.findByKey(source.id, 'url');
    final list = pref?.listPreference;
    if (list != null) {
      final values = list.entryValues;
      final index = list.valueIndex;
      return (values != null &&
              index != null &&
              index >= 0 &&
              index < values.length)
          ? values[index]
          : null;
    }
    return pref?.editTextPreference?.value;
  }

  @override
  Future<MPages> getPopular(int page) async {
    final s = await _ensureInitialized();
    final listings = await s.getListings();
    if (s.features.providesListings && listings.isNotEmpty) {
      final popularListing = listings.firstWhere(
        (l) =>
            l.id == 'popular' ||
            l.name.toLowerCase().contains('popular') ||
            l.name.toLowerCase().contains('trending'),
        orElse: () => listings.first,
      );
      final res = await s.getMangaList(popularListing, page);
      return _mapMangaPageResult(res);
    } else {
      final res = await s.getSearchMangaList(null, page, []);
      return _mapMangaPageResult(res);
    }
  }

  @override
  Future<MPages> getLatestUpdates(int page) async {
    final s = await _ensureInitialized();
    final listings = await s.getListings();
    if (s.features.providesListings && listings.isNotEmpty) {
      final latestListing = listings.firstWhere(
        (l) =>
            l.id == 'latest' ||
            l.name.toLowerCase().contains('latest') ||
            l.name.toLowerCase().contains('update'),
        orElse: () => listings.last,
      );
      final res = await s.getMangaList(latestListing, page);
      return _mapMangaPageResult(res);
    } else {
      final res = await s.getSearchMangaList(null, page, []);
      return _mapMangaPageResult(res);
    }
  }

  @override
  Future<MPages> search(String query, int page, List<dynamic> filters) async {
    final s = await _ensureInitialized();
    if (filters.isNotEmpty) await _loadFilters(s);
    final filterValues = _mapMangayomiFiltersToAidoku(filters);
    final res = await s.getSearchMangaList(query, page, filterValues);
    return _mapMangaPageResult(res);
  }

  @override
  Future<MManga> getDetail(String url) async {
    final s = await _ensureInitialized();
    final manga = aidoku.Manga(
      key: _extractMangaKey(url),
      title: '',
      url: _extractMangaUrl(url),
    );

    final updated = await s.getMangaUpdate(
      manga,
      needsDetails: true,
      needsChapters: true,
    );

    return _mapMangaToMManga(updated, url);
  }

  @override
  Future<List<PageUrl>> getPageList(String url) async {
    final s = await _ensureInitialized();
    final manga = aidoku.Manga(
      key: _extractMangaKey(url),
      title: '',
      url: _extractMangaUrl(url),
    );
    final chapter = aidoku.Chapter(
      key: _extractChapterKey(url),
      url: _extractChapterUrl(url),
    );

    final pages = await s.getPageList(manga, chapter);
    final defaultHeaders = getHeaders();

    final pageUrls = await Future.wait(
      pages.map((p) async {
        final content = p.content;
        if (content is aidoku.PageContentUrl) {
          String finalUrl = content.url;
          final pageHeaders = Map<String, String>.from(defaultHeaders);
          if (content.context != null) {
            pageHeaders.addAll(content.context!);
          }
          if (s.features.providesImageRequests) {
            try {
              final imgReq = await s.getImageRequest(
                content.url,
                context: content.context,
              );
              if (imgReq != null) {
                if (imgReq.url.isNotEmpty) finalUrl = imgReq.url;
                pageHeaders.addAll(imgReq.headers);
              }
            } catch (_) {}
          }
          return PageUrl(finalUrl, headers: pageHeaders);
        }
        return null;
      }),
    );

    return pageUrls.whereType<PageUrl>().toList();
  }

  @override
  Future<List<Video>> getVideoList(String url) async {
    return [];
  }

  @override
  Future<String> getHtmlContent(String name, String url) async {
    final s = await _ensureInitialized();
    final manga = aidoku.Manga(
      key: _extractMangaKey(url),
      title: '',
      url: _extractMangaUrl(url),
    );
    final chapter = aidoku.Chapter(
      key: _extractChapterKey(url),
      title: name,
      url: _extractChapterUrl(url),
    );

    final pages = await s.getPageList(manga, chapter);
    final buffer = StringBuffer();

    for (final p in pages) {
      final content = p.content;
      if (content is aidoku.PageContentText) {
        final text = content.text;
        if (text.contains('<p>') ||
            text.contains('<div>') ||
            text.contains('<article>')) {
          buffer.writeln(text);
        } else {
          final lines = text.split('\n');
          for (final line in lines) {
            final trimmed = line.trim();
            if (trimmed.isNotEmpty) {
              buffer.writeln('<p>$trimmed</p>');
            }
          }
        }
      }
    }

    return buffer.toString();
  }

  @override
  Future<String> cleanHtmlContent(String html) async {
    return html;
  }

  @override
  m_filter.FilterList getFilterList() {
    List<aidoku.Filter> filters =
        _cachedFilters ?? _aidokuSource?.getSearchFiltersSync() ?? [];
    if (filters.isEmpty) {
      final code = source.sourceCode ?? '';
      if (code.isNotEmpty) {
        try {
          List<int>? bytes;
          final file = File(code);
          if (file.existsSync()) {
            bytes = file.readAsBytesSync();
          } else {
            bytes = base64Decode(code);
          }
          final archive = ZipDecoder().decodeBytes(bytes);
          for (final f in archive.files) {
            if (f.name == 'filters.json' || f.name.endsWith('/filters.json')) {
              final content = utf8.decode(f.content as List<int>);
              final parsed = jsonDecode(content);
              if (parsed is List) {
                filters = parsed
                    .map(
                      (e) => aidoku.Filter.fromJson(e as Map<String, dynamic>),
                    )
                    .toList();
                _cachedFilters = filters;
                break;
              }
            }
          }
        } catch (_) {}
      }
    }
    if (filters.isEmpty &&
        source.filterList != null &&
        source.filterList!.isNotEmpty) {
      try {
        return m_filter.FilterList.fromJson(jsonDecode(source.filterList!));
      } catch (_) {}
    }
    final list = <dynamic>[];

    for (final f in filters) {
      final config = f.config;
      final filterId = f.id;
      final filterTitle = f.title?.isNotEmpty == true ? f.title! : filterId;

      if (config is aidoku.FilterTypeSelect) {
        final options = config.filter.options;
        final ids = config.filter.ids;
        final defVal = config.filter.defaultValue;
        int defIndex = 0;
        if (defVal != null) {
          if (ids != null && ids.contains(defVal)) {
            defIndex = ids.indexOf(defVal);
          } else if (options.contains(defVal)) {
            defIndex = options.indexOf(defVal);
          } else if (int.tryParse(defVal) != null) {
            defIndex = int.parse(defVal);
          }
        }
        final optionItems = <m_filter.SelectFilterOption>[];
        for (int i = 0; i < options.length; i++) {
          final optName = options[i];
          final optVal = (ids != null && i < ids.length) ? ids[i] : optName;
          optionItems.add(
            m_filter.SelectFilterOption(optName, optVal, 'SelectOption'),
          );
        }
        list.add(
          m_filter.SelectFilter(
            filterId,
            filterTitle,
            defIndex.clamp(
              0,
              optionItems.isNotEmpty ? optionItems.length - 1 : 0,
            ),
            optionItems,
            'SelectFilter',
          ),
        );
      } else if (config is aidoku.FilterTypeMultiSelect) {
        final options = config.filter.options;
        final ids = config.filter.ids;
        final defaultIncluded = config.filter.defaultIncluded ?? [];
        final defaultExcluded = config.filter.defaultExcluded ?? [];
        final canExclude = config.filter.canExclude;

        final groupItems = <dynamic>[];
        for (int i = 0; i < options.length; i++) {
          final optName = options[i];
          final optVal = (ids != null && i < ids.length) ? ids[i] : optName;
          if (canExclude) {
            int state = 0;
            if (defaultIncluded.contains(optVal) ||
                defaultIncluded.contains(optName)) {
              state = 1;
            } else if (defaultExcluded.contains(optVal) ||
                defaultExcluded.contains(optName)) {
              state = 2;
            }
            groupItems.add(
              m_filter.TriStateFilter(
                filterId,
                optName,
                optVal,
                'TriState',
                state: state,
              ),
            );
          } else {
            final isChecked =
                defaultIncluded.contains(optVal) ||
                defaultIncluded.contains(optName);
            groupItems.add(
              m_filter.CheckBoxFilter(
                filterId,
                optName,
                optVal,
                'CheckBox',
                state: isChecked,
              ),
            );
          }
        }
        list.add(
          m_filter.GroupFilter(
            filterId,
            filterTitle,
            groupItems,
            'GroupFilter',
          ),
        );
      } else if (config is aidoku.FilterTypeCheck) {
        final canExclude = config.canExclude;
        // The box's own label; the title is the heading it sits under and
        // only stands in for a missing name, as in Aidoku. The id stays the
        // type, which is what the search sends.
        final checkName = config.name?.isNotEmpty == true
            ? config.name!
            : filterTitle;
        if (canExclude) {
          list.add(
            m_filter.TriStateFilter(
              filterId,
              checkName,
              filterId,
              'TriState',
              state: config.defaultValue == true ? 1 : 0,
            ),
          );
        } else {
          list.add(
            m_filter.CheckBoxFilter(
              filterId,
              checkName,
              filterId,
              'CheckBoxFilter',
              state: config.defaultValue ?? false,
            ),
          );
        }
      } else if (config is aidoku.FilterTypeSort) {
        final options = config.options;
        final optionItems = options
            .map((opt) => m_filter.SelectFilterOption(opt, opt, 'SelectOption'))
            .toList();
        list.add(
          m_filter.SortFilter(
            filterId,
            filterTitle,
            m_filter.SortState(
              config.defaultValue?.index ?? 0,
              config.defaultValue?.ascending ?? false,
              'SortState',
            ),
            optionItems,
            'SortFilter',
          ),
        );
      } else if (config is aidoku.FilterTypeText) {
        list.add(
          m_filter.TextFilter(filterId, filterTitle, 'TextFilter', state: ''),
        );
      } else if (config is aidoku.FilterTypeNote) {
        list.add(
          m_filter.HeaderFilter(config.text, 'HeaderFilter', type: filterId),
        );
      }
    }

    return m_filter.FilterList(list);
  }

  @override
  List<SourcePreference> getSourcePreferences() {
    var s = _aidokuSource;
    List<aidoku.Setting> settings = s?.getSettingsSync() ?? [];
    final namespace = settingsNamespaceFor(source);

    if (settings.isEmpty) {
      final code = source.sourceCode ?? '';
      if (code.isNotEmpty) {
        try {
          List<int>? bytes;
          final file = File(code);
          if (file.existsSync()) {
            bytes = file.readAsBytesSync();
          } else {
            bytes = base64Decode(code);
          }
          final archive = ZipDecoder().decodeBytes(bytes);
          ArchiveFile? findFile(String name) {
            for (final f in archive.files) {
              if (f.name == name || f.name.endsWith('/$name')) return f;
            }
            return null;
          }

          aidoku.SourceInfo? sourceInfo;
          List<aidoku.Setting> staticSettings = [];
          final sourceJsonFile = findFile('source.json');
          if (sourceJsonFile != null) {
            final content = utf8.decode(sourceJsonFile.content as List<int>);
            sourceInfo = aidoku.SourceInfo.fromJson(
              jsonDecode(content) as Map<String, dynamic>,
            );
          }
          final settingsFile = findFile('settings.json');
          if (settingsFile != null) {
            final content = utf8.decode(settingsFile.content as List<int>);
            final parsed = jsonDecode(content);
            if (parsed is List) {
              staticSettings = parsed
                  .map(
                    (e) => aidoku.Setting.fromJson(e as Map<String, dynamic>),
                  )
                  .toList();
            }
          }
          if (sourceInfo != null) {
            final allUrls = <String>[];
            if (sourceInfo.info.url != null) allUrls.add(sourceInfo.info.url!);
            if (sourceInfo.info.urls != null) {
              allUrls.addAll(sourceInfo.info.urls!);
            }
            settings = aidoku.Source.initSettings(
              sourceInfo.config,
              sourceInfo.info.languages,
              allUrls,
              staticSettings,
              sourceInfo.info.id,
              defaultLanguage: source.lang,
              settingsNamespace: namespace,
            );
          }
        } catch (_) {}
      }
    }

    if (settings.isEmpty) {
      return [];
    }

    final preferences = <SourcePreference>[];

    void processSetting(aidoku.Setting setting, {String? groupTitle}) {
      final key = setting.key;
      final title = setting.title.isNotEmpty ? setting.title : key;
      final val = setting.value;

      if (val is aidoku.GroupSetting) {
        for (final item in val.items) {
          processSetting(
            item,
            groupTitle: setting.title.isNotEmpty ? setting.title : groupTitle,
          );
        }
        return;
      }

      if (val is aidoku.PageSetting) {
        for (final item in val.items) {
          processSetting(
            item,
            groupTitle: setting.title.isNotEmpty ? setting.title : groupTitle,
          );
        }
        return;
      }

      if (key.isEmpty) return;

      final currentVal = aidoku.SettingsStore.shared.object('$namespace.$key');

      if (val is aidoku.ToggleSetting) {
        final bool isChecked = currentVal is bool
            ? currentVal
            : (currentVal?.toString().toLowerCase() == 'true' ||
                  val.defaultValue);
        preferences.add(
          SourcePreference(
            key: key,
            sourceId: source.id,
            switchPreferenceCompat: SwitchPreferenceCompat(
              title: title,
              summary: val.subtitle ?? groupTitle,
              value: isChecked,
            ),
          ),
        );
      } else if (val is aidoku.SelectSetting) {
        final entries = val.titles ?? val.values;
        final entryValues = val.values;
        final selectedVal =
            currentVal?.toString() ??
            val.defaultValue ??
            (entryValues.isNotEmpty ? entryValues.first : '');
        var idx = entryValues.indexOf(selectedVal);
        if (idx < 0) idx = 0;
        preferences.add(
          SourcePreference(
            key: key,
            sourceId: source.id,
            listPreference: ListPreference(
              title: title,
              summary: groupTitle,
              entries: entries,
              entryValues: entryValues,
              valueIndex: idx,
            ),
          ),
        );
      } else if (val is aidoku.MultiSelectSetting) {
        final entries = val.titles ?? val.values;
        final entryValues = val.values;
        List<String> selectedValues;
        if (currentVal is List) {
          selectedValues = currentVal.map((e) => e.toString()).toList();
        } else if (currentVal is String && currentVal.isNotEmpty) {
          selectedValues = currentVal
              .replaceAll('[', '')
              .replaceAll(']', '')
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        } else {
          // Nothing stored and no default is nothing chosen, as in Aidoku.
          // Every option was shown ticked, and opening the settings saved
          // that for the source to apply.
          selectedValues = val.defaultValue ?? <String>[];
        }
        preferences.add(
          SourcePreference(
            key: key,
            sourceId: source.id,
            multiSelectListPreference: MultiSelectListPreference(
              title: title,
              summary: groupTitle,
              entries: entries,
              entryValues: entryValues,
              values: selectedValues,
            ),
          ),
        );
      } else if (val is aidoku.SegmentSetting) {
        final entries = val.options;
        // No entry values: the value saved and sent is then valueIndex, an
        // int as the source reads it. As strings, '1' read as an i32 is -1.
        final entryValues = <String>[];
        final selectedIdx = currentVal is int
            ? currentVal
            : (int.tryParse(currentVal?.toString() ?? '') ??
                  val.defaultValue ??
                  0);
        preferences.add(
          SourcePreference(
            key: key,
            sourceId: source.id,
            listPreference: ListPreference(
              title: title,
              summary: groupTitle,
              entries: entries,
              entryValues: entryValues,
              valueIndex: selectedIdx.clamp(
                0,
                entries.isNotEmpty ? entries.length - 1 : 0,
              ),
            ),
          ),
        );
      } else if (val is aidoku.TextSetting) {
        final textVal = currentVal?.toString() ?? val.defaultValue ?? '';
        preferences.add(
          SourcePreference(
            key: key,
            sourceId: source.id,
            editTextPreference: EditTextPreference(
              title: title,
              summary: val.placeholder ?? groupTitle,
              value: textVal,
              dialogTitle: title,
            ),
          ),
        );
      } else if (val is aidoku.EditableListSetting) {
        List<String> currentList;
        if (currentVal is List) {
          currentList = currentVal.map((e) => e.toString()).toList();
        } else if (currentVal is String && currentVal.isNotEmpty) {
          currentList = currentVal
              .replaceAll('[', '')
              .replaceAll(']', '')
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList();
        } else {
          currentList = val.defaultValue ?? [];
        }
        preferences.add(
          SourcePreference(
            key: key,
            sourceId: source.id,
            multiSelectListPreference: MultiSelectListPreference(
              title: title,
              summary: val.placeholder ?? groupTitle,
              entries: currentList,
              entryValues: currentList,
              values: currentList,
            ),
          ),
        );
      }
    }

    for (final setting in settings) {
      processSetting(setting);
    }

    return preferences;
  }

  // --- Private Mapping Helpers ---

  MPages _mapMangaPageResult(aidoku.MangaPageResult res) {
    final list = res.entries.map((m) {
      return MManga(
        name: m.title,
        link: '${m.url ?? ''}|${m.key}',
        imageUrl: m.cover,
        author: m.authors?.join(', '),
        artist: m.artists?.join(', '),
        description: m.description,
        genre: m.tags,
        status: _mapStatus(m.status),
      );
    }).toList();

    return MPages(list: list, hasNextPage: res.hasNextPage);
  }

  MManga _mapMangaToMManga(aidoku.Manga m, String fallbackUrl) {
    final mangaKey = m.key.isNotEmpty ? m.key : _extractMangaKey(fallbackUrl);
    final mangaUrl = m.url ?? _extractMangaUrl(fallbackUrl) ?? '';

    final chapters = m.chapters?.map((c) {
      return MChapter(
        name: aidokuChapterName(c),
        url: '${c.url ?? ''}|${c.key}|$mangaKey|$mangaUrl',
        dateUpload: c.dateUploaded != null
            ? '${c.dateUploaded!.millisecondsSinceEpoch}'
            : null,
        scanlator: c.scanlators?.join(', '),
        thumbnailUrl: c.thumbnail,
      );
    }).toList();

    return MManga(
      name: m.title,
      link: '$mangaUrl|$mangaKey',
      imageUrl: m.cover,
      author: m.authors?.join(', '),
      artist: m.artists?.join(', '),
      description: m.description,
      genre: m.tags,
      status: _mapStatus(m.status),
      chapters: chapters,
    );
  }

  Status _mapStatus(aidoku.PublishingStatus status) {
    return switch (status) {
      aidoku.PublishingStatus.ongoing => Status.ongoing,
      aidoku.PublishingStatus.completed => Status.completed,
      aidoku.PublishingStatus.hiatus => Status.onHiatus,
      aidoku.PublishingStatus.cancelled => Status.canceled,
      _ => Status.unknown,
    };
  }

  String _resolveFilterId(dynamic f) {
    final type = f.type as String?;
    final name = (f.name as String?) ?? '';
    const ignoredTypes = {
      'TextFilter',
      'SelectFilter',
      'GroupFilter',
      'CheckBox',
      'CheckBoxFilter',
      'TriState',
      'SortFilter',
      'HeaderFilter',
      'SeparatorFilter',
      'SelectOption',
    };
    if (type != null && type.isNotEmpty && !ignoredTypes.contains(type)) {
      return type;
    }
    final cached = _cachedFilters ?? _aidokuSource?.getSearchFiltersSync();
    if (cached != null) {
      for (final cf in cached) {
        if (cf.title == name ||
            cf.id == name ||
            cf.title?.toLowerCase() == name.toLowerCase() ||
            cf.id.toLowerCase() == name.toLowerCase()) {
          return cf.id;
        }
      }
    }
    final lower = name.toLowerCase();
    if (lower == 'author/artist' || lower == 'author') return 'author';
    if (lower == 'artist') return 'artist';
    if (lower == 'sort') return 'sort';
    return lower;
  }

  List<aidoku.FilterValue> _mapMangayomiFiltersToAidoku(List<dynamic> filters) {
    final result = <aidoku.FilterValue>[];
    for (final f in filters) {
      if (f is m_filter.SelectFilter) {
        final filterId = _resolveFilterId(f);
        String val = '';
        if (f.state >= 0 && f.state < f.values.length) {
          final opt = f.values[f.state];
          if (opt is m_filter.SelectFilterOption) {
            val = opt.value;
          } else if (opt is Map) {
            val = opt['value']?.toString() ?? opt['name']?.toString() ?? '';
          } else {
            val = opt.toString();
          }
        }
        if (val.isNotEmpty) {
          result.add(aidoku.FilterValueSelect(id: filterId, value: val));
        }
      } else if (f is m_filter.GroupFilter) {
        final filterId = _resolveFilterId(f);
        final included = <String>[];
        final excluded = <String>[];
        for (final item in f.state) {
          if (item is m_filter.TriStateFilter) {
            if (item.state == 1) {
              included.add(item.value);
            } else if (item.state == 2) {
              excluded.add(item.value);
            }
          } else if (item is m_filter.CheckBoxFilter) {
            if (item.state == true) {
              included.add(item.value);
            }
          } else if (item is Map) {
            final typeName = item['type_name'];
            final state = item['state'];
            final value = item['value']?.toString() ?? '';
            if (typeName == 'TriState') {
              if (state == 1) included.add(value);
              if (state == 2) excluded.add(value);
            } else if (typeName == 'CheckBox' && state == true) {
              included.add(value);
            }
          }
        }
        if (included.isNotEmpty || excluded.isNotEmpty) {
          result.add(
            aidoku.FilterValueMultiSelect(
              id: filterId,
              included: included,
              excluded: excluded,
            ),
          );
        }
      } else if (f is m_filter.CheckBoxFilter) {
        final filterId = _resolveFilterId(f);
        result.add(
          aidoku.FilterValueCheck(id: filterId, value: f.state ? 1 : 0),
        );
      } else if (f is m_filter.TriStateFilter) {
        final filterId = _resolveFilterId(f);
        if (f.state != 0) {
          result.add(
            aidoku.FilterValueCheck(id: filterId, value: f.state == 1 ? 1 : -1),
          );
        }
      } else if (f is m_filter.SortFilter) {
        final filterId = _resolveFilterId(f);
        result.add(
          aidoku.FilterValueSort(
            aidoku.SortFilterValue(
              id: filterId,
              index: f.state.index,
              ascending: f.state.ascending,
            ),
          ),
        );
      } else if (f is m_filter.TextFilter) {
        final filterId = _resolveFilterId(f);
        if (f.state.trim().isNotEmpty) {
          result.add(
            aidoku.FilterValueText(id: filterId, value: f.state.trim()),
          );
        }
      }
    }
    return result;
  }

  String _extractMangaKey(String url) {
    if (url.contains('|')) {
      final parts = url.split('|');
      if (parts.length >= 3 && parts[2].isNotEmpty) return parts[2];
      if (parts.length >= 2 && parts[1].isNotEmpty) return parts[1];
    }
    final uri = Uri.tryParse(url);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final titleIdx = uri.pathSegments.indexOf('title');
      if (titleIdx != -1 && titleIdx + 1 < uri.pathSegments.length) {
        return uri.pathSegments[titleIdx + 1];
      }
      final mangaIdx = uri.pathSegments.indexOf('manga');
      if (mangaIdx != -1 && mangaIdx + 1 < uri.pathSegments.length) {
        return uri.pathSegments[mangaIdx + 1];
      }
      return uri.pathSegments.first;
    }
    return url;
  }

  /// Null when the link holds no address: the source was given none and
  /// gets none back. A made-up one (':///|key') was requested by sources
  /// that prefer the url, and handed back it grew by '|key' every refresh.
  String? _extractMangaUrl(String url) {
    if (url.contains('|')) {
      final parts = url.split('|');
      if (parts.length >= 4 && parts[3].startsWith('http')) return parts[3];
      if (parts.isNotEmpty && parts[0].startsWith('http')) return parts[0];
      return null;
    }
    final uri = Uri.tryParse(url);
    if (uri != null &&
        (uri.isScheme('http') || uri.isScheme('https')) &&
        uri.pathSegments.isNotEmpty) {
      return '${uri.scheme}://${uri.host}/${uri.pathSegments.first}';
    }
    return null;
  }

  String _extractChapterKey(String url) {
    if (url.contains('|')) {
      final parts = url.split('|');
      if (parts.length >= 2 && parts[1].isNotEmpty) return parts[1];
    }
    final uri = Uri.tryParse(url);
    if (uri != null && uri.pathSegments.isNotEmpty) {
      final chapterIdx = uri.pathSegments.indexOf('chapter');
      if (chapterIdx != -1 && chapterIdx + 1 < uri.pathSegments.length) {
        return uri.pathSegments[chapterIdx + 1];
      }
      final segments = uri.pathSegments
          .where((s) => s.isNotEmpty && s != 'index.html')
          .toList();
      if (segments.isNotEmpty) {
        if (segments.length > 1 && int.tryParse(segments.last) != null) {
          return segments[segments.length - 2];
        }
        return segments.last;
      }
    }
    return url;
  }

  /// Null when the link holds no address, as for [_extractMangaUrl]: the
  /// whole composite was sent as the chapter's url.
  String? _extractChapterUrl(String url) {
    if (url.contains('|')) {
      final parts = url.split('|');
      if (parts.isNotEmpty && parts[0].startsWith('http')) return parts[0];
      return null;
    }
    return url.startsWith('http') ? url : null;
  }
}

/// The name a chapter is listed, sorted, tracked and downloaded under.
///
/// Aidoku gives the title without the numbers, so they are put back in
/// front of it: alone, distinct chapters shared a name (and a download
/// folder), and an empty title gave a blank row. Numbers come from f32s,
/// where 10.1 arrives as 10.100000381469727.
@visibleForTesting
String aidokuChapterName(aidoku.Chapter c) {
  String number(double v) {
    // round() throws on NaN and infinity, and one such chapter would fail
    // the whole detail load.
    if (!v.isFinite) return v.toString();
    final rounded = (v * 1000).round() / 1000;
    return rounded == rounded.truncateToDouble()
        ? rounded.toInt().toString()
        : rounded.toString();
  }

  final title = c.title?.trim() ?? '';
  final chapter = c.chapterNumber;
  final volume = c.volumeNumber;
  if (title.isEmpty && volume == null) {
    return chapter != null ? 'Chapter ${number(chapter)}' : 'Chapter';
  }
  final prefix = [
    if (volume != null) 'Vol.${number(volume)}',
    if (chapter != null) 'Ch.${number(chapter)}',
  ].join(' ');
  if (title.isEmpty) return prefix;
  return prefix.isEmpty ? title : '$prefix - $title';
}

/// The page on the source's site for an Aidoku [link], or null when
/// [source] is not an Aidoku source.
///
/// Aidoku links are '<url>|<key>' for an entry and
/// '<url>|<key>|<mangaKey>|<mangaUrl>' for a chapter, so the usual base URL
/// plus path sent the key, percent-encoded, as part of the path. A link
/// without an address opens the site itself.
String? aidokuWebUrl(Source source, String link) {
  if (source.sourceCodeLanguage != SourceCodeLanguage.aidoku) return null;
  final parts = link.split('|');
  if (parts.first.startsWith('http')) return parts.first;
  if (parts.length >= 4 && parts[3].startsWith('http')) return parts[3];
  return source.baseUrl ?? '';
}

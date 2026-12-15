import 'dart:convert';
import 'dart:io';

import 'package:http_interceptor/http_interceptor.dart';
import 'package:mangayomi/eval/model/filter.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/repositories/settings_repository.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/eval/aidoku/service.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/settings.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/services/http/m_client.dart';
import 'package:mangayomi/services/isolate_service.dart';
import 'package:mangayomi/services/m_extension_server.dart';
import 'package:mangayomi/services/extension_store_service.dart';
import 'package:mangayomi/services/extension_update.dart';
import 'package:mangayomi/services/extension_preferences_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:mangayomi/utils/error_toast.dart';

/// The extensions [repo] lists for [itemType] that this version of the app
/// can run.
Future<List<Source>> fetchRepoSources({
  required Repo repo,
  required ItemType itemType,
}) async {
  final http = MClient.init(reqcopyWith: {'useDartHttpClient': true});
  final url = repo.jsonUrl;
  if (url == null) return [];

  if (repo.name == null ||
      repo.name!.isEmpty ||
      repo.name == '.dist' ||
      repo.name == 'dist') {
    final uri = Uri.tryParse(url);
    if (uri != null &&
        uri.host == 'raw.githubusercontent.com' &&
        uri.pathSegments.length >= 2) {
      repo.name = uri.pathSegments[1];
    }
  }

  final info = await PackageInfo.fromPlatform();

  // Try parsing with ExtensionStoreService (.pb, NetworkExtensionStore JSON,
  // Aidoku JSON, legacy min.json, LNReader, or Mangayomi JSON lists) in one
  // request so unreachable or non-200 repos are not fetched twice.
  try {
    final storeResult = await ExtensionStoreService.fetchStore(
      url,
      http,
      throwOnError: true,
    );
    if (storeResult == null) {
      throw FormatException('Not an extension list', url);
    }
    return storeResult.sources
        .where(
          (source) =>
              source.itemType == itemType &&
              (source.sourceCodeLanguage == SourceCodeLanguage.aidoku ||
                  source.sourceCodeLanguage == SourceCodeLanguage.lnreader ||
                  source.appMinVerReq == null ||
                  source.appMinVerReq!.isEmpty ||
                  compareVersions(info.version, source.appMinVerReq!) > -1),
        )
        .toList();
  } catch (e, st) {
    AppLogger.log(
      'fetchRepoSources: fetching sources failed: $e\n$st',
      logLevel: LogLevel.error,
    );
    // A repository that could not be read is not one that lists nothing:
    // an empty list would take back every update it offered.
    rethrow;
  }
}

/// Takes in what [repo] lists: an extension seen for the first time is
/// added, an uninstalled one gets its latest download URL and metadata,
/// an installed one from the same repository keeps its icon current, and
/// one it no longer lists is marked obsolete.
Future<void> recordRepoSources(
  List<Source> sourceList,
  Repo repo,
  ItemType itemType, {
  List<Repo>? configuredRepos,
}) async {
  final now = DateTime.now().millisecondsSinceEpoch;
  final toPut = <Source>[];
  for (final source in sourceList) {
    final id = source.id;
    if (id == null) continue;
    final existing = await sourceRepository.findByIdAsync(id);
    if (existing == null) {
      toPut.add(_newSourceRow(source, repo, itemType, now));
      continue;
    }
    if (existing.isAdded ?? false) {
      final nextIcon = source.iconUrl;
      if (isSameRepo(existing.repo, repo) &&
          nextIcon != null &&
          nextIcon.isNotEmpty &&
          existing.iconUrl != nextIcon) {
        existing
          ..iconUrl = nextIcon
          ..updatedAt = now;
        toPut.add(existing);
      }
      continue;
    }
    // Repositories that host APKs on rotating GitHub release tags replace
    // old download URLs with 404s. Refresh uninstalled rows so direct
    // installs use the repository's current URL and version.
    final repoGone =
        configuredRepos != null &&
        existing.repo != null &&
        !configuredRepos.any((r) => isSameRepo(r, existing.repo));
    final shouldUpdate =
        existing.repo == null ||
        isSameRepo(existing.repo, repo) ||
        (existing.isObsolete ?? false) ||
        repoGone;
    if (shouldUpdate &&
        _applyUninstalledListing(existing, source, repo, itemType, now)) {
      toPut.add(existing);
    }
  }
  if (toPut.isNotEmpty) {
    await sourceRepository.putAll(toPut);
  }
  await checkIfSourceIsObsolete(sourceList, repo, itemType);
}

/// Points extensions installed from an address [repos] no longer has at the
/// repository it moved to. Only the old address itself is believed: it names
/// its replacement ([resolveIndexUrl], by default following its index's
/// redirect), which a repository merely wearing the same name cannot do.
Future<void> followMovedRepos({
  required List<Repo> repos,
  required Map<int, List<ExtensionOffer>> offers,
  required ItemType itemType,
  Future<String?> Function(String url)? resolveIndexUrl,
}) async {
  final installed = sourceRepository.getAddedByItemType(itemType);
  final resolve = resolveIndexUrl ?? _resolveIndexUrl;
  for (final url in movedOriginCandidates(installed, repos, offers)) {
    final resolved = await resolve(url);
    if (resolved == null) continue;
    final current = repos
        .where((r) => isSameRepo(r, Repo(jsonUrl: resolved)))
        .firstOrNull;
    if (current == null) continue;
    for (final source in installed) {
      if (source.repo?.jsonUrl != url) continue;
      await sourceRepository.save(source..repo = current);
    }
  }
}

Future<String?> _resolveIndexUrl(String url) async {
  final http = MClient.init(reqcopyWith: {'useDartHttpClient': true});
  return (await ExtensionStoreService.fetchStore(url, http))?.indexUrl;
}

/// Sets each installed extension's update from what the repositories offer
/// ([offers], by extension id), as [chooseUpdate] picks it, and installs it
/// straight away under [autoUpdate] when it comes from the extension's own
/// repository. One from another repository waits for the reader.
///
/// [readRepos] are the indexes that were read: an update is only taken back
/// once the repository it came from was read and no longer has it, not
/// because that repository could not be reached this time.
Future<void> applyExtensionUpdates({
  required Map<int, List<ExtensionOffer>> offers,
  required Set<String> readRepos,
  required bool autoUpdate,
  required String androidProxyServer,
  required ItemType itemType,
}) async {
  for (final installed in sourceRepository.getAddedByItemType(itemType)) {
    if (installed.isLocal ?? false) continue;
    var attemptedInstall = false;
    if (isCorruptedPackageCode(installed)) {
      final repair = chooseRepairOffer(
        installed,
        offers[installed.id] ?? const [],
      );
      if (repair != null) {
        final foreignRepair =
            installed.repo != null && !isSameRepo(repair.repo, installed.repo);
        if (!foreignRepair) {
          attemptedInstall = true;
          try {
            await updateSource(
              repair.listing,
              androidProxyServer,
              repair.repo,
              itemType,
            );
            continue;
          } catch (error, stackTrace) {
            recordError(
              error,
              stack: stackTrace,
              source: 'fetch_sources_list',
              detail: _describeSource(installed),
            );
          }
        }
      }
    }
    final offer = chooseUpdate(installed, offers[installed.id] ?? const []);
    if (offer == null) {
      final from = (installed.updateRepo ?? installed.repo)?.jsonUrl;
      final pending =
          installed.updateRepo != null ||
          compareVersions(
                installed.version ?? '',
                installed.versionLast ?? '',
              ) <
              0;
      if (pending && (from == null || readRepos.contains(from))) {
        await sourceRepository.save(
          installed
            ..versionLast = installed.version
            ..updateRepo = null,
        );
      }
      continue;
    }
    final foreign =
        installed.repo != null && !isSameRepo(offer.repo, installed.repo);
    if (autoUpdate && !foreign && !attemptedInstall) {
      try {
        await updateSource(
          offer.listing,
          androidProxyServer,
          offer.repo,
          itemType,
        );
        continue;
      } catch (error, stackTrace) {
        // Not installed this time (a failed download, the extension server
        // not up yet): it is offered as an update instead, and the other
        // extensions are still updated.
        recordError(
          error,
          stack: stackTrace,
          source: 'fetch_sources_list',
          detail: _describeSource(installed),
        );
      }
    }
    if (installed.versionLast == offer.listing.version &&
        isSameRepo(installed.updateRepo, offer.repo)) {
      continue;
    }
    await sourceRepository.save(
      installed
        ..versionLast = offer.listing.version
        ..updateRepo = offer.repo,
    );
  }
}

/// Updates or reinstalls the installed [installed] from the repository its
/// update was found in ([reposForUpdate]), installing exactly that
/// repository's build. Says whether anything was installed; when the
/// repository no longer has anything newer, the update is taken back.
Future<bool> installExtensionUpdate({
  required Source installed,
  required List<Repo> repos,
  required String androidProxyServer,
  required ItemType itemType,
}) async {
  final anyVersion = !hasValidExtensionCode(installed);
  final toAsk = reposForUpdate(repos, installed, anyVersion: anyVersion);
  Object? failure;
  StackTrace? failureStack;
  for (final repo in toAsk) {
    final List<Source> listed;
    try {
      listed = await fetchRepoSources(repo: repo, itemType: itemType);
    } catch (e, st) {
      failure = e;
      failureStack = st;
      continue;
    }
    final listing = listed.where((s) => s.id == installed.id).firstOrNull;
    if (listing == null || (listing.sourceCodeUrl ?? '').isEmpty) continue;
    final newer =
        compareVersions(installed.version ?? '', listing.version ?? '') < 0;
    if (!anyVersion && !newer) continue;
    await updateSource(listing, androidProxyServer, repo, itemType);
    return true;
  }
  // Nothing reached: the update may still be there, so it stays offered and
  // the reason is told.
  if (failure != null) {
    Error.throwWithStackTrace(failure, failureStack!);
  }
  await sourceRepository.save(
    installed
      ..versionLast = installed.version
      ..updateRepo = null,
  );
  return false;
}

/// Installs an uninstalled extension [id], using the cached listing's download
/// URL when available and refreshing from [repos] if that URL returns HTTP 404
/// (for example after a repository rotates release tags).
Future<void> installExtensionFromRepos({
  required int id,
  required Source? existingSource,
  required List<Repo> repos,
  required String androidProxyServer,
  required ItemType itemType,
}) async {
  HttpException? staleDownloadError;
  StackTrace? staleDownloadStack;
  String? failedUrl;

  if (existingSource != null &&
      (existingSource.sourceCodeUrl ?? '').isNotEmpty) {
    try {
      await updateSource(
        existingSource,
        androidProxyServer,
        existingSource.repo,
        itemType,
      );
      return;
    } on HttpException catch (e, st) {
      if (!e.message.contains('HTTP status 404')) rethrow;
      staleDownloadError = e;
      staleDownloadStack = st;
      failedUrl = existingSource.sourceCodeUrl;
    }
  }

  // Ask the source's own repository first, then the remaining repositories.
  final orderedRepos = <Repo>[
    if (existingSource?.repo != null)
      ...repos.where((r) => isSameRepo(r, existingSource!.repo)),
    ...repos.where(
      (r) => existingSource?.repo == null || !isSameRepo(r, existingSource!.repo),
    ),
  ];

  for (final repo in orderedRepos) {
    final List<Source> listed;
    try {
      listed = await fetchRepoSources(repo: repo, itemType: itemType);
    } catch (_) {
      // Unreachable this time: the next repository may still list it.
      continue;
    }
    final listing = listed.where((s) => s.id == id).firstOrNull;
    if (listing == null || (listing.sourceCodeUrl ?? '').isEmpty) continue;
    if (failedUrl != null && listing.sourceCodeUrl == failedUrl) continue;
    await updateSource(listing, androidProxyServer, repo, itemType);
    return;
  }

  if (staleDownloadError != null) {
    Error.throwWithStackTrace(staleDownloadError, staleDownloadStack!);
  }
}

Future<void> updateSource(
  Source source,
  String androidProxyServer,
  Repo? repo,
  ItemType itemType,
) async {
  final http = MClient.init(reqcopyWith: {'useDartHttpClient': true});
  final uri = Uri.parse(source.sourceCodeUrl!);
  final req = await http.get(uri);
  final isPackage =
      source.sourceCodeLanguage == SourceCodeLanguage.mihon ||
      source.sourceCodeLanguage == SourceCodeLanguage.aidoku;
  // Whatever came back would be saved as the extension, an error page
  // included, and shown as installed and up to date while every call to it
  // fails.
  if (req.statusCode ~/ 100 != 2 || req.bodyBytes.isEmpty) {
    // "status" is what files a 4xx/5xx with the network failures, not the
    // app's own.
    throw HttpException(
      'Extension download failed (HTTP status ${req.statusCode})',
      uri: uri,
    );
  }
  // An APK or an .aix is a zip; a portal's login page answers 200 too.
  if (isPackage && !_isZip(req.bodyBytes)) {
    throw HttpException('Extension download is not an extension', uri: uri);
  }
  final sourceCode = isPackage ? base64.encode(req.bodyBytes) : req.body;

  Map<String, String> headers = {};
  bool? supportLatest;
  FilterList? filterList;
  List<SourcePreference>? preferenceList;
  source.sourceCode = sourceCode;
  if (source.sourceCodeLanguage == SourceCodeLanguage.mihon) {
    var proxyServer = androidProxyServer;
    if (MExtensionServerPlatform.phase.value == ExtensionServerPhase.starting) {
      await MExtensionServerPlatform.waitForStartup();
      final live = settingsRepository.currentIfReady?.androidProxyServer
          ?.trim();
      if (live != null && live.isNotEmpty) proxyServer = live;
    }
    // Each call below falls back to an empty answer, so asked while the
    // extension server is not up (it gets a new port at every launch) they
    // would save the extension without its headers, filters and settings.
    try {
      await http
          .get(Uri.parse('$proxyServer/'))
          .timeout(const Duration(seconds: 10));
    } catch (error) {
      // The cause goes along: a refused connection or a timeout is filed as
      // a network failure, not as the app's.
      throw HttpException(
        'Extension server not reachable ($error)',
        uri: Uri.tryParse(proxyServer),
      );
    }
    headers = await fetchHeadersDalvik(http, source, proxyServer);
    supportLatest = await fetchSupportLatestDalvik(http, source, proxyServer);
    filterList = await fetchFilterListDalvik(http, source, proxyServer);
    preferenceList = await fetchPreferencesDalvik(http, source, proxyServer);
  } else if (source.sourceCodeLanguage == SourceCodeLanguage.aidoku) {
    final service = AidokuExtensionService(source);
    try {
      headers = service.getHeaders();
      supportLatest = service.supportsLatest;
      filterList = await service.fetchFilterList();
    } finally {
      service.dispose();
    }
  } else {
    headers = await getIsolateService.get<Map<String, String>>(
      source: source,
      serviceType: 'getHeaders',
    );
  }

  final existing = source.id != null
      ? sourceRepository.getById(source.id!)
      : null;
  final updatedSource = Source()
    ..headers = jsonEncode(headers)
    ..supportLatest = supportLatest
    ..filterList = filterList != null ? jsonEncode(filterList.toJson()) : null
    ..preferenceList = preferenceList != null
        ? jsonEncode(
            _keepChosenValues(
              preferenceList,
              existing,
            ).map((e) => e.toJson()).toList(),
          )
        : null
    ..isAdded = true
    // Switched off with its language or in the sources filter, it stays so.
    ..isActive = existing?.isActive ?? true
    ..isPinned = existing?.isPinned ?? false
    ..lastUsed = existing?.lastUsed ?? false
    ..sourceCode = sourceCode
    ..sourceCodeUrl = source.sourceCodeUrl
    ..id = source.id
    ..apiUrl = source.apiUrl
    ..baseUrl = source.baseUrl
    ..dateFormat = source.dateFormat
    ..dateFormatLocale = source.dateFormatLocale
    ..hasCloudflare = source.hasCloudflare
    ..iconUrl = source.iconUrl
    ..typeSource = source.typeSource
    ..lang = source.lang
    ..isNsfw = source.isNsfw
    ..name = source.name
    ..version = source.version
    ..versionLast = source.version
    ..itemType = itemType
    ..isFullData = source.isFullData ?? false
    ..appMinVerReq = source.appMinVerReq
    ..sourceCodeLanguage = source.sourceCodeLanguage
    ..additionalParams = source.additionalParams ?? ""
    ..isObsolete = false
    ..notes = source.notes
    ..repo = repo ?? existing?.repo
    ..updatedAt = DateTime.now().millisecondsSinceEpoch;

  await sourceRepository.save(updatedSource);
}

/// The settings the new build declares ([fetched]), holding what was chosen
/// in [existing]'s. The extension server is not told the chosen values when
/// asked for the settings, so it answers with the defaults: every setting
/// went back to its default at each update.
List<SourcePreference> _keepChosenValues(
  List<SourcePreference> fetched,
  Source? existing,
) {
  // Uninstalling wipes the settings but leaves this list on the row: an
  // install after it starts from the defaults, as it always did.
  if (!(existing?.isAdded ?? false)) return fetched;
  final chosen = <String?, SourcePreference>{};
  try {
    for (final e in jsonDecode(existing?.preferenceList ?? '[]') as List) {
      final preference = SourcePreference.fromJson(e);
      chosen[preference.key] = preference;
    }
  } catch (_) {
    // Unreadable: the defaults, as before.
  }
  return [for (final p in fetched) withStoredValue(p, chosen[p.key])];
}

bool _isZip(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4B &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

/// Whether [source] is a packaged extension (Mihon APK or Aidoku `.aix`) whose
/// stored `sourceCode` is missing or not a ZIP archive — for example an HTML
/// 404 page saved by an older build before download validation was added.
bool isCorruptedPackageCode(Source source) {
  final isPackage =
      source.sourceCodeLanguage == SourceCodeLanguage.mihon ||
      source.sourceCodeLanguage == SourceCodeLanguage.aidoku;
  if (!isPackage) return false;
  final code = source.sourceCode;
  if (code == null || code.length < 8) return true;
  try {
    // Only decode the first 8 base64 chars (6 bytes) to check the PK\x03\x04
    // ZIP header without decoding a multi-megabyte APK on every UI build.
    return !_isZip(base64.decode(code.substring(0, 8)));
  } catch (_) {
    return true;
  }
}

/// Whether [source] holds usable extension code (non-empty, and for Mihon /
/// Aidoku packages, a valid ZIP header rather than a saved HTML error page).
bool hasValidExtensionCode(Source source) {
  final code = source.sourceCode;
  if (code == null || code.isEmpty) return false;
  return !isCorruptedPackageCode(source);
}

Source _newSourceRow(Source source, Repo? repo, ItemType itemType, int now) =>
    Source()
      ..sourceCodeUrl = source.sourceCodeUrl
      ..id = source.id
      ..sourceCode = source.sourceCode
      ..apiUrl = source.apiUrl
      ..baseUrl = source.baseUrl
      ..dateFormat = source.dateFormat
      ..dateFormatLocale = source.dateFormatLocale
      ..hasCloudflare = source.hasCloudflare
      ..iconUrl = source.iconUrl
      ..typeSource = source.typeSource
      ..lang = source.lang
      ..isNsfw = source.isNsfw
      ..name = source.name
      ..version = source.version
      ..versionLast = source.version
      ..itemType = itemType
      ..sourceCodeLanguage = source.sourceCodeLanguage
      ..isFullData = source.isFullData ?? false
      ..appMinVerReq = source.appMinVerReq
      ..additionalParams = source.additionalParams ?? ''
      ..isObsolete = false
      ..notes = source.notes
      ..repo = repo
      ..updatedAt = now;

/// Copies a repository's current listing metadata onto an uninstalled [existing]
/// row, returning whether any field changed.
bool _applyUninstalledListing(
  Source existing,
  Source listing,
  Repo repo,
  ItemType itemType,
  int now,
) {
  final nextFullData = listing.isFullData ?? false;
  final nextAdditionalParams = listing.additionalParams ?? '';
  final repoChanged =
      !isSameRepo(existing.repo, repo) ||
      existing.repo?.name != repo.name ||
      existing.repo?.website != repo.website;
  final changed =
      existing.sourceCodeUrl != listing.sourceCodeUrl ||
      existing.apiUrl != listing.apiUrl ||
      existing.baseUrl != listing.baseUrl ||
      existing.dateFormat != listing.dateFormat ||
      existing.dateFormatLocale != listing.dateFormatLocale ||
      existing.hasCloudflare != listing.hasCloudflare ||
      existing.iconUrl != listing.iconUrl ||
      existing.typeSource != listing.typeSource ||
      existing.lang != listing.lang ||
      existing.isNsfw != listing.isNsfw ||
      existing.name != listing.name ||
      existing.version != listing.version ||
      existing.versionLast != listing.version ||
      existing.itemType != itemType ||
      existing.sourceCodeLanguage != listing.sourceCodeLanguage ||
      (existing.isFullData ?? false) != nextFullData ||
      existing.appMinVerReq != listing.appMinVerReq ||
      (existing.additionalParams ?? '') != nextAdditionalParams ||
      (existing.isObsolete ?? false) ||
      existing.notes != listing.notes ||
      repoChanged;
  if (!changed) return false;
  existing
    ..sourceCodeUrl = listing.sourceCodeUrl
    ..apiUrl = listing.apiUrl
    ..baseUrl = listing.baseUrl
    ..dateFormat = listing.dateFormat
    ..dateFormatLocale = listing.dateFormatLocale
    ..hasCloudflare = listing.hasCloudflare
    ..iconUrl = listing.iconUrl
    ..typeSource = listing.typeSource
    ..lang = listing.lang
    ..isNsfw = listing.isNsfw
    ..name = listing.name
    ..version = listing.version
    ..versionLast = listing.version
    ..itemType = itemType
    ..sourceCodeLanguage = listing.sourceCodeLanguage
    ..isFullData = nextFullData
    ..appMinVerReq = listing.appMinVerReq
    ..additionalParams = nextAdditionalParams
    ..isObsolete = false
    ..notes = listing.notes
    ..repo = repo
    ..updatedAt = now;
  return true;
}

Future<void> checkIfSourceIsObsolete(
  List<Source> sourceList,
  Repo repo,
  ItemType itemType,
) async {
  if (sourceList.isEmpty) return;

  final sources = await sourceRepository.getNonLocalByItemType(itemType);

  if (sources.isEmpty) return;

  final sourceIds = sourceList
      .where((e) => e.id != null)
      .map((e) => e.id!)
      .toSet();

  if (sourceIds.isEmpty) return;

  final toUpdate = <Source>[];
  final toDelete = <int>[];
  for (var source in sources) {
    final isNowObsolete =
        !sourceIds.contains(source.id) && isSameRepo(source.repo, repo);

    if (!(source.isAdded ?? false) && isNowObsolete) {
      // Not installed and gone from the repo: nothing to install, so
      // remove the dead row instead of leaving it in the browse list.
      toDelete.add(source.id!);
      continue;
    }
    if (source.isObsolete != isNowObsolete) {
      source.isObsolete = isNowObsolete;
      source.updatedAt = DateTime.now().millisecondsSinceEpoch;
      toUpdate.add(source);
    }
  }
  if (toUpdate.isNotEmpty) {
    await sourceRepository.putAll(toUpdate);
  }
  if (toDelete.isNotEmpty) {
    await sourceRepository.deleteAll(toDelete);
  }
}

/// Compares two versions, a pre-release such as `1.0.0-beta.1` coming before
/// `1.0.0` and `-beta.2` after `-beta.1`. Build metadata (`+127`) is ignored.
int compareVersions(String version1, String version2) {
  final (core1, preRelease1) = _splitVersion(version1);
  final (core2, preRelease2) = _splitVersion(version2);

  final v1Parts = core1.split('.');
  final v2Parts = core2.split('.');
  final maxLength = v1Parts.length > v2Parts.length
      ? v1Parts.length
      : v2Parts.length;

  for (var i = 0; i < maxLength; i++) {
    final v1Value = i < v1Parts.length ? (int.tryParse(v1Parts[i]) ?? 0) : 0;
    final v2Value = i < v2Parts.length ? (int.tryParse(v2Parts[i]) ?? 0) : 0;

    final comparison = v1Value.compareTo(v2Value);
    if (comparison != 0) return comparison;
  }

  return _comparePreReleases(preRelease1, preRelease2);
}

(String, String) _splitVersion(String version) {
  final clean = version
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split('+')
      .first;
  final dash = clean.indexOf('-');
  if (dash == -1) return (clean, '');
  return (clean.substring(0, dash), clean.substring(dash + 1).toLowerCase());
}

int _comparePreReleases(String preRelease1, String preRelease2) {
  if (preRelease1 == preRelease2) return 0;
  // The final version comes after all of its pre-releases.
  if (preRelease1.isEmpty) return 1;
  if (preRelease2.isEmpty) return -1;

  final v1Parts = preRelease1.split('.');
  final v2Parts = preRelease2.split('.');
  final minLength = v1Parts.length < v2Parts.length
      ? v1Parts.length
      : v2Parts.length;

  for (var i = 0; i < minLength; i++) {
    final v1Value = int.tryParse(v1Parts[i]);
    final v2Value = int.tryParse(v2Parts[i]);

    final int comparison;
    if (v1Value != null && v2Value != null) {
      comparison = v1Value.compareTo(v2Value);
    } else if (v1Value != null) {
      comparison = -1;
    } else if (v2Value != null) {
      comparison = 1;
    } else {
      comparison = v1Parts[i].compareTo(v2Parts[i]).sign;
    }
    if (comparison != 0) return comparison;
  }

  return v1Parts.length.compareTo(v2Parts.length);
}

Future<Map<String, String>> fetchHeadersDalvik(
  InterceptedClient client,
  Source source,
  String androidProxyServer,
) async {
  try {
    final name = source.itemType == ItemType.anime ? "Anime" : "Manga";
    final res = await client.post(
      Uri.parse("$androidProxyServer/dalvik"),
      body: jsonEncode({
        "method": "headers$name",
        "data": source.sourceCode,
        "lang": source.lang,
        "sourceId": source.id?.toString(),
      }),
    );
    if (res.statusCode != 200) return {};
    final data = jsonDecode(res.body);
    if (data is! List) return {};
    final Map<String, String> headers = {};
    for (var i = 0; i + 1 < data.length; i += 2) {
      headers[data[i].toString()] = data[i + 1].toString();
    }
    return headers;
  } catch (error, stackTrace) {
    recordError(
      error,
      stack: stackTrace,
      source: 'fetch_sources_list',
      detail: _describeSource(source),
    );
    return {};
  }
}

Future<bool> fetchSupportLatestDalvik(
  InterceptedClient client,
  Source source,
  String androidProxyServer,
) async {
  try {
    final name = source.itemType == ItemType.anime ? "Anime" : "Manga";
    final res = await client.post(
      Uri.parse("$androidProxyServer/dalvik"),
      body: jsonEncode({
        "method": "supportLatest$name",
        "data": source.sourceCode,
        "lang": source.lang,
        "sourceId": source.id?.toString(),
      }),
    );
    if (res.statusCode != 200) return false;
    return res.body.trim() == "true";
  } catch (error, stackTrace) {
    recordError(
      error,
      stack: stackTrace,
      source: 'fetch_sources_list',
      detail: _describeSource(source),
    );
    return false;
  }
}

Future<FilterList?> fetchFilterListDalvik(
  InterceptedClient client,
  Source source,
  String androidProxyServer,
) async {
  try {
    final name = source.itemType == ItemType.anime ? "Anime" : "Manga";
    final res = await client.post(
      Uri.parse("$androidProxyServer/dalvik"),
      body: jsonEncode({
        "method": "filters$name",
        "data": source.sourceCode,
        "lang": source.lang,
        "sourceId": source.id?.toString(),
      }),
    );
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body);
    if (data is! List) return null;

    return FilterList(filtersFromJson(data));
  } catch (error, stackTrace) {
    recordError(
      error,
      stack: stackTrace,
      source: 'fetch_sources_list',
      detail: _describeSource(source),
    );
    return null;
  }
}

String _describeSource(Source source) =>
    'Source: ${source.name} (${source.lang}, ${source.sourceCodeLanguage.name})';

SelectFilterOption? _selectOption(dynamic e) {
  final value = e is Map ? e['value'] : e;
  if (value == null) return null;
  return SelectFilterOption('$value', '$value', null);
}

List<dynamic> filtersFromJson(List<dynamic> json) {
  return json.expand((e) sync* {
    if (e is! Map) return;
    if (e['name'] is String &&
        e['state'] is Map<String, dynamic> &&
        e['values'] is List) {
      yield SortFilter(
        "${e['name']}Filter",
        e['name'],
        SortState(
          e['state']['index'] is int ? e['state']['index'] : 0,
          e['state']['ascending'] == true,
          null,
        ),
        (e['values'] as List)
            .map(_selectOption)
            .whereType<SelectFilterOption>()
            .toList(),
        null,
      );
    } else if (e['name'] is String &&
        e['state'] is int &&
        (e['values'] is List || e['vals'] is List)) {
      yield SelectFilter(
        "${e['name']}Filter",
        e['name'],
        e['state'],
        e['vals'] is List
            ? (e['vals'] as List)
                  .map(
                    (e) => e is Map && e['first'] != null
                        ? SelectFilterOption(
                            '${e['first']}',
                            '${e['second'] ?? e['first']}',
                            null,
                          )
                        : null,
                  )
                  .whereType<SelectFilterOption>()
                  .toList()
            : e['values'] is List
            ? (e['values'] as List)
                  .map(_selectOption)
                  .whereType<SelectFilterOption>()
                  .toList()
            : [],
        "SelectFilter",
      );
    } else if (e['name'] is String && e['state'] is bool) {
      yield CheckBoxFilter(
        null,
        e['name'],
        // Whatever the extension's filter class holds: a number, often.
        '${e['id'] ?? e['name']}',
        null,
        state: e['state'],
      );
    } else if (e['name'] is String &&
        e['included'] is bool &&
        e['ignored'] is bool &&
        e['excluded'] is bool) {
      yield TriStateFilter(
        null,
        e['name'],
        '${e['id'] ?? e['name']}',
        null,
        state: e['state'] is int ? e['state'] : 0,
      );
    } else if (e['name'] is String && e['state'] is List) {
      yield GroupFilter(
        "${e['name']}Filter",
        e['name'],
        filtersFromJson((e['state'] as List)),
        "GroupFilter",
      );
    } else if (e['name'] is String && e['state'] is String) {
      yield TextFilter(
        "${e['name']}Filter",
        e['name'],
        null,
        state: e['state'],
      );
    } else if (e['name'] is String && e['state'] is int) {
      yield HeaderFilter(e['name'], "${e['name']}Filter");
    }
  }).toList();
}

Future<List<SourcePreference>?> fetchPreferencesDalvik(
  InterceptedClient client,
  Source source,
  String androidProxyServer,
) async {
  try {
    final name = source.itemType == ItemType.anime ? "Anime" : "Manga";
    final res = await client.post(
      Uri.parse("$androidProxyServer/dalvik"),
      body: jsonEncode({
        "method": "preferences$name",
        "data": source.sourceCode,
        "lang": source.lang,
        "sourceId": source.id?.toString(),
      }),
    );
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body);
    if (data is! List) return null;
    return data
        .whereType<Map<String, dynamic>>()
        .map(
          (e) => SourcePreference.fromJson(e)
            ..id = null
            ..sourceId = source.id,
        )
        .toList();
  } catch (error, stackTrace) {
    recordError(
      error,
      stack: stackTrace,
      source: 'fetch_sources_list',
      detail: _describeSource(source),
    );
    return null;
  }
}

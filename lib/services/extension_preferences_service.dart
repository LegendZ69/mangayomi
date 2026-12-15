import 'dart:async';
import 'dart:convert';

import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/repositories/source_preference_repository.dart';
import 'package:mangayomi/repositories/source_repository.dart';
import 'package:mangayomi/services/get_source_preference.dart';

import 'package:mangayomi/eval/aidoku/aidoku_ext_dart.dart' as aidoku;
import 'package:mangayomi/eval/aidoku/service.dart';

void setPreferenceSetting(SourcePreference sourcePreference, Source source) {
  final sourcePref = sourcePreferenceRepository.findByKey(
    source.id,
    sourcePreference.key,
  );
  unawaited(
    sourcePreferenceRepository
        .save(sourcePreference, source, sourcePref)
        .catchError((_) {}),
  );

  if ((source.sourceCodeLanguage == SourceCodeLanguage.aidoku ||
          source.sourceCodeLanguage == SourceCodeLanguage.lnreader) &&
      sourcePreference.key != null) {
    final key = sourcePreference.key!;
    dynamic val;
    if (sourcePreference.listPreference != null) {
      final p = sourcePreference.listPreference!;
      val =
          (p.entryValues != null &&
              p.valueIndex != null &&
              p.valueIndex! < p.entryValues!.length)
          ? p.entryValues![p.valueIndex!]
          : p.valueIndex;
    } else if (sourcePreference.checkBoxPreference != null) {
      val = sourcePreference.checkBoxPreference!.value;
    } else if (sourcePreference.switchPreferenceCompat != null) {
      val = sourcePreference.switchPreferenceCompat!.value;
    } else if (sourcePreference.multiSelectListPreference != null) {
      val = sourcePreference.multiSelectListPreference!.values;
    } else if (sourcePreference.editTextPreference != null) {
      val = sourcePreference.editTextPreference!.value;
    }
    if (val != null) {
      if (source.sourceCodeLanguage == SourceCodeLanguage.aidoku) {
        aidoku.SettingsStore.shared.setValue(
          '${AidokuExtensionService.settingsNamespaceFor(source)}.$key',
          val,
        );
      } else if (source.sourceCodeLanguage == SourceCodeLanguage.lnreader &&
          source.id != null) {
        final str = val is String ? val : jsonEncode(val);
        final existing = sourcePreferenceRepository.findStringValueByKey(
          source.id,
          key,
        );
        unawaited(
          sourcePreferenceRepository
              .saveStringValue(source.id!, key, str, existing)
              .catchError((_) {}),
        );
      }
    }
  }
}

dynamic getPreferenceValue(int sourceId, String key, {Source? source}) {
  final sourcePreference = getSourcePreferenceEntry(
    key,
    sourceId,
    source: source,
  );

  if (sourcePreference.listPreference != null) {
    final pref = sourcePreference.listPreference!;
    return pref.entryValues![pref.valueIndex!];
  } else if (sourcePreference.checkBoxPreference != null) {
    return sourcePreference.checkBoxPreference!.value;
  } else if (sourcePreference.switchPreferenceCompat != null) {
    return sourcePreference.switchPreferenceCompat!.value;
  } else if (sourcePreference.editTextPreference != null) {
    return sourcePreference.editTextPreference!.value;
  }
  return sourcePreference.multiSelectListPreference!.values;
}

/// [source], when given, is the source asking for its own setting. Its
/// defaults come from its code, and while it is being installed the stored
/// copy has none yet: a source that read a setting in getHeaders() could
/// never be installed, the button just stopping without a word (#1064).
SourcePreference getSourcePreferenceEntry(
  String key,
  int sourceId, {
  Source? source,
}) {
  SourcePreference? sourcePreference = sourcePreferenceRepository.findByKey(
    sourceId,
    key,
  );
  if (sourcePreference == null) {
    final withCode = (source?.sourceCode?.isNotEmpty ?? false)
        ? source!
        : sourceRepository.getById(sourceId)!;
    sourcePreference = getSourcePreference(source: withCode).firstWhere(
      (element) => element.key == key,
      orElse: () => throw "Error when getting source preference",
    );
    setPreferenceSetting(sourcePreference, withCode);
  }

  return sourcePreference;
}

/// [source]'s settings as its code declares them now, each holding the value
/// chosen for it. The stored row is a copy of the declaration as it was when
/// first read, so options added or replaced since (a mirror, a genre list
/// the extension fills in) would never be offered; a row that differs from
/// the declaration is saved again.
List<SourcePreference> currentSourcePreferences(Source source) {
  return getSourcePreference(source: source).map((definition) {
    final stored = sourcePreferenceRepository.findByKey(
      source.id,
      definition.key,
    );
    final current = withStoredValue(definition, stored);
    if (stored == null || _declaration(stored) != _declaration(current)) {
      setPreferenceSetting(current, source);
    }
    return current;
  }).toList();
}

String _declaration(SourcePreference preference) => jsonEncode(
  preference.toJson()
    ..remove('id')
    ..remove('sourceId'),
);

/// A copy of [definition], the setting as the extension declares it now,
/// holding the value chosen in [stored], an earlier copy of it. A list value
/// is matched by what it stands for, its index having moved with the
/// options; one no longer offered goes back to the default.
SourcePreference withStoredValue(
  SourcePreference definition,
  SourcePreference? stored,
) {
  final merged = SourcePreference.fromJson(definition.toJson())
    ..id = definition.id
    ..sourceId = definition.sourceId;
  if (stored == null) return merged;
  if (merged.checkBoxPreference case final pref?) {
    pref.value = stored.checkBoxPreference?.value ?? pref.value;
  }
  if (merged.switchPreferenceCompat case final pref?) {
    pref.value = stored.switchPreferenceCompat?.value ?? pref.value;
  }
  if (merged.editTextPreference case final pref?) {
    pref.value = stored.editTextPreference?.value ?? pref.value;
    pref.text = stored.editTextPreference?.text ?? pref.text;
  }
  if ((merged.listPreference, stored.listPreference) case (
    final pref?,
    final old?,
  )) {
    final oldValues = old.entryValues ?? const <String>[];
    final oldIndex = old.valueIndex;
    if (pref.entryValues?.isEmpty ?? true) {
      // Nothing offered yet (a list the extension fills in): the earlier
      // copy is kept rather than the choice lost.
      merged.listPreference = old;
    } else if (oldIndex != null && oldIndex < oldValues.length) {
      final index = pref.entryValues!.indexOf(oldValues[oldIndex]);
      if (index != -1) pref.valueIndex = index;
    }
  }
  if (merged.multiSelectListPreference case final pref?) {
    // Kept as they are, offered or not: a list the extension fills in from
    // the site can be short for a while, and the choice would go with it.
    pref.values = stored.multiSelectListPreference?.values ?? pref.values;
  }
  return merged;
}

String getSourcePreferenceStringValue(
  int sourceId,
  String key,
  String defaultValue,
) {
  SourcePreferenceStringValue? sourcePreferenceStringValue =
      sourcePreferenceRepository.findStringValueByKey(sourceId, key);
  if (sourcePreferenceStringValue == null) {
    setSourcePreferenceStringValue(sourceId, key, defaultValue);
    return defaultValue;
  }

  return sourcePreferenceStringValue.value ?? "";
}

void setSourcePreferenceStringValue(int sourceId, String key, String value) {
  final sourcePref = sourcePreferenceRepository.findStringValueByKey(
    sourceId,
    key,
  );
  unawaited(
    sourcePreferenceRepository
        .saveStringValue(sourceId, key, value, sourcePref)
        .catchError((_) {}),
  );
}

import 'package:material_ui/material_ui.dart';
import 'package:shiori/shiori.dart';
import 'package:mangayomi/eval/model/source_preference.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/modules/browse/extension/providers/extension_preferences_providers.dart';
import 'package:mangayomi/providers/l10n_providers.dart';

/// An extension's own settings, as it declares them: text, a box to tick, a
/// switch, one value of a list, or several.
class SourcePreferenceWidget extends StatefulWidget {
  final List<SourcePreference> sourcePreference;
  final Source source;
  const SourcePreferenceWidget({
    super.key,
    required this.sourcePreference,
    required this.source,
  });

  @override
  State<SourcePreferenceWidget> createState() => _SourcePreferenceWidgetState();
}

class _SourcePreferenceWidgetState extends State<SourcePreferenceWidget> {
  void _save(SourcePreference preference, VoidCallback change) {
    setState(change);
    setPreferenceSetting(preference, widget.source);
  }

  // Every field comes from the extension and may be missing. One row that
  // threw took the whole group down, so none of the settings could be reached.
  Widget _row(SourcePreference preference) {
    final key = preference.key ?? '';
    if (preference.editTextPreference case final pref?) {
      return ShioriSettingRow(
        title: pref.title ?? key,
        subtitle: pref.summary,
        onTap: () async {
          final message = pref.dialogMessage ?? '';
          final value = await showShioriPrompt(
            context,
            title: (pref.dialogTitle?.isNotEmpty ?? false)
                ? pref.dialogTitle!
                : pref.title ?? key,
            message: message.isEmpty ? null : message,
            confirmLabel: context.l10n.ok,
            initialValue: pref.value ?? '',
            allowEmpty: true,
          );
          if (value != null) _save(preference, () => pref.value = value);
        },
      );
    }
    if (preference.checkBoxPreference case final pref?) {
      return ShioriSwitchRow(
        title: pref.title ?? key,
        subtitle: pref.summary,
        value: pref.value ?? false,
        onChanged: (v) => _save(preference, () => pref.value = v),
      );
    }
    if (preference.switchPreferenceCompat case final pref?) {
      return ShioriSwitchRow(
        title: pref.title ?? key,
        subtitle: pref.summary,
        value: pref.value ?? false,
        onChanged: (v) => _save(preference, () => pref.value = v),
      );
    }
    if (preference.listPreference case final pref?) {
      final entries = pref.entries ?? const <String>[];
      final index = pref.valueIndex ?? 0;
      return ShioriValueRow<int>(
        title: pref.title ?? key,
        description: _listSummary(
          pref.summary,
          entries,
          index >= 0 && index < entries.length ? entries[index] : '',
        ),
        value: pref.valueIndex ?? 0,
        options: [
          for (final (i, entry) in (pref.entries ?? const <String>[]).indexed)
            ShioriChoice(i, entry),
        ],
        onChanged: (i) => _save(preference, () => pref.valueIndex = i),
      );
    }
    if (preference.multiSelectListPreference case final pref?) {
      final entryValues = pref.entryValues ?? const <String>[];
      final entries = pref.entries ?? const <String>[];
      final selected = {...?pref.values};
      return ShioriSettingRow(
        title: pref.title ?? key,
        // Not filled in by Android for a multi-select: "%s" would show as is.
        subtitle: pref.summary?.replaceAll(
          '%s',
          [
            for (final (i, entry) in entries.indexed)
              if (i < entryValues.length && selected.contains(entryValues[i]))
                entry,
          ].join(', '),
        ),
        onTap: () async {
          // Saved on confirm, so dismissing the sheet changes nothing.
          final picked = await showShioriMultiChoice<String>(
            context,
            title: pref.title ?? key,
            selected: selected,
            options: [
              // An entry without a value has nothing to save.
              for (final (i, entry) in entries.indexed)
                if (i < entryValues.length) ShioriChoice(entryValues[i], entry),
            ],
          );
          if (picked == null) return;
          _save(preference, () => pref.values = picked.toList());
        },
      );
    }
    return const SizedBox.shrink();
  }

  /// What a list's summary adds under its value. A Mihon list's summary is
  /// "%s", which Android fills in with the entry chosen when the preferences
  /// were read: shown as it came, it kept naming that entry under a new
  /// choice. "%s" is the value now, and a summary that is only an entry
  /// says nothing the value doesn't.
  static String? _listSummary(
    String? summary,
    List<String> entries,
    String current,
  ) {
    if (summary == null || summary.isEmpty || entries.contains(summary)) {
      return null;
    }
    final filled = summary.replaceAll('%s', current);
    return filled == current ? null : filled;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final preference in widget.sourcePreference) _row(preference),
      ],
    );
  }
}

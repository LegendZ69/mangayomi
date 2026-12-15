import 'package:material_ui/material_ui.dart';
import 'package:mangayomi/modules/more/about/providers/release_notes.dart';
import 'package:mangayomi/providers/l10n_providers.dart';
import 'package:shiori/shiori.dart';

/// Renders parsed GitHub release notes using Shiori typography and tokens.
/// Shared between the update dialog and Version History.
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({
    super.key,
    required this.sections,
    this.selectable = true,
  });

  final List<ReleaseNotesSection> sections;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final tokens = context.shiori;
    if (sections.isEmpty) {
      return Text(context.l10n.update_no_notes, style: tokens.caption);
    }
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: ShioriSpace.s12,
      children: [for (final section in sections) _section(context, section)],
    );
    return selectable ? SelectionArea(child: column) : column;
  }

  Widget _section(BuildContext context, ReleaseNotesSection section) {
    final tokens = context.shiori;
    final l10n = context.l10n;
    final title = switch (section.group) {
      ReleaseNotesGroup.features => l10n.update_notes_features,
      ReleaseNotesGroup.fixes => l10n.update_notes_fixes,
      ReleaseNotesGroup.other => l10n.update_notes_other,
      null => section.title,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: ShioriSpace.s4,
      children: [
        if (title != null) Text(title, style: tokens.groupLabel),
        for (final note in section.notes) _note(context, note),
      ],
    );
  }

  Widget _note(BuildContext context, ReleaseNote note) {
    final tokens = context.shiori;
    final style = tokens.text.meta.copyWith(
      color: tokens.color.fg,
      fontWeight: FontWeight.w400,
      height: 1.4,
    );
    final text = Text.rich(_withBold(note.text), style: style);
    if (!note.isBullet) return text;
    return Padding(
      padding: EdgeInsetsDirectional.only(start: note.indent * ShioriSpace.s12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: ShioriSpace.s8,
        children: [
          Text('•', style: style.copyWith(color: tokens.color.fgMuted)),
          Expanded(child: text),
        ],
      ),
    );
  }

  /// What is between `**` is bold.
  TextSpan _withBold(String text) {
    final parts = text.split('**');
    return TextSpan(
      children: [
        for (var i = 0; i < parts.length; i++)
          if (parts[i].isNotEmpty)
            TextSpan(
              text: parts[i],
              style: i.isOdd
                  ? const TextStyle(fontWeight: FontWeight.w700)
                  : null,
            ),
      ],
    );
  }
}

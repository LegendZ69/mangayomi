import 'package:mangayomi/utils/localized_message.dart';

/// Thrown when a chapter or episode has to be fetched from its source and
/// that source's extension is not installed.
///
/// An uninstalled extension is an ordinary state, not a bug: without this the
/// lookup's null was force-unwrapped and the reader showed "Null check
/// operator used on a null value" instead of saying what is missing.
class SourceNotInstalledException implements Exception {
  const SourceNotInstalledException(this.sourceName);

  final String sourceName;

  @override
  String toString() =>
      '$sourceName: ${localizedMessage((l10n) => l10n.source_not_added)}';
}

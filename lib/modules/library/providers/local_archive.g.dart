// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_archive.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Imports local files as chapters: into [mManga] when given (the detail
/// page's "Add chapters"), else into a new series named after the first of
/// them or, with [onePerFile], a series for each.
///
/// [paths] are the files, or folders of images, to import; without them the
/// picker is asked. A file the library already holds is skipped (adding to a
/// series, one that series already holds), and one that cannot be read is
/// reported: neither stops the others.

@ProviderFor(importArchivesFromFile)
final importArchivesFromFileProvider = ImportArchivesFromFileFamily._();

/// Imports local files as chapters: into [mManga] when given (the detail
/// page's "Add chapters"), else into a new series named after the first of
/// them or, with [onePerFile], a series for each.
///
/// [paths] are the files, or folders of images, to import; without them the
/// picker is asked. A file the library already holds is skipped (adding to a
/// series, one that series already holds), and one that cannot be read is
/// reported: neither stops the others.

final class ImportArchivesFromFileProvider
    extends
        $FunctionalProvider<
          AsyncValue<LocalImportResult>,
          LocalImportResult,
          FutureOr<LocalImportResult>
        >
    with
        $FutureModifier<LocalImportResult>,
        $FutureProvider<LocalImportResult> {
  /// Imports local files as chapters: into [mManga] when given (the detail
  /// page's "Add chapters"), else into a new series named after the first of
  /// them or, with [onePerFile], a series for each.
  ///
  /// [paths] are the files, or folders of images, to import; without them the
  /// picker is asked. A file the library already holds is skipped (adding to a
  /// series, one that series already holds), and one that cannot be read is
  /// reported: neither stops the others.
  ImportArchivesFromFileProvider._({
    required ImportArchivesFromFileFamily super.from,
    required (
      Manga?, {
      ItemType itemType,
      bool init,
      bool splitChapters,
      List<String>? paths,
      bool onePerFile,
    })
    super.argument,
  }) : super(
         retry: null,
         name: r'importArchivesFromFileProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$importArchivesFromFileHash();

  @override
  String toString() {
    return r'importArchivesFromFileProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<LocalImportResult> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<LocalImportResult> create(Ref ref) {
    final argument =
        this.argument
            as (
              Manga?, {
              ItemType itemType,
              bool init,
              bool splitChapters,
              List<String>? paths,
              bool onePerFile,
            });
    return importArchivesFromFile(
      ref,
      argument.$1,
      itemType: argument.itemType,
      init: argument.init,
      splitChapters: argument.splitChapters,
      paths: argument.paths,
      onePerFile: argument.onePerFile,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ImportArchivesFromFileProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$importArchivesFromFileHash() =>
    r'908db6d43e660535e550083f0041dc30266ca00c';

/// Imports local files as chapters: into [mManga] when given (the detail
/// page's "Add chapters"), else into a new series named after the first of
/// them or, with [onePerFile], a series for each.
///
/// [paths] are the files, or folders of images, to import; without them the
/// picker is asked. A file the library already holds is skipped (adding to a
/// series, one that series already holds), and one that cannot be read is
/// reported: neither stops the others.

final class ImportArchivesFromFileFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<LocalImportResult>,
          (
            Manga?, {
            ItemType itemType,
            bool init,
            bool splitChapters,
            List<String>? paths,
            bool onePerFile,
          })
        > {
  ImportArchivesFromFileFamily._()
    : super(
        retry: null,
        name: r'importArchivesFromFileProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Imports local files as chapters: into [mManga] when given (the detail
  /// page's "Add chapters"), else into a new series named after the first of
  /// them or, with [onePerFile], a series for each.
  ///
  /// [paths] are the files, or folders of images, to import; without them the
  /// picker is asked. A file the library already holds is skipped (adding to a
  /// series, one that series already holds), and one that cannot be read is
  /// reported: neither stops the others.

  ImportArchivesFromFileProvider call(
    Manga? mManga, {
    required ItemType itemType,
    required bool init,
    bool splitChapters = true,
    List<String>? paths,
    bool onePerFile = false,
  }) => ImportArchivesFromFileProvider._(
    argument: (
      mManga,
      itemType: itemType,
      init: init,
      splitChapters: splitChapters,
      paths: paths,
      onePerFile: onePerFile,
    ),
    from: this,
  );

  @override
  String toString() => r'importArchivesFromFileProvider';
}

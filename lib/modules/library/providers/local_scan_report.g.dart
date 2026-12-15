// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'local_scan_report.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Whether the local folders are being scanned, and what the last scan found.
/// Kept for the session: the scan itself is disposed of as soon as it ends.

@ProviderFor(LocalScanState)
final localScanStateProvider = LocalScanStateProvider._();

/// Whether the local folders are being scanned, and what the last scan found.
/// Kept for the session: the scan itself is disposed of as soon as it ends.
final class LocalScanStateProvider
    extends $NotifierProvider<LocalScanState, LocalScanStatus> {
  /// Whether the local folders are being scanned, and what the last scan found.
  /// Kept for the session: the scan itself is disposed of as soon as it ends.
  LocalScanStateProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'localScanStateProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$localScanStateHash();

  @$internal
  @override
  LocalScanState create() => LocalScanState();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LocalScanStatus value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LocalScanStatus>(value),
    );
  }
}

String _$localScanStateHash() => r'ed96f6a285298855e36419eec7f12122ae7d6dc5';

/// Whether the local folders are being scanned, and what the last scan found.
/// Kept for the session: the scan itself is disposed of as soon as it ends.

abstract class _$LocalScanState extends $Notifier<LocalScanStatus> {
  LocalScanStatus build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<LocalScanStatus, LocalScanStatus>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<LocalScanStatus, LocalScanStatus>,
              LocalScanStatus,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'check_for_update.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(CheckForAppUpdates)
final checkForAppUpdatesProvider = CheckForAppUpdatesProvider._();

final class CheckForAppUpdatesProvider
    extends $NotifierProvider<CheckForAppUpdates, bool> {
  CheckForAppUpdatesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'checkForAppUpdatesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$checkForAppUpdatesHash();

  @$internal
  @override
  CheckForAppUpdates create() => CheckForAppUpdates();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$checkForAppUpdatesHash() =>
    r'649f91fa6750359f8f360eb65e9ad4347545399e';

abstract class _$CheckForAppUpdates extends $Notifier<bool> {
  bool build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<bool, bool>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<bool, bool>,
              bool,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(UpdateRepository)
final updateRepositoryProvider = UpdateRepositoryProvider._();

final class UpdateRepositoryProvider
    extends $NotifierProvider<UpdateRepository, String> {
  UpdateRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateRepositoryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateRepositoryHash();

  @$internal
  @override
  UpdateRepository create() => UpdateRepository();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$updateRepositoryHash() => r'fcb9b97353b01453d9bba05f63490df5ab657d66';

abstract class _$UpdateRepository extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(UpdateBranch)
final updateBranchProvider = UpdateBranchProvider._();

final class UpdateBranchProvider
    extends $NotifierProvider<UpdateBranch, String> {
  UpdateBranchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateBranchProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateBranchHash();

  @$internal
  @override
  UpdateBranch create() => UpdateBranch();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String>(value),
    );
  }
}

String _$updateBranchHash() => r'7389237c850c9cd3203af7ee5bae089882fd900e';

abstract class _$UpdateBranch extends $Notifier<String> {
  String build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<String, String>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<String, String>,
              String,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(UpdateChannel)
final updateChannelProvider = UpdateChannelProvider._();

final class UpdateChannelProvider
    extends $NotifierProvider<UpdateChannel, AppUpdateChannel> {
  UpdateChannelProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateChannelProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateChannelHash();

  @$internal
  @override
  UpdateChannel create() => UpdateChannel();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppUpdateChannel value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppUpdateChannel>(value),
    );
  }
}

String _$updateChannelHash() => r'97e9694c726ff34d4fd61ef6472bbee6e0245dd0';

abstract class _$UpdateChannel extends $Notifier<AppUpdateChannel> {
  AppUpdateChannel build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AppUpdateChannel, AppUpdateChannel>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AppUpdateChannel, AppUpdateChannel>,
              AppUpdateChannel,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(currentBuildInfo)
final currentBuildInfoProvider = CurrentBuildInfoProvider._();

final class CurrentBuildInfoProvider
    extends
        $FunctionalProvider<
          AsyncValue<AppBuildSnapshot>,
          AppBuildSnapshot,
          FutureOr<AppBuildSnapshot>
        >
    with $FutureModifier<AppBuildSnapshot>, $FutureProvider<AppBuildSnapshot> {
  CurrentBuildInfoProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'currentBuildInfoProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$currentBuildInfoHash();

  @$internal
  @override
  $FutureProviderElement<AppBuildSnapshot> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<AppBuildSnapshot> create(Ref ref) {
    return currentBuildInfo(ref);
  }
}

String _$currentBuildInfoHash() => r'0fd922bae8d581b790b4cfe2db053d8050017eec';

@ProviderFor(versionReleases)
final versionReleasesProvider = VersionReleasesProvider._();

final class VersionReleasesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<UpdateInfo>>,
          List<UpdateInfo>,
          FutureOr<List<UpdateInfo>>
        >
    with $FutureModifier<List<UpdateInfo>>, $FutureProvider<List<UpdateInfo>> {
  VersionReleasesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'versionReleasesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$versionReleasesHash();

  @$internal
  @override
  $FutureProviderElement<List<UpdateInfo>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<UpdateInfo>> create(Ref ref) {
    return versionReleases(ref);
  }
}

String _$versionReleasesHash() => r'0b0882459f79a0ec07c4b88e587aa128713ef12b';

@ProviderFor(versionCommits)
final versionCommitsProvider = VersionCommitsProvider._();

final class VersionCommitsProvider
    extends
        $FunctionalProvider<
          AsyncValue<CommitHistorySnapshot>,
          CommitHistorySnapshot,
          FutureOr<CommitHistorySnapshot>
        >
    with
        $FutureModifier<CommitHistorySnapshot>,
        $FutureProvider<CommitHistorySnapshot> {
  VersionCommitsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'versionCommitsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$versionCommitsHash();

  @$internal
  @override
  $FutureProviderElement<CommitHistorySnapshot> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<CommitHistorySnapshot> create(Ref ref) {
    return versionCommits(ref);
  }
}

String _$versionCommitsHash() => r'689de9c1b4c4857de939efd235c9692a16ac1dcd';

/// Automatic update-check provider.
///
/// Respects the user's [checkForAppUpdatesProvider] preference. Returns
/// [UpdateInfo] when a newer version (or commit, when the Latest commits
/// channel is selected) exists, `null` otherwise.

@ProviderFor(checkForUpdate)
final checkForUpdateProvider = CheckForUpdateProvider._();

/// Automatic update-check provider.
///
/// Respects the user's [checkForAppUpdatesProvider] preference. Returns
/// [UpdateInfo] when a newer version (or commit, when the Latest commits
/// channel is selected) exists, `null` otherwise.

final class CheckForUpdateProvider
    extends
        $FunctionalProvider<
          AsyncValue<UpdateInfo?>,
          UpdateInfo?,
          FutureOr<UpdateInfo?>
        >
    with $FutureModifier<UpdateInfo?>, $FutureProvider<UpdateInfo?> {
  /// Automatic update-check provider.
  ///
  /// Respects the user's [checkForAppUpdatesProvider] preference. Returns
  /// [UpdateInfo] when a newer version (or commit, when the Latest commits
  /// channel is selected) exists, `null` otherwise.
  CheckForUpdateProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'checkForUpdateProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$checkForUpdateHash();

  @$internal
  @override
  $FutureProviderElement<UpdateInfo?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<UpdateInfo?> create(Ref ref) {
    return checkForUpdate(ref);
  }
}

String _$checkForUpdateHash() => r'11ab05c7032d6c280ad74620bd30dfe71d85c07c';

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:bot_toast/bot_toast.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:mangayomi/l10n/generated/app_localizations.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/l10n/l10n_delegates.dart';
import 'package:mangayomi/main.dart';
import 'package:mangayomi/models/sync_preference.dart';
import 'package:mangayomi/modules/more/data_and_storage/widgets/unified_restore.dart';
import 'package:mangayomi/router/router.dart';
import 'package:material_ui/material_ui.dart';

final class _PickedFile extends PlatformFile {
  _PickedFile(this.file);
  final File file;

  @override
  String get name => file.uri.pathSegments.last;
  @override
  Uri get uri => file.uri;
  @override
  get xFile => throw UnimplementedError();
  @override
  int? lengthSync() => file.lengthSync();
  @override
  Future<int> length() => file.length();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() =>
      file.openRead().map(Uint8List.fromList);
}

/// Answers every pick with [file], as if the user had chosen it.
class _Picker extends FilePickerPlatform {
  _Picker(this.file);
  final File file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _PickedFile(file);
}

void main() {
  late Directory directory;
  late FilePickerPlatform previousPicker;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    try {
      await Isar.initializeIsarCore(download: true);
    } finally {
      HttpOverrides.global = overrides;
    }
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('unified_restore');
    previousPicker = FilePickerPlatform.instance;
    isar = await Isar.open(
      [SyncPreferenceSchema],
      directory: directory.path,
      name: 'unified_restore_${directory.path.hashCode}',
    );
  });

  tearDown(() async {
    FilePickerPlatform.instance = previousPicker;
    await isar.close(deleteFromDisk: true);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  testWidgets('a file that is no backup is turned down before the overwrite '
      'warning, and nothing counts as restored', (tester) async {
    // A zip of anything else went down the Kotatsu path: "all data will be
    // overwritten", then "not supported", and true for the first-run screen.
    final zip = File('${directory.path}/holiday.zip')
      ..writeAsBytesSync(
        ZipEncoder().encode(
          Archive()..addFile(ArchiveFile.string('photo.txt', 'beach')),
        ),
      );
    FilePickerPlatform.instance = _Picker(zip);

    late BuildContext ctx;
    late WidgetRef widgetRef;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          navigatorKey: navigatorKey,
          builder: BotToastInit(),
          navigatorObservers: [BotToastNavigatorObserver()],
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ctx = context;
                widgetRef = ref;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );

    bool? restored;
    unawaited(performRestore(ctx, widgetRef).then((r) => restored = r));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(
      find.text(AppLocalizationsEn().restore_backup_warning_title),
      findsNothing,
    );
    expect(restored, isFalse);
    expect(
      find.text('Unsupported or unrecognized backup file.'),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
  });
}

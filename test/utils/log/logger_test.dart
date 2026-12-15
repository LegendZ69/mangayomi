// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/log/logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// No database is opened here: an init that read the Logs setting back would
/// fail on it.
void main() {
  late Directory directory;
  late PathProviderPlatform previousPaths;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('app_logger');
    previousPaths = PathProviderPlatform.instance;
  });

  tearDown(() async {
    await AppLogger.dispose();
    PathProviderPlatform.instance = previousPaths;
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  });

  // getDefaultDirectory puts Mangayomi under the documents folder.
  File logFile(String documents) =>
      File(p.join(documents, 'Mangayomi', 'logs.txt'));

  test('switching logs on starts writing at once', () async {
    PathProviderPlatform.instance = _Paths(directory.path);
    AppLogger.log('before the switch');

    await AppLogger.init(enabled: true);
    await AppLogger.dispose();

    final text = await logFile(directory.path).readAsString();
    expect(text, contains('before the switch'));
    expect(text, contains('Logger initialized'));
  });

  test(
    'a folder out of reach leaves the logger off without throwing',
    () async {
      // A folder cannot be made under a file.
      final blocker = File(p.join(directory.path, 'blocker'))
        ..writeAsStringSync('');
      PathProviderPlatform.instance = _Paths(blocker.path);

      await expectLater(AppLogger.init(enabled: true), completes);
      expect(logFile(blocker.path).existsSync(), isFalse);

      // Once the folder can be reached, the next try works and keeps what was
      // held meanwhile.
      PathProviderPlatform.instance = _Paths(directory.path);
      AppLogger.log('held while off');
      await AppLogger.init(enabled: true);
      await AppLogger.dispose();
      expect(
        await logFile(directory.path).readAsString(),
        contains('held while off'),
      );
    },
  );
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/local_directory_access.dart';

/// The picker is chosen by platform. The iOS one answers null when it is
/// cancelled, and treating that null as "not iOS" opened a second picker whose
/// folder the app had never registered access to.
void main() {
  test('a cancelled iOS picker does not open the other one', () async {
    var otherOpened = false;
    final path = await LocalDirectoryAccess.chooseFolder(
      isIOS: true,
      iosPicker: () async => null,
      otherPicker: () async {
        otherOpened = true;
        return '/elsewhere';
      },
    );

    expect(path, isNull);
    expect(otherOpened, isFalse);
  });

  test('iOS hands back the folder its own picker registered', () async {
    final path = await LocalDirectoryAccess.chooseFolder(
      isIOS: true,
      iosPicker: () async => '/registered',
      otherPicker: () async => '/elsewhere',
    );

    expect(path, '/registered');
  });

  test('other platforms use the other picker', () async {
    var iosOpened = false;
    final path = await LocalDirectoryAccess.chooseFolder(
      isIOS: false,
      iosPicker: () async {
        iosOpened = true;
        return null;
      },
      otherPicker: () async => '/picked',
    );

    expect(path, '/picked');
    expect(iosOpened, isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/l10n/generated/app_localizations_en.dart';
import 'package:mangayomi/utils/reveal_in_file_manager.dart';

void main() {
  // Names a series folder really has: brackets, spaces, quotes, a shell's
  // own characters, and a script other than Latin.
  const paths = [
    '/Users/me/Mangayomi/local/[Circle] Title (Vol. 1)',
    r'C:\Users\me\Mangayomi\local\Title; rm -rf ~',
    '/home/me/Mangayomi/downloads/Manga/Source (JA)/進撃の巨人 \$HOME "x"',
  ];

  group('revealCommand', () {
    test('macOS selects the item in Finder, the path one argument', () {
      for (final path in paths) {
        final command = revealCommand(path, os: 'macos');
        expect(command.executable, 'open');
        expect(command.arguments, ['-R', path]);
      }
    });

    test('Windows selects it in File Explorer, the path one argument', () {
      const path = r'C:\Users\me\Mangayomi\local\[Circle] 進撃の巨人; rm -rf ~';
      final command = revealCommand(path, os: 'windows');
      expect(command.executable, 'explorer.exe');
      expect(command.arguments, ['/select,', path]);
    });

    test('Windows is given backslashes, which explorer needs to select', () {
      // A local folder's path is kept with '/', even on Windows.
      final command = revealCommand(
        'C:/Users/me/Mangayomi/local/[Circle] Title (Vol. 1)',
        os: 'windows',
      );
      expect(command.arguments, [
        '/select,',
        r'C:\Users\me\Mangayomi\local\[Circle] Title (Vol. 1)',
      ]);
    });

    test('Linux opens the folder it lies in, whatever the desktop', () {
      final command = revealCommand(
        '/home/me/Mangayomi/local/[Circle] 進撃の巨人/Chapter 1.cbz',
        os: 'linux',
      );
      expect(command.executable, 'xdg-open');
      expect(command.arguments, ['/home/me/Mangayomi/local/[Circle] 進撃の巨人']);
    });

    test('nothing goes through a shell', () {
      for (final os in ['macos', 'windows', 'linux']) {
        final command = revealCommand(paths.first, os: os);
        expect(
          command.executable,
          isNot(anyOf('sh', 'bash', 'cmd', 'cmd.exe', 'powershell')),
        );
      }
    });
  });

  test('revealLabel names each system\'s file manager', () {
    final l10n = AppLocalizationsEn();
    expect(revealLabel(l10n, os: 'macos'), 'Show in Finder');
    expect(revealLabel(l10n, os: 'windows'), 'Show in File Explorer');
    expect(revealLabel(l10n, os: 'linux'), 'Show in file manager');
  });
}

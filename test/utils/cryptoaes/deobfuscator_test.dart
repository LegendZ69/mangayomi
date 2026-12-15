import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/cryptoaes/deobfuscator.dart';

void main() {
  String run(String input) => Deobfuscator.deobfuscateJsPassword(input);

  test('digits and groups still evaluate', () {
    expect(run('[!+[]+!+[]]+[+[]]'), '20');
  });

  test('a group at the end of the input does not read past it', () {
    expect(run('[!+[]]+(+[])'), '1.');
  });

  test('an unbalanced bracket ends the scan instead of looping', () {
    // Before, -1 from the bracket search restarted the scan at 0 forever.
    expect(run('x=(1+2'), '');
    expect(run('[!+[]]+[+[]'), '1');
    expect(run('(+[])[!+[]'), '.');
  }, timeout: const Timeout(Duration(seconds: 5)));
}

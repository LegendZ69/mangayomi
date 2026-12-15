import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/url_protocol/windows_protocol.dart';

void main() {
  final handler = WindowsProtocolHandler();

  test('the registry key is named after the scheme', () {
    expect(handler.regPrefix('mangayomi'), r'SOFTWARE\Classes\mangayomi');
  });

  test('the command quotes the executable and passes the url as %1', () {
    expect(
      handler.command(r'C:\Program Files\Mangayomi\mangayomi.exe', null),
      r'"C:\Program Files\Mangayomi\mangayomi.exe" "%1"',
    );
  });
}

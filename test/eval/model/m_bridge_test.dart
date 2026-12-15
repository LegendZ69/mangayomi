import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/eval/model/m_bridge.dart';
import 'package:mangayomi/models/manga.dart';

void main() {
  group('MBridge.xpath', () {
    test('a node without the attribute keeps its slot as ""', () {
      expect(
        MBridge.xpath(
          '<a href="/1">a</a><a>b</a><a href="/3">c</a>',
          '//a/@href',
        ),
        ['/1', '', '/3'],
      );
    });
  });

  group('MBridge.parseStatus', () {
    const statusList = [
      {'Ongoing': 0, 'Completed': 1},
    ];

    test('an empty status is unknown, not the first entry', () {
      expect(MBridge.parseStatus('', statusList), Status.unknown);
      expect(MBridge.parseStatus('  ', statusList), Status.unknown);
    });

    test('a status is still matched ignoring case', () {
      expect(MBridge.parseStatus(' completed ', statusList), Status.completed);
    });
  });
}

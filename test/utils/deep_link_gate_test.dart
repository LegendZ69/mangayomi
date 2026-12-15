import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/utils/deep_link_gate.dart';

void main() {
  final link = Uri.parse('mangayomi://add-repo?manga_url=https://e.x/i.json');
  late DateTime now;
  late bool ready;
  late List<Uri> delivered;
  late DeepLinkGate gate;

  setUp(() {
    now = DateTime(2026);
    ready = true;
    delivered = [];
    gate = DeepLinkGate(
      isReady: () => ready,
      deliver: delivered.add,
      now: () => now,
    );
  });

  test('the same link twice in a moment is followed once', () {
    gate.receive(link);
    now = now.add(const Duration(milliseconds: 300));
    gate.receive(link);

    expect(delivered, [link]);
  });

  test('the same link tapped again later is followed again', () {
    // The user cancelled the first dialog, or was offline.
    gate.receive(link);
    now = now.add(const Duration(seconds: 5));
    gate.receive(link);

    expect(delivered, [link, link]);
  });

  test('a link received during the first run is followed once it is over', () {
    ready = false;
    gate.receive(link);
    expect(delivered, isEmpty);

    gate.retry();
    expect(delivered, isEmpty);

    ready = true;
    gate.retry();
    gate.retry();
    expect(delivered, [link]);
  });
}

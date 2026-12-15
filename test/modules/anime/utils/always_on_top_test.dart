import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/anime/utils/always_on_top.dart';

void main() {
  late bool window;
  late List<bool> writes;
  late AlwaysOnTopSession session;

  setUp(() {
    window = false;
    writes = [];
    session = AlwaysOnTopSession(
      read: () async => window,
      write: (value) async {
        writes.add(value);
        window = value;
      },
    );
  });

  test('the pin carries over to the next episode\'s player', () async {
    session.retain(); // episode 1
    await session.setPinned(true);
    session.retain(); // episode 2, opened before episode 1 goes
    expect(await session.pinned, isTrue);

    await session.release(); // episode 1 disposed
    expect(window, isTrue);
    expect(await session.pinned, isTrue);

    await session.release(); // the viewer leaves
    expect(window, isFalse);
    expect(writes, [true, false]);
  });

  test('a window left alone is not written to', () async {
    window = true;
    session.retain();
    expect(await session.pinned, isTrue);
    await session.release();
    expect(writes, isEmpty);
  });

  test('a window that cannot be read is left as it is', () async {
    final failing = AlwaysOnTopSession(
      read: () => Future.error(StateError('no window')),
      write: (value) async => writes.add(value),
    );
    failing.retain();
    expect(await failing.pinned, isFalse);
    await failing.setPinned(true);
    await failing.release();
    expect(writes, [true]);
  });

  test('an extra release does nothing', () async {
    await session.release();
    session.retain();
    await session.setPinned(true);
    await session.release();
    await session.release();
    expect(writes, [true, false]);
  });
}

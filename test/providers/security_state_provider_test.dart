import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/providers/security_state_provider.dart';

/// Auto-sync and scheduled library updates wait for the app to be unlocked.
/// Linux never shows the lock screen, so a lock enabled on a phone and
/// synced or restored there must not leave it locked for good.
void main() {
  test('an app that cannot lock starts unlocked, lock enabled or not', () {
    expect(startsUnlocked(lockEnabled: true, lockSupported: false), isTrue);
    expect(startsUnlocked(lockEnabled: false, lockSupported: false), isTrue);
  });

  test('an app that can lock starts locked only with the lock on', () {
    expect(startsUnlocked(lockEnabled: true, lockSupported: true), isFalse);
    expect(startsUnlocked(lockEnabled: false, lockSupported: true), isTrue);
  });
}

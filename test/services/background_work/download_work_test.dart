import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/background_work/download_work.dart';
import 'package:mangayomi/services/background_work/foreground_service.dart';
import 'package:mangayomi/services/download_manager/download_gate.dart';

/// Isar is never opened here, so any read of a download record throws.
void main() {
  tearDown(() {
    DownloadWork.instance.dispose();
    for (final id in [...scheduledDownloads.value]) {
      unscheduleDownload(id);
    }
  });

  // Without a notification to show, reading every scheduled record on each
  // schedule was pure cost: N squared reads on the UI isolate for a batch.
  test('off Android, downloads are not followed at all', () {
    expect(ForegroundService.isSupported, isFalse);

    expect(DownloadWork.instance.start, returnsNormally);
    expect(() {
      for (var id = 1; id <= 500; id++) {
        scheduleDownload(id);
      }
      for (var id = 1; id <= 500; id++) {
        unscheduleDownload(id);
      }
    }, returnsNormally);
  });
}

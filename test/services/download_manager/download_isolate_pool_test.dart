import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/models/manga.dart';
import 'package:mangayomi/models/page.dart';
import 'package:mangayomi/services/download_manager/download_isolate_pool.dart';
import 'package:mangayomi/services/download_manager/m3u8/models/download.dart';

void fakeWorker(SendPort mainPort) {
  final port = ReceivePort();
  mainPort.send(port.sendPort);
  port.listen((dynamic task) {
    final reply = task.replyPort as SendPort;
    reply.send(DownloadProgress(0, 100, ItemType.anime));
    if (task.taskId != 'blocked') reply.send(DownloadComplete());
  });
}

void brokenWorker(SendPort mainPort) =>
    throw StateError('Test startup failure');

/// Starts as [fakeWorker] does, unless the test has made starting fail. A
/// worker runs in an isolate of its own, so it is told through a file.
File _startFails() =>
    File('${Directory.systemTemp.path}/pool_start_fails_$pid');

void flakyWorker(SendPort mainPort) {
  if (_startFails().existsSync()) throw StateError('Test restart failure');
  fakeWorker(mainPort);
}

void main() {
  test(
    'cancellation during cold worker initialization prevents submission',
    () async {
      final pool = DownloadIsolatePool.forTesting(workerEntryPoint: fakeWorker);
      final cancelled = Completer<Exception>();
      try {
        final submission = pool.submitFileDownload(
          taskId: 'cold',
          pageUrls: [],
          concurrentDownloads: 1,
          itemType: ItemType.anime,
          onProgress: (_) => fail('Cancelled task started'),
          onComplete: () => fail('Cancelled task completed'),
          onError: cancelled.complete,
        );
        pool.cancelTask('cold');
        await submission;
        expect(
          await cancelled.future.timeout(const Duration(seconds: 5)),
          isA<Exception>(),
        );
        expect(pool.pendingTasks, 0);
      } finally {
        pool.dispose();
      }
    },
  );
  test(
    'cancelling active and waiting tasks settles callers and releases worker',
    () async {
      final pool = DownloadIsolatePool.forTesting(workerEntryPoint: fakeWorker);
      final started = Completer<void>();
      final cancelled = Completer<Exception>();
      final queuedCancelled = Completer<Exception>();
      final completed = Completer<void>();
      try {
        final firstInit = pool.initialize();
        expect(identical(firstInit, pool.initialize()), isTrue);
        await firstInit;
        await pool.submitFileDownload(
          taskId: 'blocked',
          pageUrls: [],
          concurrentDownloads: 1,
          itemType: ItemType.anime,
          onProgress: (_) {
            if (!started.isCompleted) started.complete();
          },
          onComplete: () => fail('Cancelled task completed'),
          onError: cancelled.complete,
        );
        await started.future.timeout(const Duration(seconds: 5));
        await pool.submitFileDownload(
          taskId: 'queued',
          pageUrls: [],
          concurrentDownloads: 1,
          itemType: ItemType.anime,
          onProgress: (_) {},
          onComplete: () => fail('Cancelled waiting task completed'),
          onError: queuedCancelled.complete,
        );
        pool.cancelTask('queued');
        expect(
          await queuedCancelled.future.timeout(const Duration(seconds: 5)),
          isA<Exception>(),
        );
        expect(pool.pendingTasks, 0);
        pool.cancelTask('blocked');
        expect(
          await cancelled.future.timeout(const Duration(seconds: 5)),
          isA<Exception>(),
        );
        await pool.submitFileDownload(
          taskId: 'next',
          pageUrls: [],
          concurrentDownloads: 1,
          itemType: ItemType.anime,
          onProgress: (_) {},
          onComplete: completed.complete,
          onError: completed.completeError,
        );
        await completed.future.timeout(const Duration(seconds: 5));
      } finally {
        pool.dispose();
      }
    },
  );

  test(
    'a worker that cannot be started again fails a task, not the pool',
    () async {
      final pool = DownloadIsolatePool.forTesting(
        workerEntryPoint: flakyWorker,
      );
      addTearDown(() {
        if (_startFails().existsSync()) _startFails().deleteSync();
      });
      Future<Object?> run(String taskId) async {
        final settled = Completer<Object?>();
        await pool.submitFileDownload(
          taskId: taskId,
          pageUrls: [],
          concurrentDownloads: 1,
          itemType: ItemType.anime,
          onProgress: (_) {},
          onComplete: () => settled.complete(null),
          onError: settled.complete,
        );
        return settled.future.timeout(const Duration(seconds: 10));
      }

      try {
        final started = Completer<void>();
        final cancelled = Completer<Exception>();
        await pool.submitFileDownload(
          taskId: 'blocked',
          pageUrls: [],
          concurrentDownloads: 1,
          itemType: ItemType.anime,
          onProgress: (_) {
            if (!started.isCompleted) started.complete();
          },
          onComplete: () => fail('Cancelled task completed'),
          onError: cancelled.complete,
        );
        await started.future.timeout(const Duration(seconds: 5));
        _startFails().createSync();
        pool.cancelTask('blocked');
        await cancelled.future.timeout(const Duration(seconds: 5));

        expect(await run('next'), isA<DownloadPoolException>());

        _startFails().deleteSync();
        expect(await run('after'), isNull, reason: 'the slot is still there');
      } finally {
        pool.dispose();
      }
    },
  );

  test('a page is published under its own name only once complete', () async {
    // What a retry skips is whatever it finds under the page's name, so
    // nothing may be written there until the page is whole.
    final dir = await Directory.systemTemp.createTemp('pool_page');
    addTearDown(() => dir.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3];
    server.listen((request) {
      request.response
        ..add(png)
        ..close();
    });
    DownloadIsolatePool.configureForTesting();
    addTearDown(() => DownloadIsolatePool.instance.dispose());
    final done = Completer<void>();
    await DownloadIsolatePool.instance.submitFileDownload(
      taskId: 'page',
      pageUrls: [
        PageUrl(
          'http://127.0.0.1:${server.port}/1',
          fileName: '${dir.path}/0001',
        ),
      ],
      concurrentDownloads: 1,
      itemType: ItemType.manga,
      onProgress: (_) {},
      onComplete: done.complete,
      onError: done.completeError,
    );
    await done.future.timeout(const Duration(seconds: 10));

    expect(dir.listSync().map((e) => e.uri.pathSegments.last), ['0001.png']);
    expect(await File('${dir.path}/0001.png').readAsBytes(), png);
  });

  test('worker startup errors surface instead of hanging forever', () async {
    final pool = DownloadIsolatePool.forTesting(workerEntryPoint: brokenWorker);
    try {
      await expectLater(
        pool.initialize().timeout(const Duration(seconds: 5)),
        throwsA(isA<DownloadPoolException>()),
      );
      // Initialization failure is retryable, not a cached failed Future.
      await expectLater(
        pool.initialize().timeout(const Duration(seconds: 5)),
        throwsA(isA<DownloadPoolException>()),
      );
    } finally {
      pool.dispose();
    }
  });
}

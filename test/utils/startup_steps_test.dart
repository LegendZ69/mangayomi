import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/utils/startup_steps.dart';

void main() {
  setUp(CrashReports.resetForTest);
  tearDown(CrashReports.resetForTest);

  test('a step that fails does not keep the later ones from running', () async {
    final ran = <String>[];

    await runStartupSteps([
      (
        'logger',
        () async {
          ran.add('logger');
          // As a log file in a folder the app may not write to yet.
          throw const PathAccessException('logs.txt', OSError('denied', 13));
        },
      ),
      ('discord', () async => ran.add('discord')),
      ('webview server', () async => ran.add('webview server')),
    ]);

    expect(ran, ['logger', 'discord', 'webview server']);
    expect(CrashReports.latest?.source, 'startup: logger');
  });

  test('runs the steps one after the other', () async {
    final ran = <String>[];

    await runStartupSteps([
      (
        'slow',
        () async {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          ran.add('slow');
        },
      ),
      ('next', () async => ran.add('next')),
    ]);

    expect(ran, ['slow', 'next']);
  });
}

import 'dart:io';

import 'package:campuscore_app/platform/about/about_models.dart';
import 'package:campuscore_app/platform/notification_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

/// AP-09 performance budget gate run by the CI `perf-budget` job.
///
/// Budgets come from `docs/engineering/PERF_BUDGET.md`:
/// * 2 GB Android profile: resident memory stays below 2 GiB in the test host.
/// * Older PC profile: core platform operations stay inside generous wall-clock
///   budgets so a regression fails the build without device-specific flakes.
void main() {
  test('2 GB Android profile: test host resident memory stays under 2 GiB', () {
    const budgetBytes = 2 * 1024 * 1024 * 1024;
    expect(
      ProcessInfo.currentRss,
      lessThan(budgetBytes),
      reason: 'memory budget regression: ${ProcessInfo.currentRss} bytes used',
    );
  });

  test('older PC profile: 10k notification decisions stay under 250 ms', () {
    final prefs = NotificationPreferences.defaults.copyWith(
      quietHoursEnabled: true,
      quietStartMinutes: 22 * 60,
      quietEndMinutes: 6 * 60,
    );
    final at = DateTime.utc(2026, 12, 31, 12);
    final watch = Stopwatch()..start();
    var allowed = 0;
    for (var i = 0; i < 10000; i++) {
      if (prefs.allows(NotificationCategory.fees, at)) allowed++;
    }
    watch.stop();
    expect(allowed, 10000);
    expect(
      watch.elapsedMilliseconds,
      lessThanOrEqualTo(250),
      reason: 'notification preference budget regressed',
    );
  });

  test('older PC profile: 1000 About summaries stay under 500 ms', () {
    final info = AboutInfo(
      build: const AppBuildInfo(),
      trial: AboutTrialInfo(
        state: AboutTrialState.active,
        mode: 'read_write',
        endsAt: DateTime.utc(2027, 1, 14),
        graceDays: 3,
        daysLeft: 12,
        version: 3,
      ),
      update: const AboutUpdateInfo(
        status: AboutUpdateStatus.upToDate,
        currentVersion: '9.0.0',
      ),
      health: const AboutWorkspaceHealthInfo(
        level: AboutWorkspaceHealth.healthy,
        databaseOk: true,
      ),
    );
    final watch = Stopwatch()..start();
    for (var i = 0; i < 1000; i++) {
      expect(info.summaryText, isNotEmpty);
    }
    watch.stop();
    expect(
      watch.elapsedMilliseconds,
      lessThanOrEqualTo(500),
      reason: 'About summary budget regressed',
    );
  });
}

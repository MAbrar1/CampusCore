/// One burst of replay work that starts at [notBefore].
class ReplayBatch {
  const ReplayBatch({required this.sequence, required this.count, required this.notBefore});

  /// Zero-based order of the batch.
  final int sequence;
  final int count;

  /// Earliest time this batch may start, relative to the first batch.
  final Duration notBefore;
}

/// A deterministic replay plan: the number of batches, the size of each and the
/// wait before each one. It never sleeps, so a 10k-operation simulation is fast
/// and testable.
class ReplayPlan {
  const ReplayPlan({required this.total, required this.batches, required this.window});

  final int total;
  final List<ReplayBatch> batches;
  final Duration window;

  /// Time from the first batch to the start of the last one.
  Duration get span =>
      batches.isEmpty ? Duration.zero : batches.last.notBefore;

  /// The largest number of operations started in any one window.
  int get peakPerWindow {
    var peak = 0;
    for (var i = 0; i < batches.length; i++) {
      var count = 0;
      for (var j = i; j < batches.length; j++) {
        if (batches[j].notBefore - batches[i].notBefore < window) {
          count += batches[j].count;
        } else {
          break;
        }
      }
      if (count > peak) peak = count;
    }
    return peak;
  }
}

/// Rate-limits replay so a long outage cannot flood the server (W-11).
///
/// The cap is per fixed window. Every window starts at the same offset, so the
/// plan is stable and cannot drift. A caller that follows the plan never sends
/// more than [maxPerWindow] operations inside [window].
class ReplayRateLimiter {
  ReplayRateLimiter({
    required this.maxPerWindow,
    this.window = const Duration(minutes: 1),
  }) {
    if (maxPerWindow < 1) {
      throw ArgumentError.value(maxPerWindow, 'maxPerWindow', 'must be >= 1');
    }
    if (window <= Duration.zero) {
      throw ArgumentError.value(window, 'window', 'must be positive');
    }
  }

  final int maxPerWindow;
  final Duration window;

  /// Splits [total] operations into batches of at most [maxPerWindow].
  ///
  /// The first batch starts at zero. Each later batch waits one whole window,
  /// which keeps the server inside the limit even when a whole batch is sent at
  /// the start of its window.
  ReplayPlan plan(int total) {
    if (total < 0) {
      throw ArgumentError.value(total, 'total', 'must be >= 0');
    }
    final batches = <ReplayBatch>[];
    var remaining = total;
    var sequence = 0;
    while (remaining > 0) {
      final count = remaining < maxPerWindow ? remaining : maxPerWindow;
      batches.add(ReplayBatch(
        sequence: sequence,
        count: count,
        notBefore: window * sequence,
      ));
      remaining -= count;
      sequence++;
    }
    return ReplayPlan(
      total: total,
      batches: List<ReplayBatch>.unmodifiable(batches),
      window: window,
    );
  }
}

import 'package:flutter/widgets.dart';

/// Sync state shown in the shell header.
///
/// The four visible states are the ones the blueprint requires (UI_UX_BLUEPRINT §8):
/// synced, syncing, offline with a queue size, and review needed. `Saved locally` is not
/// `Paid`, so no state here ever implies server acknowledgement.
enum SyncState { synced, syncing, offline, reviewNeeded }

@immutable
class SyncSnapshot {
  const SyncSnapshot({
    this.state = SyncState.synced,
    this.pendingCount = 0,
    this.lastCloudContact,
  });

  final SyncState state;
  final int pendingCount;
  final DateTime? lastCloudContact;

  SyncSnapshot copyWith({SyncState? state, int? pendingCount, DateTime? lastCloudContact}) =>
      SyncSnapshot(
        state: state ?? this.state,
        pendingCount: pendingCount ?? this.pendingCount,
        lastCloudContact: lastCloudContact ?? this.lastCloudContact,
      );
}

/// Stub provider for the header chip.
///
/// SYN-01 (outbox) and SYN-04 (conflict queue) replace the notifier behind this scope
/// with the real local outbox. Nothing subscribes to a server yet, so the default is an
/// explicit "synced, nothing pending" rather than an invented queue size.
class SyncStatusScope extends InheritedNotifier<ValueNotifier<SyncSnapshot>> {
  const SyncStatusScope({super.key, required ValueNotifier<SyncSnapshot> super.notifier, required super.child});

  static SyncSnapshot of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SyncStatusScope>();
    return scope?.notifier?.value ?? const SyncSnapshot();
  }
}

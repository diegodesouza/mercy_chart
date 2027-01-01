import 'package:flutter/foundation.dart';

/// Visual states for the chart screen sync indicator (MC-049).
enum SyncIndicatorStatus {
  /// Not signed in — gray circle.
  offline,

  /// Sync service is unavailable — red cloud-off icon.
  unavailable,

  /// Signed in but writes are queued or the connection is still syncing —
  /// yellow clock.
  pending,

  /// Connected and every write has been uploaded — green checkmark.
  synced,
}

/// Immutable snapshot rendered by the sync status indicator.
@immutable
class SyncIndicatorState {
  const SyncIndicatorState({required this.status, this.pendingChanges = 0});

  const SyncIndicatorState.offline()
    : status = SyncIndicatorStatus.offline,
      pendingChanges = 0;

  const SyncIndicatorState.unavailable()
    : status = SyncIndicatorStatus.unavailable,
      pendingChanges = 0;

  const SyncIndicatorState.pending(this.pendingChanges)
    : status = SyncIndicatorStatus.pending;

  const SyncIndicatorState.synced()
    : status = SyncIndicatorStatus.synced,
      pendingChanges = 0;

  final SyncIndicatorStatus status;
  final int pendingChanges;

  /// Tooltip copy required by MC-049.
  String get tooltip => switch (status) {
    SyncIndicatorStatus.offline => 'Not signed in',
    SyncIndicatorStatus.unavailable => 'Sync unavailable',
    SyncIndicatorStatus.synced => 'All changes synced',
    SyncIndicatorStatus.pending =>
      pendingChanges == 1
          ? '1 change pending'
          : '$pendingChanges changes pending',
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is SyncIndicatorState &&
            other.status == status &&
            other.pendingChanges == pendingChanges;
  }

  @override
  int get hashCode => Object.hash(status, pendingChanges);

  @override
  String toString() =>
      'SyncIndicatorState(status: $status, pending: $pendingChanges)';
}

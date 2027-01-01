import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../data/powersync/powersync_providers.dart';
import '../../../../data/powersync/sync_indicator_state.dart';
import '../../../core/state/auth_controller.dart';

/// Top-right chart sync status indicator (MC-049).
///
/// - green check: connected and all changes uploaded;
/// - yellow clock: signed in but offline/syncing or changes queued;
/// - red cloud: the sync service is unavailable;
/// - gray circle: not signed in.
///
/// Tapping shows the current sync status.
class SyncStatusIndicator extends ConsumerWidget {
  const SyncStatusIndicator({super.key});

  static const Color syncedColor = Color(0xFF2E7D32);
  static const Color pendingColor = Color(0xFFF9A825);
  static const Color unavailableColor = Color(0xFFB3261E);
  static const Color offlineColor = Color(0xFF9E9E9E);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(
      authControllerProvider.select((state) => state.isSignedIn),
    );
    final state = _resolveState(ref, signedIn);

    final (IconData icon, Color color, double size) = switch (state.status) {
      SyncIndicatorStatus.synced => (Icons.check_circle, syncedColor, 22),
      SyncIndicatorStatus.unavailable => (
        Icons.cloud_off,
        unavailableColor,
        22,
      ),
      SyncIndicatorStatus.pending => (Icons.access_time, pendingColor, 22),
      SyncIndicatorStatus.offline => (Icons.circle, offlineColor, 14),
    };

    return Tooltip(
      message: state.tooltip,
      triggerMode: TooltipTriggerMode.tap,
      child: Semantics(
        button: true,
        label: state.tooltip,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Center(
            child: Icon(
              icon,
              key: ValueKey('sync-status-${state.status.name}'),
              size: size,
              color: color,
            ),
          ),
        ),
      ),
    );
  }

  SyncIndicatorState _resolveState(WidgetRef ref, bool signedIn) {
    // The stream provider emits from the PowerSync service when present.
    final async = ref.watch(syncIndicatorStreamProvider);
    if (!signedIn) {
      return const SyncIndicatorState.offline();
    }
    if (async.hasError) {
      return const SyncIndicatorState.unavailable();
    }
    final state = async.value;
    if (state == null) {
      return const SyncIndicatorState.unavailable();
    }
    if (state.status == SyncIndicatorStatus.offline) {
      // Signed-in offline launches still queue writes; they are never gray.
      return SyncIndicatorState.pending(state.pendingChanges);
    }
    return state;
  }
}

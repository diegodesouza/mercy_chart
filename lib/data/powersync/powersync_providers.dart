// powersync_providers.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:powersync/powersync.dart';

import 'powersync_service.dart';
import 'sync_indicator_state.dart';

/// The single [PowerSyncService] for the app lifetime.
///
/// Overridden in `main.dart` with the initialized service. Tests that do not
/// exercise sync can leave it as `null`; controllers then use the legacy
/// storage path. The app always overrides it, including offline launches
/// (where the local SQLite database is still initialized, just not connected).
final powerSyncServiceProvider = Provider<PowerSyncService?>((ref) => null);

/// Singleton [PowerSyncDatabase] managed by [PowerSyncService].
final powerSyncDatabaseProvider = Provider<PowerSyncDatabase?>((ref) {
  return ref.watch(powerSyncServiceProvider)?.database;
});

/// Reactive sync indicator state emitted by the service.
final syncIndicatorStreamProvider = StreamProvider<SyncIndicatorState>((ref) {
  final service = ref.watch(powerSyncServiceProvider);
  if (service == null) {
    return const Stream<SyncIndicatorState>.empty();
  }
  return service.syncIndicatorStream();
});

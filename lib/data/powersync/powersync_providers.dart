// powersync_providers.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_config.dart';
import 'powersync_service.dart';
import 'sync_indicator_state.dart';

/// Build-time configuration shared by authentication and sync.
final appConfigProvider = Provider<AppConfig>((ref) => const AppConfig());

/// Supabase Auth remains available even when the local PowerSync database
/// cannot be opened.
final supabaseClientProvider = Provider<SupabaseClient?>((ref) => null);

/// The single [PowerSyncService] for the app lifetime.
///
/// Overridden in `main.dart` with the initialized service. Tests that do not
/// exercise PowerSync can leave it as `null` and use standalone storage. The
/// app initializes the local database even when offline.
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

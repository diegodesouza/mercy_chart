// data/powersync/backend_write_executor.dart
import 'package:supabase_flutter/supabase_flutter.dart';

/// Low-level PostgREST write executor used by [SupabaseMutationUploader].
///
/// Abstracting this keeps the uploader testable without a live Supabase
/// project.
abstract interface class BackendWriteExecutor {
  Future<void> insert(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  });

  Future<void> update(
    String table,
    Map<String, dynamic> values,
    String id, {
    String idColumn = 'id',
  });

  Future<void> delete(String table, String id, {String idColumn = 'id'});
}

/// Applies writes to Supabase through PostgREST. RLS on Supabase remains the
/// single authorization boundary.
class SupabaseWriteExecutor implements BackendWriteExecutor {
  const SupabaseWriteExecutor(this._client);

  final SupabaseClient _client;

  @override
  Future<void> insert(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
  }) async {
    await _client.from(table).upsert(values, onConflict: onConflict).select();
  }

  @override
  Future<void> update(
    String table,
    Map<String, dynamic> values,
    String id, {
    String idColumn = 'id',
  }) async {
    await _client.from(table).update(values).eq(idColumn, id).select();
  }

  @override
  Future<void> delete(String table, String id, {String idColumn = 'id'}) async {
    await _client.from(table).delete().eq(idColumn, id);
  }
}

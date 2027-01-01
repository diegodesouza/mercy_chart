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
    bool ignoreDuplicates = false,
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

  // Writes intentionally omit `.select()` (PostgREST
  // `return=representation`). The uploader only needs an acknowledgement, and
  // requesting the written row back makes RLS evaluate the SELECT policy on
  // `INSERT/UPDATE ... RETURNING`; membership bootstrap must succeed before a
  // `family_members` row exists for `is_family_member()` to see.
  @override
  Future<void> insert(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
    bool ignoreDuplicates = false,
  }) async {
    if (table == 'family_members' && ignoreDuplicates) {
      // Plain INSERT avoids PostgREST's ON CONFLICT path, which evaluates the
      // SELECT policy before the first membership row exists. Preserve
      // ignore-duplicates semantics when a retry hits the unique constraint.
      try {
        await _client.from(table).insert(values);
      } on PostgrestException catch (error) {
        if (error.code == '23505') return;
        rethrow;
      }
      return;
    }
    await _client
        .from(table)
        .upsert(
          values,
          onConflict: onConflict,
          ignoreDuplicates: ignoreDuplicates,
        );
  }

  @override
  Future<void> update(
    String table,
    Map<String, dynamic> values,
    String id, {
    String idColumn = 'id',
  }) async {
    await _client.from(table).update(values).eq(idColumn, id);
  }

  @override
  Future<void> delete(String table, String id, {String idColumn = 'id'}) async {
    await _client.from(table).delete().eq(idColumn, id);
  }
}

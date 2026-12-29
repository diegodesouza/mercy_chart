import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend_write_executor.dart';

/// Uploads queued PowerSync CRUD mutations to Supabase via PostgREST.
class SupabaseMutationUploader implements MutationUploader {
  SupabaseMutationUploader(this._writer);

  final BackendWriteExecutor _writer;

  /// Placeholder family ID for pre-auth local-only rows; never valid in Supabase.
  static const String _localOfflineFamilyId =
      '00000000-0000-4000-8000-000000000001';

  static const Set<String> _allowedTables = {
    'families',
    'family_members',
    'children',
    'prizes',
    'x_marks',
    'chart_state',
    'invites',
  };

  /// SQLite stores booleans as `0`/`1` integers; Postgres expects booleans.
  static const Map<String, Set<String>> _booleanColumnsByTable = {
    'children': {'prize_claimed_this_cycle'},
    'prizes': {'is_active'},
    'x_marks': {'prize_awarded'},
  };

  @override
  Future<void> upload(PowerSyncDatabase db, Future<void> abortSignal) async {
    await uploadQueuedChanges(db);
  }

  /// Drains the next pending transaction from [db]'s local CRUD queue.
  Future<bool> uploadQueuedChanges(PowerSyncDatabase db) async {
    final tx = await db.getNextCrudTransaction();
    if (tx == null) {
      return false;
    }
    developer.log(
      'Uploading PowerSync tx #${tx.transactionId} (${tx.crud.length} ops)',
      name: 'MercyChart.PowerSync',
    );
    await uploadEntries(tx.crud);
    await tx.complete();
    return true;
  }

  /// Drains every pending transaction currently in [db]'s local CRUD queue.
  Future<void> drainAllQueuedChanges(PowerSyncDatabase db) async {
    while (await uploadQueuedChanges(db)) {}
  }

  /// Uploads a batch of [CrudEntry] rows to Supabase.
  ///
  /// RLS/permission rejections are logged and skipped so a single unauthorized
  /// row cannot wedge the upload queue; network and other PostgREST errors are
  /// logged and rethrown so PowerSync retries with backoff.
  Future<void> uploadEntries(Iterable<CrudEntry> entries) async {
    for (final op in entries) {
      if (!_allowedTables.contains(op.table)) {
        continue;
      }
      final values = normalizeRow(op.table, op.opData, id: op.id);
      if (values['family_id'] == _localOfflineFamilyId ||
          (op.table == 'families' && op.id == _localOfflineFamilyId)) {
        developer.log(
          'Skipping local-only offline op ${op.op.name} ${op.table}(${op.id})',
          name: 'MercyChart.PowerSync',
        );
        continue;
      }
      try {
        switch (op.op) {
          case UpdateType.put:
            await _writer.insert(op.table, values);
          case UpdateType.patch:
            await _writer.update(op.table, values, op.id);
          case UpdateType.delete:
            await _writer.delete(op.table, op.id);
        }
        developer.log(
          'Uploaded ${op.op.name} ${op.table}(${op.id})',
          name: 'MercyChart.PowerSync',
        );
      } on PostgrestException catch (e) {
        if (isRlsOrPermissionError(e)) {
          developer.log(
            'SKIPPED RLS/permission error on ${op.op.name} ${op.table}(${op.id}): '
            '[${e.code}] ${e.message}',
            name: 'MercyChart.PowerSync',
          );
          continue;
        }
        developer.log(
          'Upload FAILED on ${op.op.name} ${op.table}(${op.id}): '
          '[${e.code}] ${e.message} (details: ${e.details})',
          name: 'MercyChart.PowerSync',
        );
        rethrow;
      } on Object catch (e) {
        developer.log(
          'Upload ERROR on ${op.op.name} ${op.table}(${op.id}): $e',
          name: 'MercyChart.PowerSync',
        );
        rethrow;
      }
    }
  }

  /// Converts SQLite integer boolean columns (`0`/`1`) into Dart booleans
  /// compatible with Postgres `boolean` columns via PostgREST.
  @visibleForTesting
  static Map<String, dynamic> normalizeRow(
    String table,
    Map<String, dynamic>? opData, {
    required String id,
  }) {
    final values = <String, dynamic>{...?opData, 'id': id};
    final boolColumns = _booleanColumnsByTable[table];
    if (boolColumns != null) {
      for (final column in boolColumns) {
        if (!values.containsKey(column)) {
          continue;
        }
        final raw = values[column];
        if (raw is num) {
          values[column] = raw != 0;
        }
      }
    }
    return values;
  }

  /// Returns whether [error] represents a Postgres RLS or permission denial.
  static bool isRlsOrPermissionError(PostgrestException error) {
    final code = error.code?.toString() ?? '';
    if (code == '42501' || code == 'PGRST301') {
      return true;
    }
    final message = error.message.toLowerCase();
    return message.contains('row-level security') ||
        message.contains('permission denied');
  }
}

import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend_write_executor.dart';

/// Uploads queued PowerSync CRUD mutations to Supabase via PostgREST.
class SupabaseMutationUploader implements MutationUploader {
  SupabaseMutationUploader(this._writer);

  final BackendWriteExecutor _writer;
  Future<void>? _uploadChain;

  /// Local-only preference key recording permanently rejected mutations.
  static const String deadLetterPreferenceKey = 'sync_dead_letters_v1';
  static const int _maxDeadLetters = 100;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final previous = _uploadChain ?? Future<void>.value();
    final result = previous.then((_) => action());
    _uploadChain = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> _uploadOne(PowerSyncDatabase db) async {
    final tx = await db.getNextCrudTransaction();
    if (tx == null) {
      return false;
    }
    developer.log(
      'Uploading PowerSync tx #${tx.transactionId} (${tx.crud.length} ops)',
      name: 'MercyChart.PowerSync',
    );
    await uploadEntries(tx.crud, database: db);
    await tx.complete();
    return true;
  }

  @override
  Future<void> upload(PowerSyncDatabase db, Future<void> abortSignal) async {
    await _serialized(() => _uploadOne(db));
  }

  /// Drains the next pending transaction from [db]'s local CRUD queue.
  Future<bool> uploadQueuedChanges(PowerSyncDatabase db) async {
    return _serialized(() => _uploadOne(db));
  }

  /// Drains every pending transaction currently in [db]'s local CRUD queue.
  Future<void> drainAllQueuedChanges(PowerSyncDatabase db) async {
    await _serialized(() async {
      while (await _uploadOne(db)) {}
    });
  }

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

  static const Set<String> _childDependentTables = {
    'prizes',
    'x_marks',
    'chart_state',
  };

  /// SQLite stores booleans as `0`/`1` integers; Postgres expects booleans.
  static const Map<String, Set<String>> _booleanColumnsByTable = {
    'children': {'prize_claimed_this_cycle'},
    'prizes': {'is_active'},
    'x_marks': {'prize_awarded'},
  };

  /// Uploads a batch of [CrudEntry] rows to Supabase.
  ///
  /// Local-only guest rows and permanently rejected RLS/permission mutations
  /// are skipped so they cannot wedge later transactions. Rejected mutations
  /// are recorded in [deadLetterPreferenceKey] when [database] is provided.
  /// Network errors and other PostgREST failures are rethrown so PowerSync
  /// retries with backoff.
  Future<void> uploadEntries(
    Iterable<CrudEntry> entries, {
    PowerSyncDatabase? database,
  }) async {
    final sentinelChildIds = <String>{};
    for (final op in entries) {
      if (!_allowedTables.contains(op.table)) {
        continue;
      }
      final values = normalizeRow(op.table, op.opData, id: op.id);
      if (await _isLocalOfflineOnly(op, values, database, sentinelChildIds)) {
        developer.log(
          'Skipping local-only offline op ${op.op.name} ${op.table}(${op.id})',
          name: 'MercyChart.PowerSync',
        );
        continue;
      }
      try {
        switch (op.op) {
          case UpdateType.put:
            await _writer.insert(
              op.table,
              values,
              onConflict: op.table == 'family_members'
                  ? 'family_id,user_id'
                  : null,
              ignoreDuplicates: op.table == 'family_members',
            );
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
            'Upload REJECTED by RLS on ${op.op.name} ${op.table}(${op.id}); '
            'dead-lettering: [${e.code}] ${e.message} (details: ${e.details})',
            name: 'MercyChart.PowerSync',
            error: e,
          );
          if (database != null) {
            try {
              await _recordDeadLetter(database, op, values, e);
            } on Object catch (deadLetterError, stackTrace) {
              developer.log(
                'Could not persist dead-lettered mutation: $deadLetterError',
                name: 'MercyChart.PowerSync',
                error: deadLetterError,
                stackTrace: stackTrace,
              );
            }
          }
          continue;
        }
        developer.log(
          'Upload FAILED on ${op.op.name} ${op.table}(${op.id}): '
          '[${e.code}] ${e.message} (details: ${e.details})',
          name: 'MercyChart.PowerSync',
          error: e,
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

  Future<bool> _isLocalOfflineOnly(
    CrudEntry op,
    Map<String, dynamic> values,
    PowerSyncDatabase? database,
    Set<String> sentinelChildIds,
  ) async {
    if (values['family_id'] == _localOfflineFamilyId ||
        (op.table == 'families' && op.id == _localOfflineFamilyId)) {
      if (op.table == 'children') {
        sentinelChildIds.add(op.id);
      }
      return true;
    }

    if (op.table == 'children') {
      if (sentinelChildIds.contains(op.id)) return true;
      if (database == null) return false;
      final familyId = await _lookupField(
        database,
        'children',
        'family_id',
        op.id,
      );
      if (familyId == _localOfflineFamilyId) {
        sentinelChildIds.add(op.id);
        return true;
      }
      return false;
    }

    if (_childDependentTables.contains(op.table)) {
      var childId = values['child_id'] as String?;
      if (childId == null && database != null) {
        childId = await _lookupField(database, op.table, 'child_id', op.id);
      }
      if (childId == null) return false;
      if (sentinelChildIds.contains(childId)) return true;
      if (database == null) return false;
      final rows = await database.getAll(
        'SELECT family_id FROM children WHERE id = ? LIMIT 1',
        [childId],
      );
      if (rows.isEmpty) {
        // A new dependent row whose child no longer exists locally (for
        // example an orphaned guest write) can never upload with valid FK/RLS.
        return op.op == UpdateType.put;
      }
      if (rows.first['family_id'] == _localOfflineFamilyId) {
        sentinelChildIds.add(childId);
        return true;
      }
      return false;
    }

    if ((op.table == 'family_members' || op.table == 'invites') &&
        values['family_id'] == null &&
        database != null) {
      final familyId = await _lookupField(
        database,
        op.table,
        'family_id',
        op.id,
      );
      return familyId == _localOfflineFamilyId;
    }

    return false;
  }

  Future<String?> _lookupField(
    PowerSyncDatabase database,
    String table,
    String field,
    String id,
  ) async {
    final rows = await database.getAll(
      'SELECT $field FROM "$table" WHERE id = ? LIMIT 1',
      [id],
    );
    if (rows.isEmpty) return null;
    return rows.first[field]?.toString();
  }

  Future<void> _recordDeadLetter(
    PowerSyncDatabase database,
    CrudEntry op,
    Map<String, dynamic> values,
    PostgrestException error,
  ) async {
    final deadLetter = <String, Object?>{
      'table': op.table,
      'op': op.op.toJson(),
      'id': op.id,
      'values': values,
      'code': error.code,
      'message': error.message,
      'rejected_at': DateTime.now().toUtc().toIso8601String(),
    };
    await database.writeTransaction((tx) async {
      final rows = await tx.getAll(
        'SELECT value FROM local_preferences WHERE key = ?',
        [deadLetterPreferenceKey],
      );
      final entries = <dynamic>[];
      if (rows.isNotEmpty) {
        final raw = rows.first['value'];
        if (raw is String && raw.isNotEmpty) {
          try {
            final decoded = jsonDecode(raw);
            if (decoded is List) entries.addAll(decoded);
          } on FormatException {
            // Ignore a corrupt dead-letter log and replace it below.
          }
        }
      }
      entries.add(deadLetter);
      final retained = entries.length > _maxDeadLetters
          ? entries.sublist(entries.length - _maxDeadLetters)
          : entries;
      final encoded = jsonEncode(retained);
      if (rows.isEmpty) {
        await tx.execute(
          'INSERT INTO local_preferences(id, key, value) VALUES (?, ?, ?)',
          [deadLetterPreferenceKey, deadLetterPreferenceKey, encoded],
        );
      } else {
        await tx.execute(
          'UPDATE local_preferences SET value = ? WHERE key = ?',
          [encoded, deadLetterPreferenceKey],
        );
      }
    });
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

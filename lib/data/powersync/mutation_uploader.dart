// mutation_uploader.dart
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'backend_write_executor.dart'; // your existing SupabaseWriteExecutor

class SupabaseMutationUploader implements MutationUploader {
  SupabaseMutationUploader(this._writer);
  final BackendWriteExecutor _writer;

  static const _allowedTables = {
    'families', 'family_members', 'children',
    'prizes', 'x_marks', 'chart_state', 'invites',
  };

  @override
  Future<void> upload(PowerSyncDatabase db, Future<void> abortSignal) async {
    final tx = await db.getNextCrudTransaction();
    if (tx == null) return;
    for (final op in tx.crud) {
      if (!_allowedTables.contains(op.table)) continue;
      final values = <String, dynamic>{...?op.opData, 'id': op.id};
      try {
        switch (op.op) {
          case UpdateType.put:
            await _writer.insert(op.table, values);
          case UpdateType.patch:
            await _writer.update(op.table, values, op.id);
          case UpdateType.delete:
            await _writer.delete(op.table, op.id);
        }
      } on PostgrestException catch (e) {
        if (_isRlsError(e)) continue;
        rethrow;
      }
    }
    await tx.complete();
  }   

  static bool _isRlsError(PostgrestException e) {
    final code = e.code?.toString() ?? '';
    if (code == '42501' || code == 'PGRST301') return true;
    return e.message.toLowerCase().contains('row-level security') ||
        e.message.toLowerCase().contains('permission denied');
  }
}   
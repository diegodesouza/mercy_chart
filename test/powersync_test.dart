import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/data/powersync/app_config.dart';
import 'package:mercy_chart/data/powersync/backend_write_executor.dart';
import 'package:mercy_chart/data/powersync/mutation_uploader.dart';
import 'package:mercy_chart/data/powersync/powersync_providers.dart';
import 'package:mercy_chart/data/powersync/powersync_schema.dart';
import 'package:mercy_chart/data/powersync/powersync_service.dart';
import 'package:mercy_chart/data/powersync/sync_indicator_state.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/models/x_mark.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:mercy_chart/domain/services/family_service.dart';
import 'package:mercy_chart/ui/core/state/auth_controller.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:mercy_chart/ui/core/state/family_controller.dart';
import 'package:powersync/powersync.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthClientOptions, PostgrestException, SupabaseClient;

class _WriteCall {
  const _WriteCall({
    required this.op,
    required this.table,
    required this.id,
    required this.idColumn,
    this.onConflict,
    this.ignoreDuplicates = false,
    this.values,
  });

  final String op;
  final String table;
  final String id;
  final String idColumn;
  final String? onConflict;
  final bool ignoreDuplicates;
  final Map<String, dynamic>? values;

  String get key => '$op $table';
}

/// In-memory PostgREST stand-in for connector tests.
class _RecordingWriter implements BackendWriteExecutor {
  final List<_WriteCall> calls = [];
  final Set<String> failWithRls = {};
  final Set<String> throwNetwork = {};
  final Set<String> throwOtherPostgrest = {};

  void _maybeFail(String op, String table) {
    final key = '$op $table';
    if (throwNetwork.contains(key)) {
      throw const SocketException('offline');
    }
    if (failWithRls.contains(key)) {
      throw const PostgrestException(
        message: 'new row violates row-level security policy',
        code: '42501',
      );
    }
    if (throwOtherPostgrest.contains(key)) {
      throw const PostgrestException(
        message: 'insert or update violates foreign key constraint',
        code: '23503',
      );
    }
  }

  @override
  Future<void> insert(
    String table,
    Map<String, dynamic> values, {
    String? onConflict,
    bool ignoreDuplicates = false,
  }) async {
    _maybeFail('insert', table);
    calls.add(
      _WriteCall(
        op: 'insert',
        table: table,
        id: (values['id'] ?? values['child_id'] ?? '').toString(),
        idColumn: 'id',
        onConflict: onConflict,
        ignoreDuplicates: ignoreDuplicates,
        values: Map<String, dynamic>.from(values),
      ),
    );
  }

  @override
  Future<void> update(
    String table,
    Map<String, dynamic> values,
    String id, {
    String idColumn = 'id',
  }) async {
    _maybeFail('update', table);
    calls.add(
      _WriteCall(
        op: 'update',
        table: table,
        id: id,
        idColumn: idColumn,
        values: Map<String, dynamic>.from(values),
      ),
    );
  }

  @override
  Future<void> delete(String table, String id, {String idColumn = 'id'}) async {
    _maybeFail('delete', table);
    calls.add(
      _WriteCall(op: 'delete', table: table, id: id, idColumn: idColumn),
    );
  }
}

class _Harness {
  _Harness({
    required this.directory,
    required this.database,
    required this.service,
  });

  final Directory directory;
  final PowerSyncDatabase database;
  final PowerSyncService service;

  Future<void> dispose() async {
    await service.dispose();
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
    }
  }
}

Future<_Harness> _openHarness({
  AppConfig config = const AppConfig(),
  SupabaseClient? supabaseClient,
  Future<void> Function(ConnectRequest request)? connectOverride,
}) async {
  final directory = await Directory.systemTemp.createTemp('mercy_chart_ps_');
  final database = PowerSyncDatabase(
    schema: mercyChartSchema,
    path: '${directory.path}/test.sqlite',
  );
  await database.initialize();
  final service = PowerSyncService.forTesting(
    database: database,
    config: config,
    supabaseClient: supabaseClient,
    connectOverride: connectOverride,
  );
  return _Harness(directory: directory, database: database, service: service);
}

Future<void> _settle([int milliseconds = 120]) async {
  await Future<void>.delayed(Duration(milliseconds: milliseconds));
}

const _familyId = 'family-1';
const _ownerId = 'owner-1';
const _childId = 'child-1';

Future<void> _seedFamily(
  _Harness h, {
  String familyId = _familyId,
  String ownerId = _ownerId,
  bool seedChild = true,
  int xCount = 0,
}) async {
  final db = h.database;
  await db.execute(
    'INSERT INTO families(id, name, owner_id, created_at) '
    'VALUES (?, ?, ?, ?)',
    [familyId, 'Test Family', ownerId, '2026-01-01T00:00:00.000Z'],
  );
  await db.execute(
    'INSERT INTO family_members(id, family_id, user_id, role, joined_at) '
    'VALUES (?, ?, ?, ?, ?)',
    ['member-$ownerId', familyId, ownerId, 'owner', '2026-01-01T00:00:00.000Z'],
  );
  if (seedChild) {
    await db.execute(
      'INSERT INTO children('
      'id, family_id, name, avatar_url, created_at, avatar_emoji, '
      'avatar_color, reset_frequency, total_xs_placed, prizes_earned, '
      'prize_claimed_this_cycle'
      ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _childId,
        familyId,
        'Maya',
        '',
        '2026-01-01T00:00:00.000Z',
        '🌟',
        0xFF2D7D6F,
        'daily',
        0,
        0,
        0,
      ],
    );
    await db.execute(
      'INSERT INTO prizes('
      'id, child_id, name, image_url, theme_color, category, period, '
      'is_active, created_at, emoji'
      ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        'prize-1',
        _childId,
        'Ice cream treat',
        '',
        '#FFE09132',
        'treat',
        'daily',
        1,
        '2026-01-01T00:00:00.000Z',
        '🍦',
      ],
    );
    await db.execute(
      'INSERT INTO chart_state('
      'id, child_id, x_count, last_reset_at, reset_mode'
      ') VALUES (?, ?, ?, ?, ?)',
      [
        'state-$_childId',
        _childId,
        xCount,
        '2026-01-01T00:00:00.000Z',
        'daily',
      ],
    );
  }
}

Future<void> _seedLocalUser(
  _Harness h, {
  required String id,
  required String email,
  String familyId = '',
}) async {
  await h.database.execute(
    'INSERT INTO local_auth_users('
    'id, email, provider, family_id, created_at, password_hash'
    ') VALUES (?, ?, ?, ?, ?, ?)',
    [id, email, 'email', familyId, '2026-01-01T00:00:00.000Z', null],
  );
}

Future<void> _seedPlaceholderPreference(
  _Harness h,
  List<String> familyIds,
) async {
  final encoded = jsonEncode(familyIds);
  await h.database.execute(
    'INSERT INTO local_preferences(id, key, value) VALUES (?, ?, ?)',
    ['placeholder_family_ids', 'placeholder_family_ids', encoded],
  );
}

Future<void> _addMember(
  _Harness h, {
  required String familyId,
  required String userId,
  String role = 'member',
}) async {
  await h.database.execute(
    'INSERT INTO family_members(id, family_id, user_id, role, joined_at) '
    'VALUES (?, ?, ?, ?, ?)',
    [
      'member-$familyId-$userId',
      familyId,
      userId,
      role,
      '2026-01-02T00:00:00.000Z',
    ],
  );
}

/// Drains the local CRUD queue through a recording writer, leaving it empty
/// before a test arranges the writes it wants to inspect.
Future<_RecordingWriter> _clearCrudQueue(PowerSyncDatabase db) async {
  final writer = _RecordingWriter();
  final uploader = SupabaseMutationUploader(writer);
  await uploader.drainAllQueuedChanges(db);
  return writer;
}

Future<List<Map<String, dynamic>>> _crudEntries(PowerSyncDatabase db) async {
  final rows = await db.getAll('SELECT data FROM ps_crud ORDER BY id ASC');
  return rows
      .map((row) => jsonDecode(row['data'] as String) as Map<String, dynamic>)
      .toList(growable: false);
}

Future<StorageService> _memoryStorage({
  Map<String, Object> initial = const {},
}) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  return StorageService(prefs);
}

http.StreamedResponse _jsonResponse(
  http.BaseRequest request,
  String body,
  int status,
) {
  final bytes = utf8.encode(body);
  return http.StreamedResponse(
    Stream.value(bytes),
    status,
    headers: const {'content-type': 'application/json'},
    contentLength: bytes.length,
    request: request,
  );
}

class _FakeSupabaseHttpClient extends http.BaseClient {
  _FakeSupabaseHttpClient({this.familyMembersUpsertError});

  final List<String> requests = [];
  final List<http.BaseRequest> rawRequests = [];
  final Map<String, Object?>? familyMembersUpsertError;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    requests.add('${request.method} $path');
    rawRequests.add(request);
    if (request.method == 'GET' && path.endsWith('/rest/v1/family_members')) {
      return _jsonResponse(request, '[]', 200);
    }
    if (request.method == 'POST' && path.endsWith('/rest/v1/family_members')) {
      final error = familyMembersUpsertError;
      if (error != null) {
        return _jsonResponse(request, jsonEncode(error), 409);
      }
    }
    return _jsonResponse(request, '[]', 200);
  }
}

class _FailingOwnerLookupRemoteAuth implements RemoteAuthGateway {
  _FailingOwnerLookupRemoteAuth(this._session);

  final RemoteAuthSession _session;

  @override
  RemoteAuthSession? get currentSession => _session;

  @override
  Future<List<Family>> getOwnedFamilies(String userId) async {
    throw StateError('remote unavailable');
  }

  @override
  Future<RemoteAuthSession> signInWithIdToken({
    required AuthProvider provider,
    required String idToken,
  }) async => throw UnimplementedError();

  @override
  Future<RemoteAuthSession> signInWithPassword({
    required String email,
    required String password,
  }) async => throw UnimplementedError();

  @override
  Future<void> signOut() async {}

  @override
  Future<RemoteAuthSession> signUp({
    required String email,
    required String password,
  }) async => throw UnimplementedError();
}

Future<SupabaseClient> _cloudSupabaseClient({
  String userId = _ownerId,
  _FakeSupabaseHttpClient? httpClient,
}) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'publishable-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: httpClient,
  );
  await client.auth.recoverSession(
    jsonEncode({
      'access_token': 'test-access-token',
      'token_type': 'bearer',
      'user': {
        'id': userId,
        'aud': 'authenticated',
        'created_at': '2026-01-01T00:00:00.000Z',
        'is_anonymous': false,
        'app_metadata': <String, Object?>{},
        'user_metadata': <String, Object?>{},
      },
    }),
  );
  return client;
}

void main() {
  group('MC-041 Supabase schema and RLS', () {
    late String sql;

    setUpAll(() {
      sql = File('supabase/migrations/20261227000001_mercy_chart_schema.sql')
          .readAsStringSync();
    });

    test('defines all seven tables with UUID keys and constraints', () {
      const tables = [
        'families',
        'family_members',
        'children',
        'prizes',
        'x_marks',
        'chart_state',
        'invites',
      ];
      for (final table in tables) {
        expect(sql, contains('create table if not exists public.$table'));
        expect(
          sql,
          contains('alter table public.$table enable row level security'),
        );
      }
      expect(
        RegExp('gen_random_uuid\\(\\)').allMatches(sql).length,
        greaterThanOrEqualTo(7),
      );
      expect(sql, contains("check (role in ('owner', 'member'))"));
      expect(sql, contains("check (period in ('daily', 'weekly'))"));
      expect(
        sql,
        contains("check (reset_mode in ('manual', 'daily', 'weekly'))"),
      );
      expect(sql, contains('check (x_count between 0 and 3)'));
      expect(sql, contains('char_length(note) <= 200'));
      expect(sql, contains('char_length(code) = 8'));
      expect(sql, contains('references public.families (id)'));
      expect(sql, contains('references public.children (id)'));
      expect(sql, contains('references auth.users (id)'));
      expect(sql, contains('unique (family_id, user_id)'));
      expect(sql, contains('unique (user_id)'));
    });

    test('enables member-scoped policies and owner-only management', () {
      expect(sql, contains('public.is_family_member(family_id)'));
      expect(sql, contains('public.is_family_owner(family_id)'));
      expect(sql, contains('public.is_child_family_member(child_id)'));
      expect(
        sql,
        contains(
          'using (owner_id = auth.uid() or public.is_family_member(id))',
        ),
      );
      expect(sql, contains('invites_insert_owner'));
      expect(sql, contains('family_members_insert_owner_or_invited'));
      expect(sql, contains('family_members_delete_owner'));
      expect(sql, contains('accept_family_invite'));
    });

    test('lets a user select their own membership row for bootstrap writes', () {
      final migration = File(
        'supabase/migrations/20270101050000_family_members_self_select.sql',
      ).readAsStringSync();
      expect(
        migration,
        contains('drop policy if exists "family_members_select_family"'),
      );
      expect(
        migration,
        contains('create policy "family_members_select_family"'),
      );
      expect(migration, contains('user_id = auth.uid()'));
      expect(migration, contains('public.is_family_member(family_id)'));
    });
  });

  group('MC-042 PowerSync config and replication role', () {
    test('sync-config has edition 3 and account-scoped family streams', () {
      final yaml = File('powersync/sync-config.yaml').readAsStringSync();
      expect(yaml, contains('edition: 3'));
      expect(yaml, contains('chart_data:'));
      expect(yaml, contains('auto_subscribe: true'));
      expect(yaml, contains('with:'));
      expect(
        yaml,
        contains(
          'SELECT family_id FROM family_members\n'
          '        WHERE user_id = auth.user_id()',
        ),
      );
      expect(yaml, isNot(contains("auth.parameter('is_anonymous')")));
      for (final table in syncedTableNames) {
        expect(yaml, contains('FROM $table'));
      }
    });

    test('powersync_role has replication, bypassrls and select grants', () {
      final sql = File('supabase/powersync_role.sql').readAsStringSync();
      expect(sql, contains('replication bypassrls'));
      expect(sql, contains('grant select on all tables in schema public'));
      expect(sql, contains('alter default privileges'));
      final docs = File('docs/powersync_setup.md').readAsStringSync();
      expect(docs, contains('JWKS'));
      expect(docs, contains('powersync_role'));
      expect(docs, contains('SUPABASE_URL'));
    });
  });

  group('MC-043/044 PowerSync schema, provider, and backend connector', () {
    test('schema mirrors the seven synced tables', () {
      final names = mercyChartSchema.tables.map((t) => t.name).toSet();
      expect(names, containsAll(syncedTableNames));
      expect(names, containsAll(['local_auth_users', 'local_preferences']));
      final childTable = mercyChartSchema.tables.firstWhere(
        (t) => t.name == 'children',
      );
      expect(
        childTable.columns.map((c) => c.name),
        containsAll(['family_id', 'name', 'avatar_emoji', 'reset_frequency']),
      );
    });

    test('Riverpod exposes the singleton service database', () async {
      final harness = await _openHarness();
      addTearDown(harness.dispose);
      final container = ProviderContainer(
        overrides: [
          powerSyncServiceProvider.overrideWithValue(harness.service),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(powerSyncServiceProvider), same(harness.service));
      expect(container.read(powerSyncDatabaseProvider), same(harness.database));
      final columns = await harness.database.getAll(
        "PRAGMA table_info('children')",
      );
      expect(
        columns.map((row) => row['name']),
        containsAll(['id', 'family_id', 'name']),
      );
    });

    test(
      'uploadEntries maps PUT/PATCH/DELETE and normalizes SQLite booleans',
      () async {
        final writer = _RecordingWriter();
        final uploader = SupabaseMutationUploader(writer);

        await uploader.uploadEntries([
          CrudEntry(1, UpdateType.put, 'children', 'child-1', 1, {
            'family_id': 'family-1',
            'name': 'Maya',
            'prize_claimed_this_cycle': 1,
            'created_at': '2026-01-01T00:00:00.000Z',
          }),
          CrudEntry(2, UpdateType.patch, 'chart_state', 'state-1', 2, {
            'x_count': 2,
          }),
          CrudEntry(3, UpdateType.delete, 'invites', 'invite-1', 3, null),
          CrudEntry(4, UpdateType.put, 'prizes', 'prize-1', 4, {
            'child_id': 'child-1',
            'name': 'Treat',
            'is_active': 0,
          }),
          CrudEntry(5, UpdateType.put, 'family_members', 'member-1', 5, {
            'family_id': 'family-1',
            'user_id': 'user-1',
            'role': 'owner',
          }),
        ]);

        expect(writer.calls, hasLength(5));
        expect(writer.calls[0].op, 'insert');
        expect(writer.calls[0].table, 'children');
        expect(writer.calls[0].values?['id'], 'child-1');
        expect(writer.calls[0].values?['prize_claimed_this_cycle'], isTrue);
        expect(writer.calls[1].op, 'update');
        expect(writer.calls[1].table, 'chart_state');
        expect(writer.calls[1].idColumn, 'id');
        expect(writer.calls[1].id, 'state-1');
        expect(writer.calls[2].op, 'delete');
        expect(writer.calls[2].table, 'invites');
        expect(writer.calls[2].id, 'invite-1');
        expect(writer.calls[3].values?['is_active'], isFalse);
        expect(writer.calls[4].onConflict, 'family_id,user_id');
        expect(writer.calls[4].ignoreDuplicates, isTrue);
      },
    );

    test('drainAllQueuedChanges drains the PowerSync CRUD queue', () async {
      final harness = await _openHarness();
      addTearDown(harness.dispose);
      final db = harness.database;
      await db.execute(
        "INSERT INTO children(id, family_id, name, created_at) VALUES "
        "('c1', 'f1', 'Maya', '2026-01-01T00:00:00.000Z')",
      );
      await db.execute("UPDATE children SET name = 'Mia' WHERE id = 'c1'");
      await db.execute(
        "INSERT INTO chart_state(id, child_id, x_count, last_reset_at, "
        "reset_mode) VALUES ('s1', 'c1', 0, '2026-01-01T00:00:00.000Z', 'daily')",
      );
      await db.execute('DELETE FROM chart_state WHERE id = ?', ['s1']);

      expect(await harness.service.pendingUploadCount(), greaterThan(0));
      final writer = _RecordingWriter();
      final uploader = SupabaseMutationUploader(writer);
      await uploader.drainAllQueuedChanges(db);
      expect(await harness.service.pendingUploadCount(), 0);
      final ops = writer.calls
          .map((call) => '${call.op}:${call.table}')
          .toSet();
      expect(ops, containsAll(['insert:children', 'update:children']));
      expect(writer.calls.any((call) => call.table == 'chart_state'), isTrue);
    });

    test(
      'dead-letters RLS-denied rows and continues later transactions',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        final db = harness.database;
        await db.writeTransaction((tx) async {
          await tx.execute(
            'INSERT INTO families(id, name, owner_id, created_at) '
            'VALUES (?, ?, ?, ?)',
            ['f1', 'Denied Family', 'u1', '2026-01-01T00:00:00.000Z'],
          );
        });
        await db.writeTransaction((tx) async {
          await tx.execute(
            'INSERT INTO children(id, family_id, name, created_at) '
            'VALUES (?, ?, ?, ?)',
            ['c1', 'f2', 'Maya', '2026-01-01T00:00:00.000Z'],
          );
        });
        final writer = _RecordingWriter()..failWithRls.add('insert families');
        final uploader = SupabaseMutationUploader(writer);

        await uploader.drainAllQueuedChanges(db);

        expect(
          writer.calls.where(
            (call) =>
                call.op == 'insert' &&
                call.table == 'children' &&
                call.values?['id'] == 'c1',
          ),
          hasLength(1),
        );
        expect(await harness.service.pendingUploadCount(), 0);
        final deadLetters = await db.getAll(
          'SELECT value FROM local_preferences WHERE key = ?',
          ['sync_dead_letters_v1'],
        );
        expect(deadLetters, hasLength(1));
        final entries =
            jsonDecode(deadLetters.single['value'] as String) as List<dynamic>;
        expect(entries, hasLength(1));
        expect((entries.single as Map)['table'], 'families');
        expect((entries.single as Map)['id'], 'f1');
        expect((entries.single as Map)['op'], 'PUT');
        expect(
          SupabaseMutationUploader.isRlsOrPermissionError(
            const PostgrestException(
              message: 'permission denied',
              code: '42501',
            ),
          ),
          isTrue,
        );
      },
    );

    test(
      'skips local-only child dependents without wedging later uploads',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        final db = harness.database;
        await db.writeTransaction((tx) async {
          await tx.execute(
            'INSERT INTO children(id, family_id, name, created_at) '
            'VALUES (?, ?, ?, ?)',
            [
              'guest-child',
              localOfflineFamilyId,
              'Guest',
              '2026-01-01T00:00:00.000Z',
            ],
          );
          await tx.execute(
            'INSERT INTO prizes(id, child_id, name, created_at) '
            'VALUES (?, ?, ?, ?)',
            ['guest-prize', 'guest-child', 'Cake', '2026-01-01T00:00:00.000Z'],
          );
          await tx.execute(
            'INSERT INTO chart_state(id, child_id, x_count, last_reset_at, '
            'reset_mode) VALUES (?, ?, ?, ?, ?)',
            [
              'guest-state',
              'guest-child',
              0,
              '2026-01-01T00:00:00.000Z',
              'daily',
            ],
          );
          await tx.execute(
            'INSERT INTO x_marks(id, child_id, "timestamp", note, created_at) '
            'VALUES (?, ?, ?, ?, ?)',
            [
              'guest-mark',
              'guest-child',
              '2026-01-01T00:00:00.000Z',
              'Guest mark',
              '2026-01-01T00:00:00.000Z',
            ],
          );
        });
        await db.writeTransaction((tx) async {
          await tx.execute(
            "UPDATE prizes SET name = 'Updated' WHERE id = 'guest-prize'",
          );
          await tx.execute(
            "UPDATE chart_state SET x_count = 1 WHERE id = 'guest-state'",
          );
          await tx.execute(
            "UPDATE x_marks SET note = 'Updated' WHERE id = 'guest-mark'",
          );
        });
        await db.writeTransaction((tx) async {
          await tx.execute(
            'INSERT INTO children(id, family_id, name, created_at) '
            'VALUES (?, ?, ?, ?)',
            ['real-child', 'real-family', 'Maya', '2026-01-01T00:00:00.000Z'],
          );
        });

        final writer = _RecordingWriter();
        final uploader = SupabaseMutationUploader(writer);
        await uploader.drainAllQueuedChanges(db);

        const dependentTables = {'prizes', 'chart_state', 'x_marks'};
        expect(
          writer.calls.where(
            (call) =>
                dependentTables.contains(call.table) ||
                call.table == 'children' &&
                    call.values?['family_id'] == localOfflineFamilyId,
          ),
          isEmpty,
        );
        expect(
          writer.calls
              .where(
                (call) =>
                    call.op == 'insert' &&
                    call.table == 'children' &&
                    call.values?['id'] == 'real-child',
              )
              .single
              .values?['family_id'],
          'real-family',
        );
        expect(await harness.service.pendingUploadCount(), 0);
      },
    );

    test(
      'backend writes omit representation selects to avoid bootstrap RLS failures',
      () async {
        final httpClient = _FakeSupabaseHttpClient();
        final supabase = await _cloudSupabaseClient(httpClient: httpClient);
        final executor = SupabaseWriteExecutor(supabase);

        await executor.insert(
          'family_members',
          {
            'id': 'member-1',
            'family_id': 'family-1',
            'user_id': _ownerId,
            'role': 'owner',
          },
          onConflict: 'family_id,user_id',
          ignoreDuplicates: true,
        );
        await executor.update(
          'family_members',
          {'role': 'owner'},
          'member-1',
        );

        final writes = httpClient.rawRequests
            .where((request) => request.url.path.endsWith('/family_members'))
            .toList();
        expect(writes, hasLength(2));
        expect(
          writes.map((request) => request.method),
          containsAll(['POST', 'PATCH']),
        );
        for (final request in writes) {
          expect(request.url.queryParameters, isNot(contains('select')));
          final prefer = request.headers.entries
              .where((entry) => entry.key.toLowerCase() == 'prefer')
              .map((entry) => entry.value.toLowerCase())
              .join(',');
          expect(prefer, isNot(contains('return=representation')));
          expect(
            prefer,
            isNot(contains('resolution=')),
            reason: 'Membership bootstrap must be a plain insert; ON CONFLICT '
                'also checks SELECT visibility before the row exists.',
          );
        }
      },
    );

    test('backend insert treats an existing membership as success', () async {
      final httpClient = _FakeSupabaseHttpClient(
        familyMembersUpsertError: const {
          'code': '23505',
          'message': 'duplicate key value violates unique constraint',
          'details': null,
          'hint': null,
        },
      );
      final supabase = await _cloudSupabaseClient(httpClient: httpClient);
      final executor = SupabaseWriteExecutor(supabase);

      await executor.insert(
        'family_members',
        {
          'id': 'member-1',
          'family_id': 'family-1',
          'user_id': _ownerId,
          'role': 'owner',
        },
        onConflict: 'family_id,user_id',
        ignoreDuplicates: true,
      );

      expect(
        httpClient.requests.where(
          (request) => request.contains('/rest/v1/family_members'),
        ),
        hasLength(1),
      );
    });

    test('rethrows network errors and non-RLS PostgREST failures', () async {
      final networkWriter = _RecordingWriter()
        ..throwNetwork.add('insert children');
      final networkUploader = SupabaseMutationUploader(networkWriter);
      await expectLater(
        networkUploader.uploadEntries([
          CrudEntry(1, UpdateType.put, 'children', 'c1', 1, {'name': 'Maya'}),
        ]),
        throwsA(isA<SocketException>()),
      );

      final otherWriter = _RecordingWriter()
        ..throwOtherPostgrest.add('insert children');
      final otherUploader = SupabaseMutationUploader(otherWriter);
      await expectLater(
        otherUploader.uploadEntries([
          CrudEntry(1, UpdateType.put, 'children', 'c1', 1, {'name': 'Maya'}),
        ]),
        throwsA(isA<PostgrestException>()),
      );
    });
  });

  group('MC-045 reactive PowerSync reads and offline queries', () {
    test(
      'watch streams update on local and replicated table changes',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        final service = harness.service;

        final chartStates = <List<Map<String, Object?>>>[];
        final children = <List<Map<String, Object?>>>[];
        final prizes = <List<Map<String, Object?>>>[];
        final marks = <List<Map<String, Object?>>>[];
        final subs = <dynamic>[
          service.watchChartState(_childId).listen(chartStates.add),
          service.watchChildren(_familyId).listen(children.add),
          service.watchPrizes(_childId).listen(prizes.add),
          service.watchXMarkHistory(_childId).listen(marks.add),
        ];
        addTearDown(() async {
          for (final sub in subs) {
            await sub.cancel();
          }
        });
        await _settle();

        expect(children.last.single['name'], 'Maya');
        expect(prizes.last.single['name'], 'Ice cream treat');
        expect(chartStates.last.single['x_count'], 0);
        expect(marks.last, isEmpty);

        // Simulate writes arriving from either the UI or a remote replication.
        await harness.database.execute(
          "UPDATE chart_state SET x_count = 2 WHERE child_id = ?",
          [_childId],
        );
        await harness.database.execute(
          "UPDATE children SET name = 'Mia' WHERE id = ?",
          [_childId],
        );
        await harness.database.execute(
          "UPDATE prizes SET name = 'Cake' WHERE id = 'prize-1'",
        );
        await harness.database.execute(
          'INSERT INTO x_marks('
          'id, child_id, "timestamp", note, created_at, prize_awarded'
          ') VALUES (?, ?, ?, ?, ?, ?)',
          [
            'mark-1',
            _childId,
            '2026-01-02T00:00:00.000Z',
            'Listened first time',
            '2026-01-02T00:00:00.000Z',
            0,
          ],
        );
        await _settle();

        expect(chartStates.last.single['x_count'], 2);
        expect(children.last.single['name'], 'Mia');
        expect(prizes.last.single['name'], 'Cake');
        expect(marks.last.single['note'], 'Listened first time');

        // A service without a live sync connection reads from local SQLite.
        final serviceOffline = await _openHarness();
        addTearDown(serviceOffline.dispose);
        await _seedFamily(serviceOffline);
        expect(
          (await serviceOffline.service.chartStateFor(_childId))
              .single['x_count'],
          0,
        );
        expect(
          (await serviceOffline.service.childrenForFamily(_familyId))
              .single['name'],
          'Maya',
        );
      },
    );

    test(
      'ChartController reacts to PowerSync changes and writes via SQLite',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _clearCrudQueue(harness.database);
        var fixedNow = DateTime.utc(2026, 12, 27, 12);
        // Keep the seeded cycle current so auto-reset doesn't trigger.
        await harness.database.execute(
          'UPDATE chart_state SET last_reset_at = ? WHERE child_id = ?',
          [fixedNow.toIso8601String(), _childId],
        );
        final storage = await _memoryStorage();
        // A signed-in user points the legacy cache at the synced family.
        await storage.saveAuthUsers([
          UserAccount(
            id: _ownerId,
            email: 'owner@example.com',
            provider: AuthProvider.email,
            familyId: _familyId,
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ]);
        await storage.saveCurrentUserId(_ownerId);
        await harness.service.hydrateChartCacheFromPowerSync(storage);
        final container = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            powerSyncServiceProvider.overrideWithValue(harness.service),
            clockProvider.overrideWithValue(() => fixedNow),
          ],
        );
        addTearDown(container.dispose);

        var state = container.read(chartControllerProvider);
        expect(state.profiles, hasLength(1));
        expect(state.activeChild?.id, _childId);
        expect(state.activeChild?.name, 'Maya');

        // A change made directly in SQLite (local or remote) updates UI.
        await harness.service.placeX(
          _childId,
          note: 'from sync',
          timestamp: fixedNow,
        );
        await _settle(180);
        state = container.read(chartControllerProvider);
        expect(state.activeChild?.currentXCount, 1);
        expect(state.activeChild?.xMarks.single.note, 'from sync');

        // UI write path uses the transactional PowerSync placeX.
        fixedNow = fixedNow.add(const Duration(minutes: 1));
        final placed = await container
            .read(chartControllerProvider.notifier)
            .placeX(_childId, 'from ui');
        expect(placed, isTrue);
        await _settle(80);
        final marks = await harness.service.xMarksForChild(_childId);
        expect(marks, hasLength(2));
        expect(marks.first['note'], 'from ui');
        expect(
          (await harness.service.chartStateFor(_childId)).single['x_count'],
          2,
        );

        // Reset keeps history in SQLite and clears the current cycle.
        await container
            .read(chartControllerProvider.notifier)
            .resetChart(_childId);
        await _settle(80);
        expect(
          (await harness.service.chartStateFor(_childId)).single['x_count'],
          0,
        );
        expect(await harness.service.xMarksForChild(_childId), hasLength(2));
        state = container.read(chartControllerProvider);
        expect(state.activeChild?.currentXCount, 0);
        expect(state.xMarkHistory, hasLength(2));
      },
    );

    test(
      'ChartController hydrates rows already present in PowerSync on build',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _clearCrudQueue(harness.database);
        final storage = await _memoryStorage();
        await storage.saveAuthUsers([
          UserAccount(
            id: _ownerId,
            email: 'owner@example.com',
            provider: AuthProvider.email,
            familyId: _familyId,
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ]);
        await storage.saveCurrentUserId(_ownerId);

        final container = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            powerSyncServiceProvider.overrideWithValue(harness.service),
            clockProvider.overrideWithValue(() => DateTime.utc(2026, 1, 1)),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(chartControllerProvider).profiles, isEmpty);
        await _settle();
        expect(
          container.read(chartControllerProvider).profiles.single.name,
          'Maya',
        );
      },
    );
  });

  group('MC-046 transactional placeX and reset', () {
    test('placeX inserts x_marks and increments chart_state up to 3', () async {
      final harness = await _openHarness();
      addTearDown(harness.dispose);
      await _seedFamily(harness);
      await _clearCrudQueue(harness.database);
      final service = harness.service;

      final firstAt = DateTime.utc(2026, 12, 27, 9);
      expect(
        await service.placeX(
          _childId,
          note: '  helped with dishes  ',
          timestamp: firstAt,
          prizeId: 'prize-1',
          prizeName: 'Ice cream treat',
          prizeEmoji: '🍦',
        ),
        isTrue,
      );
      expect(await service.placeX(_childId), isTrue);
      expect(await service.placeX(_childId), isTrue);
      expect(await service.placeX(_childId), isFalse);

      final marks = await service.xMarksForChild(_childId);
      expect(marks, hasLength(3));
      expect(marks.last['note'], 'helped with dishes');
      expect(marks.last['prize_name'], 'Ice cream treat');
      expect(marks.last['prize_emoji'], '🍦');
      expect(marks.last['prize_awarded'], isNull);
      final stateRows = await service.chartStateFor(_childId);
      expect(stateRows.single['x_count'], 3);
      final child = await harness.database.get(
        'SELECT total_xs_placed FROM children WHERE id = ?',
        [_childId],
      );
      expect(child['total_xs_placed'], 3);

      // All writes entered the upload queue transactionally.
      final ops = await _crudEntries(harness.database);
      expect(ops.where((op) => op['type'] == 'x_marks'), hasLength(3));
      expect(ops.where((op) => op['type'] == 'chart_state'), isNotEmpty);

      // Atomic no-op when child is missing.
      expect(await service.placeX('missing-child'), isFalse);
    });

    test(
      'reset clears x_count and timestamp while retaining history',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _clearCrudQueue(harness.database);
        final service = harness.service;

        expect(await service.placeX(_childId), isTrue);
        expect(await service.placeX(_childId), isTrue);
        await _clearCrudQueue(harness.database);

        final resetAt = DateTime.utc(2026, 12, 28, 6, 30);
        expect(await service.resetChart(_childId, timestamp: resetAt), isTrue);
        final stateRows = await service.chartStateFor(_childId);
        expect(stateRows.single['x_count'], 0);
        expect(
          stateRows.single['last_reset_at'],
          resetAt.toUtc().toIso8601String(),
        );
        expect(await service.xMarksForChild(_childId), hasLength(2));

        final ops = await _crudEntries(harness.database);
        expect(
          ops.any((op) => op['type'] == 'chart_state' && op['op'] == 'PATCH'),
          isTrue,
        );
        expect(
          ops.any((op) => op['type'] == 'x_marks' && op['op'] == 'DELETE'),
          isFalse,
        );
        expect(await service.resetChart('missing-child'), isFalse);
      },
    );
  });

  group('MC-047 invites and member removal via PowerSync', () {
    test(
      'createInvite writes invites, owner-only, replaces older invite',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _seedLocalUser(
          harness,
          id: _ownerId,
          email: 'owner@example.com',
          familyId: _familyId,
        );
        await _seedLocalUser(
          harness,
          id: 'member-2',
          email: 'member@example.com',
        );
        await _clearCrudQueue(harness.database);
        final service = harness.service;
        final now = DateTime.utc(2026, 12, 27, 12);

        await expectLater(
          service.createInvite(_familyId, createdBy: 'member-2', now: now),
          throwsA(
            isA<FamilyException>().having(
              (e) => e.message,
              'message',
              'Only the family owner can invite members.',
            ),
          ),
        );

        final first = await service.createInvite(
          _familyId,
          createdBy: _ownerId,
          now: now,
        );
        expect(first.code, hasLength(8));
        expect(first.expiresAt, now.add(const Duration(days: 7)));
        final rows = await service.invitesForFamily(_familyId);
        expect(rows, hasLength(1));
        expect(rows.single['code'], first.code);
        expect(rows.single['created_by'], _ownerId);

        final second = await service.createInvite(
          _familyId,
          createdBy: _ownerId,
          now: now.add(const Duration(minutes: 5)),
        );
        final afterSecond = await service.invitesForFamily(_familyId);
        final oldRow = afterSecond.firstWhere((r) => r['code'] == first.code);
        expect(oldRow['invalidated_at'], isNotNull);
        expect(
          afterSecond.firstWhere(
            (r) => r['code'] == second.code,
          )['invalidated_at'],
          isNull,
        );

        final ops = await _crudEntries(harness.database);
        expect(
          ops.any((op) => op['type'] == 'invites' && op['op'] == 'PUT'),
          isTrue,
        );
      },
    );

    test(
      'acceptInvite validates code/expiry and inserts member + deletes invite',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _seedLocalUser(
          harness,
          id: _ownerId,
          email: 'owner@example.com',
          familyId: _familyId,
        );
        await _seedLocalUser(
          harness,
          id: 'user-2',
          email: 'spouse@example.com',
        );
        final service = harness.service;
        final now = DateTime.utc(2026, 12, 27, 12);

        final invite = await service.createInvite(
          _familyId,
          createdBy: _ownerId,
          now: now,
        );
        await _clearCrudQueue(harness.database);

        await expectLater(
          service.acceptInvite('NOSUCHCD', 'user-2', now: now),
          throwsA(
            isA<FamilyException>().having(
              (e) => e.message,
              'message',
              'Invite code not found.',
            ),
          ),
        );
        await expectLater(
          service.acceptInvite(
            invite.code,
            'user-2',
            now: now.add(const Duration(days: 8)),
          ),
          throwsA(
            isA<FamilyException>().having(
              (e) => e.message,
              'message',
              'This invite has expired.',
            ),
          ),
        );

        final member = await service.acceptInvite(
          invite.code.toLowerCase(),
          'user-2',
          now: now.add(const Duration(hours: 1)),
        );
        expect(member.role, FamilyRole.member);
        expect(member.familyId, _familyId);
        expect(await service.invitesForFamily(_familyId), isEmpty);
        final members = await service.membersForFamily(_familyId);
        expect(
          members.any(
            (row) => row['user_id'] == 'user-2' && row['role'] == 'member',
          ),
          isTrue,
        );
        final localUser = await harness.database.get(
          'SELECT family_id FROM local_auth_users WHERE id = ?',
          ['user-2'],
        );
        expect(localUser['family_id'], _familyId);

        final ops = await _crudEntries(harness.database);
        expect(
          ops.any(
            (op) =>
                op['type'] == 'family_members' &&
                op['op'] == 'PUT' &&
                (op['data'] as Map)['user_id'] == 'user-2',
          ),
          isTrue,
        );
        expect(
          ops.any((op) => op['type'] == 'invites' && op['op'] == 'DELETE'),
          isTrue,
        );
      },
    );

    test(
      'acceptInvite replaces solo placeholder family but rejects a real family',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _seedLocalUser(
          harness,
          id: _ownerId,
          email: 'owner@example.com',
          familyId: _familyId,
        );
        final service = harness.service;
        final now = DateTime.utc(2026, 12, 27, 12);
        final invite = await service.createInvite(
          _familyId,
          createdBy: _ownerId,
          now: now,
        );

        // user-3 has an empty placeholder family that may be dissolved.
        await _seedFamily(
          harness,
          familyId: 'placeholder-family',
          ownerId: 'user-3',
          seedChild: false,
        );
        await _seedLocalUser(
          harness,
          id: 'user-3',
          email: 'placeholder@example.com',
          familyId: 'placeholder-family',
        );
        await _seedPlaceholderPreference(harness, ['placeholder-family']);

        final accepted = await service.acceptInvite(
          invite.code,
          'user-3',
          now: now,
        );
        expect(accepted.familyId, _familyId);
        expect(
          await harness.database.getAll(
            'SELECT id FROM families WHERE id = ?',
            ['placeholder-family'],
          ),
          isEmpty,
        );

        // user-4 belongs to a real family and must remove themselves first.
        await _seedFamily(
          harness,
          familyId: 'other-family',
          ownerId: 'user-4',
          seedChild: false,
        );
        await _seedLocalUser(
          harness,
          id: 'user-4',
          email: 'other@example.com',
          familyId: 'other-family',
        );
        final secondInvite = await service.createInvite(
          _familyId,
          createdBy: _ownerId,
          now: now.add(const Duration(minutes: 1)),
        );
        await expectLater(
          service.acceptInvite(secondInvite.code, 'user-4', now: now),
          throwsA(
            isA<FamilyException>().having(
              (e) => e.message,
              'message',
              FamilyService.alreadyInFamilyMessage,
            ),
          ),
        );

        // A flagged placeholder with real chart activity is no longer empty.
        await _seedFamily(
          harness,
          familyId: 'active-placeholder',
          ownerId: 'user-5',
          seedChild: false,
        );
        await harness.database.execute(
          'INSERT INTO children(id, family_id, name, created_at) '
          'VALUES (?, ?, ?, ?)',
          [
            'active-placeholder-child',
            'active-placeholder',
            'Noah',
            '2026-01-03T00:00:00.000Z',
          ],
        );
        await _seedLocalUser(
          harness,
          id: 'user-5',
          email: 'active@example.com',
          familyId: 'active-placeholder',
        );
        await harness.database.execute(
          "UPDATE local_preferences SET value = ? "
          "WHERE id = 'placeholder_family_ids'",
          [
            jsonEncode(['placeholder-family', 'active-placeholder']),
          ],
        );
        final thirdInvite = await service.createInvite(
          _familyId,
          createdBy: _ownerId,
          now: now.add(const Duration(minutes: 2)),
        );
        await expectLater(
          service.acceptInvite(thirdInvite.code, 'user-5', now: now),
          throwsA(
            isA<FamilyException>().having(
              (e) => e.message,
              'message',
              FamilyService.alreadyInFamilyMessage,
            ),
          ),
        );
      },
    );

    test(
      'FamilyController routes create/accept/remove through PowerSync',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        final storage = await _memoryStorage();
        final now = DateTime.now().toUtc();
        final auth = AuthService(storageService: storage, clock: () => now);
        final spouse = await auth.signUp('spouse@example.com', 'password123');
        final owner = await auth.signUp('owner@example.com', 'password123');

        final familyId = owner.family.id;
        final placeholderFamilyId = spouse.family.id;
        await harness.database.execute(
          'INSERT INTO families(id, name, owner_id, created_at) '
          'VALUES (?, ?, ?, ?)',
          [familyId, 'Our Family', owner.user.id, now.toIso8601String()],
        );
        await harness.database.execute(
          'INSERT INTO families(id, name, owner_id, created_at) '
          'VALUES (?, ?, ?, ?)',
          [
            placeholderFamilyId,
            'Placeholder',
            spouse.user.id,
            now.toIso8601String(),
          ],
        );
        await harness.database.execute(
          'INSERT INTO family_members(id, family_id, user_id, role, joined_at) '
          'VALUES (?, ?, ?, ?, ?)',
          [
            'member-owner',
            familyId,
            owner.user.id,
            'owner',
            now.toIso8601String(),
          ],
        );
        await harness.database.execute(
          'INSERT INTO family_members(id, family_id, user_id, role, joined_at) '
          'VALUES (?, ?, ?, ?, ?)',
          [
            'member-spouse',
            placeholderFamilyId,
            spouse.user.id,
            'owner',
            now.toIso8601String(),
          ],
        );
        await harness.database.execute(
          'INSERT INTO local_auth_users('
          'id, email, provider, family_id, created_at, password_hash'
          ') VALUES (?, ?, ?, ?, ?, ?)',
          [
            owner.user.id,
            owner.user.email,
            'email',
            familyId,
            now.toIso8601String(),
            owner.user.passwordHash,
          ],
        );
        await harness.database.execute(
          'INSERT INTO local_auth_users('
          'id, email, provider, family_id, created_at, password_hash'
          ') VALUES (?, ?, ?, ?, ?, ?)',
          [
            spouse.user.id,
            spouse.user.email,
            'email',
            placeholderFamilyId,
            now.toIso8601String(),
            spouse.user.passwordHash,
          ],
        );
        await harness.database.execute(
          'INSERT INTO local_preferences(id, key, value) VALUES (?, ?, ?)',
          [
            'placeholder_family_ids',
            'placeholder_family_ids',
            jsonEncode([placeholderFamilyId]),
          ],
        );
        await harness.database.execute(
          'INSERT INTO children(id, family_id, name, created_at) '
          'VALUES (?, ?, ?, ?)',
          [_childId, familyId, 'Maya', now.toIso8601String()],
        );
        await harness.database.execute(
          'INSERT INTO chart_state('
          'id, child_id, x_count, last_reset_at, reset_mode'
          ') VALUES (?, ?, ?, ?, ?)',
          ['state-$_childId', _childId, 0, now.toIso8601String(), 'daily'],
        );
        await _clearCrudQueue(harness.database);
        await harness.service.hydrateAuthUsersFromPowerSync(storage);
        await harness.service.hydrateFamilyCacheFromPowerSync(storage);
        await harness.service.hydrateChartCacheFromPowerSync(storage);

        final container = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            powerSyncServiceProvider.overrideWithValue(harness.service),
            clockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(authControllerProvider).user?.id, owner.user.id);
        expect(container.read(familyControllerProvider).family?.id, familyId);

        final invite = await container
            .read(familyControllerProvider.notifier)
            .createInvite();
        final inviteRows = await harness.service.invitesForFamily(familyId);
        expect(inviteRows.single['code'], invite.code);
        expect(
          container.read(familyControllerProvider).activeInvite?.code,
          invite.code,
        );

        await container
            .read(authControllerProvider.notifier)
            .signIn('spouse@example.com', 'password123');
        await container
            .read(chartControllerProvider.notifier)
            .refreshAndCheckResets();
        final member = await container
            .read(familyControllerProvider.notifier)
            .acceptInvite(invite.code);
        expect(member.familyId, familyId);
        expect(container.read(familyControllerProvider).family?.id, familyId);
        expect(await harness.service.invitesForFamily(familyId), isEmpty);
        final members = await harness.service.membersForFamily(familyId);
        expect(
          members.where(
            (row) =>
                row['user_id'] == spouse.user.id && row['role'] == 'member',
          ),
          hasLength(1),
        );
        expect(
          await harness.database.getAll(
            'SELECT id FROM families WHERE id = ?',
            [placeholderFamilyId],
          ),
          isEmpty,
        );
        expect(
          storage
              .loadAuthUsers()
              .firstWhere((user) => user.id == spouse.user.id)
              .familyId,
          familyId,
        );
        expect(storage.loadFamilies().map((family) => family.id), [familyId]);
        expect(storage.loadProfiles().single.name, 'Maya');
        expect(
          container.read(chartControllerProvider).activeChild?.name,
          'Maya',
        );
        final acceptOps = await _crudEntries(harness.database);
        expect(
          acceptOps.any(
            (op) => op['type'] == 'family_members' && op['op'] == 'PUT',
          ),
          isTrue,
        );
        expect(
          acceptOps.any(
            (op) => op['type'] == 'invites' && op['op'] == 'DELETE',
          ),
          isTrue,
        );
        await _clearCrudQueue(harness.database);

        await container
            .read(authControllerProvider.notifier)
            .signIn('owner@example.com', 'password123');
        await container
            .read(chartControllerProvider.notifier)
            .refreshAndCheckResets();
        await container
            .read(familyControllerProvider.notifier)
            .removeMember(spouse.user.id);
        expect(
          (await harness.service.membersForFamily(familyId))
              .where((row) => row['user_id'] == spouse.user.id),
          isEmpty,
        );
        expect(
          storage
              .loadAuthUsers()
              .firstWhere((user) => user.id == spouse.user.id)
              .familyId,
          '',
        );
        expect(
          (await harness.database.getAll(
            'SELECT family_id FROM local_auth_users WHERE id = ?',
            [spouse.user.id],
          )).single['family_id'],
          '',
        );
        final removeOps = await _crudEntries(harness.database);
        expect(
          removeOps.any(
            (op) => op['type'] == 'family_members' && op['op'] == 'DELETE',
          ),
          isTrue,
        );
      },
    );

    test('removeMember enforces owner checks and deletes membership', () async {
      final harness = await _openHarness();
      addTearDown(harness.dispose);
      await _seedFamily(harness);
      await _seedLocalUser(
        harness,
        id: _ownerId,
        email: 'owner@example.com',
        familyId: _familyId,
      );
      await _seedLocalUser(
        harness,
        id: 'user-2',
        email: 'spouse@example.com',
        familyId: _familyId,
      );
      await _addMember(harness, familyId: _familyId, userId: 'user-2');
      await _clearCrudQueue(harness.database);
      final service = harness.service;

      await expectLater(
        service.removeMember(_familyId, 'user-2', requesterId: 'user-2'),
        throwsA(
          isA<FamilyException>().having(
            (e) => e.message,
            'message',
            'Only the family owner can remove members.',
          ),
        ),
      );
      await expectLater(
        service.removeMember(_familyId, _ownerId, requesterId: _ownerId),
        throwsA(
          isA<FamilyException>().having(
            (e) => e.message,
            'message',
            'You cannot remove yourself. Transfer ownership or delete the family.',
          ),
        ),
      );
      await expectLater(
        service.removeMember(_familyId, _ownerId, requesterId: _ownerId),
        throwsA(isA<FamilyException>()),
      );

      final remaining = await service.removeMember(
        _familyId,
        'user-2',
        requesterId: _ownerId,
      );
      expect(remaining.where((m) => m.userId == 'user-2'), isEmpty);
      final localUser = await harness.database.get(
        'SELECT family_id FROM local_auth_users WHERE id = ?',
        ['user-2'],
      );
      expect(localUser['family_id'], '');

      final ops = await _crudEntries(harness.database);
      expect(
        ops.any(
          (op) =>
              op['type'] == 'family_members' &&
              op['op'] == 'DELETE' &&
              op['id'] == 'member-$_familyId-user-2',
        ),
        isTrue,
      );
    });
  });

  group('MC-048 offline and no-auth behavior', () {
    test(
      'sign-out retains pending work, then clears rows before another user',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);
        await _clearCrudQueue(harness.database);
        final service = harness.service;
        expect(service.isCloudConfigured, isFalse);
        expect(service.syncIndicator.status, SyncIndicatorStatus.offline);

        await service.onSignedIn(
          userId: _ownerId,
          email: 'owner@example.com',
          accessToken: 'local-token',
        );
        expect(service.isSignedIn, isTrue);
        expect(service.lastSyncStatus, isNull);
        await _settle(50);
        expect(service.syncIndicator.status, SyncIndicatorStatus.pending);

        expect(await service.placeX(_childId, note: 'offline one'), isTrue);
        await _settle(80);
        expect(await service.pendingUploadCount(), greaterThan(0));
        final beforeCount = await service.xMarksForChild(_childId);

        await expectLater(service.onSignedOut(), throwsStateError);
        expect(service.isSignedIn, isTrue);
        expect(await service.pendingUploadCount(), greaterThan(0));
        expect(
          await service.xMarksForChild(_childId),
          hasLength(beforeCount.length),
        );

        await _clearCrudQueue(harness.database);
        await service.onSignedOut();
        expect(service.isSignedIn, isFalse);
        expect(service.syncIndicator.status, SyncIndicatorStatus.offline);
        expect(await service.pendingUploadCount(), 0);
        expect(await service.childrenForFamily(_familyId), isEmpty);

        await service.onSignedIn(
          userId: 'other-user',
          email: 'other@example.com',
          accessToken: 'other-token',
        );
        expect(await service.childrenForFamily(_familyId), isEmpty);
        expect(service.isCloudConfigured, isFalse);
      },
    );

    test('AppConfig detects offline vs configured builds', () {
      const offline = AppConfig();
      expect(offline.isCloudEnabled, isFalse);
      expect(offline.hasPowerSync, isFalse);

      const partial = AppConfig(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'key',
      );
      expect(partial.hasSupabase, isTrue);
      expect(partial.isCloudEnabled, isFalse);

      const configured = AppConfig(
        supabaseUrl: 'https://example.supabase.co',
        supabasePublishableKey: 'key',
        powersyncUrl: 'https://example.powersync.journeyapps.com',
      );
      expect(configured.isCloudEnabled, isTrue);
    });
  });

  group('MC-050 migration from SharedPreferences', () {
    test('new chart writes use the signed-in family mapping', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      const userId = '10000000-0000-4000-8000-000000000011';
      const staleFamilyId = '20000000-0000-4000-8000-000000000022';
      const activeFamilyId = '30000000-0000-4000-8000-000000000033';
      final now = DateTime.utc(2026, 12, 27);
      await storage.saveAuthUsers([
        UserAccount(
          id: userId,
          email: 'parent@example.com',
          provider: AuthProvider.email,
          familyId: staleFamilyId,
          createdAt: now,
        ),
      ]);
      await storage.saveCurrentUserId(userId);

      final directory = await Directory.systemTemp.createTemp(
        'mercy_chart_active_family_',
      );
      addTearDown(() async {
        await directory.delete(recursive: true);
      });
      final service = await PowerSyncService.open(
        legacyStorage: storage,
        databasePath: '${directory.path}/test.sqlite',
        initializeSupabase: false,
      );
      addTearDown(service.dispose);
      await service.onSignedIn(userId: userId, familyId: activeFamilyId);

      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          powerSyncServiceProvider.overrideWithValue(service),
          clockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);

      final child = await container
          .read(chartControllerProvider.notifier)
          .addChild(
            name: 'Maya',
            avatarEmoji: '🌟',
            avatarColorValue: 0xFF2D7D6F,
            prizes: const [],
            resetFrequency: ResetFrequency.daily,
          );

      expect(await service.childrenForFamily(activeFamilyId), hasLength(1));
      expect(await service.childrenForFamily(staleFamilyId), isEmpty);
      expect(await service.pendingUploadCount(), greaterThan(0));
      await service.hydrateChartCacheFromPowerSync(
        storage,
        familyId: activeFamilyId,
        force: true,
      );
      await container
          .read(chartControllerProvider.notifier)
          .refreshAndCheckResets();
      expect(
        container.read(chartControllerProvider).profiles.single.id,
        child.id,
      );
    });

    test(
      'stale family hydration does not clear the active family cache',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'mercy_chart_family_hydration_',
        );
        addTearDown(() async {
          if (directory.existsSync()) {
            await directory.delete(recursive: true);
          }
        });

        final storage = await _memoryStorage();
        const userId = '10000000-0000-4000-8000-000000000011';
        const staleFamilyId = '20000000-0000-4000-8000-000000000022';
        const activeFamilyId = '30000000-0000-4000-8000-000000000033';
        final profile = ChildProfile(
          id: 'child-1',
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: const [],
          resetFrequency: ResetFrequency.daily,
          lastResetAt: DateTime.utc(2026, 12, 27),
        );
        await storage.saveProfiles([profile]);
        await storage.saveActiveChildId(profile.id);
        await storage.saveAuthUsers([
          UserAccount(
            id: userId,
            email: 'parent@example.com',
            provider: AuthProvider.email,
            familyId: staleFamilyId,
            createdAt: DateTime.utc(2026, 12, 27),
          ),
        ]);
        await storage.saveCurrentUserId(userId);

        final service = await PowerSyncService.open(
          legacyStorage: storage,
          databasePath: '${directory.path}/test.sqlite',
          initializeSupabase: false,
        );
        addTearDown(service.dispose);
        await service.database.execute(
          'UPDATE children SET family_id = ? WHERE id = ?',
          [activeFamilyId, profile.id],
        );

        await service.onSignedIn(userId: userId, familyId: staleFamilyId);
        final staleHydration = service.hydrateChartCacheFromPowerSync(storage);
        await service.onSignedIn(userId: userId, familyId: activeFamilyId);

        expect(await staleHydration, isFalse);
        expect(storage.loadProfiles(), [profile]);
        expect(storage.loadActiveChildId(), profile.id);
      },
    );

    test(
      'hydrates the signed-in family when the storage family is empty',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);

        final storage = await _memoryStorage();
        await storage.saveAuthUsers([
          UserAccount(
            id: 'other',
            email: 'other@example.com',
            provider: AuthProvider.email,
            familyId: 'empty-family',
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ]);
        await storage.saveCurrentUserId('other');
        await storage.saveProfiles([
          ChildProfile(
            id: 'stale-child',
            name: 'Stale child',
            avatarEmoji: '🌟',
            avatarColorValue: 0xFF2D7D6F,
            prizes: const [],
            resetFrequency: ResetFrequency.daily,
            lastResetAt: DateTime.utc(2026, 12, 27),
          ),
        ]);
        await storage.saveActiveChildId('stale-child');

        await harness.service.onSignedIn(userId: _ownerId, familyId: _familyId);

        final changed = await harness.service.hydrateChartCacheFromPowerSync(
          storage,
          force: true,
        );

        expect(changed, isTrue);
        final profiles = storage.loadProfiles();
        expect(profiles, hasLength(1));
        expect(profiles.single.id, _childId);
        expect(profiles.single.name, 'Maya');
        expect(storage.loadActiveChildId(), _childId);
      },
    );

    test(
      'addChild reloads the signed-in family when the storage family is stale',
      () async {
        final harness = await _openHarness();
        addTearDown(harness.dispose);
        await _seedFamily(harness);

        final storage = await _memoryStorage();
        await storage.saveAuthUsers([
          UserAccount(
            id: 'other',
            email: 'other@example.com',
            provider: AuthProvider.email,
            familyId: 'empty-family',
            createdAt: DateTime.utc(2026, 1, 1),
          ),
        ]);
        await storage.saveCurrentUserId('other');
        await storage.saveProfiles([
          ChildProfile(
            id: 'stale-child',
            name: 'Stale child',
            avatarEmoji: '🌟',
            avatarColorValue: 0xFF2D7D6F,
            prizes: const [],
            resetFrequency: ResetFrequency.daily,
            lastResetAt: DateTime.utc(2026, 12, 27),
          ),
        ]);
        await storage.saveActiveChildId('stale-child');

        await harness.service.onSignedIn(userId: _ownerId, familyId: _familyId);

        final container = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            powerSyncServiceProvider.overrideWithValue(harness.service),
          ],
        );
        addTearDown(container.dispose);

        final profile = await container
            .read(chartControllerProvider.notifier)
            .addChild(
              name: 'Noah',
              avatarEmoji: '🌟',
              avatarColorValue: 0xFF2D7D6F,
              prizes: [
                PrizeConfig(
                  id: 'prize-noah',
                  name: 'Ice cream treat',
                  emoji: '🍦',
                  category: PrizeCategory.treat,
                  colorValue: 0xFFE09132,
                  period: PrizePeriod.daily,
                  isActive: true,
                ),
              ],
              resetFrequency: ResetFrequency.daily,
            );

        await _settle(200);
        final state = container.read(chartControllerProvider);
        expect(
          state.profiles.any((child) => child.id == profile.id),
          isTrue,
          reason: 'the newly created child must be visible',
        );
        expect(
          state.profiles.any((child) => child.id == 'stale-child'),
          isFalse,
          reason: 'a stale storage family must not clobber the chart',
        );
      },
    );

    test('PowerSync remains the durable source after legacy cutover', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final temp = await Directory.systemTemp.createTemp(
        'mercy_chart_source_of_truth_',
      );
      PowerSyncService? firstService;
      PowerSyncService? secondService;
      addTearDown(() async {
        await firstService?.dispose();
        await secondService?.dispose();
        if (temp.existsSync()) {
          await temp.delete(recursive: true);
        }
      });

      const userId = '10000000-0000-4000-8000-000000000011';
      const familyId = '20000000-0000-4000-8000-000000000022';
      const childId = '30000000-0000-4000-8000-000000000033';
      final createdAt = DateTime.utc(2026, 12, 27);
      await storage.saveAuthUsers([
        UserAccount(
          id: userId,
          email: 'parent@example.com',
          provider: AuthProvider.email,
          familyId: familyId,
          createdAt: createdAt,
        ),
      ]);
      await storage.saveFamilies([
        Family(
          id: familyId,
          ownerId: userId,
          name: 'Current Family',
          createdAt: createdAt,
        ),
      ]);
      await storage.saveFamilyMembers([
        FamilyMember(
          familyId: familyId,
          userId: userId,
          role: FamilyRole.owner,
          joinedAt: createdAt,
        ),
      ]);
      await storage.saveProfiles([
        ChildProfile(
          id: childId,
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: const [],
          currentXCount: 1,
          resetFrequency: ResetFrequency.daily,
          lastResetAt: createdAt,
        ),
      ]);
      await storage.saveActiveChildId(childId);
      await storage.saveThemeMode(ThemeMode.dark);
      await storage.saveCurrentUserId(userId);

      final databasePath = '${temp.path}/mercy_chart.sqlite';
      firstService = await PowerSyncService.open(
        legacyStorage: storage,
        databasePath: databasePath,
        initializeSupabase: false,
      );

      expect(storage.isPowerSyncSourceOfTruth, isTrue);
      expect(storage.loadProfiles().single.name, 'Maya');
      expect(storage.loadFamilies().single.id, familyId);
      expect(storage.loadFamilyMembers().single.userId, userId);
      expect(prefs.getString('mercy_chart_profiles_v1'), isNull);
      expect(prefs.getString('mercy_chart_families_v1'), isNull);
      expect(storage.loadThemeMode(), ThemeMode.dark);
      expect(storage.loadCurrentUserId(), userId);

      await storage.saveProfiles([
        storage.loadProfiles().single.copyWith(name: 'Maya Updated'),
      ]);
      expect(
        (await firstService.database.getAll(
          'SELECT name FROM children WHERE id = ?',
          [childId],
        )).single['name'],
        'Maya Updated',
      );
      expect(prefs.getString('mercy_chart_profiles_v1'), isNull);
      await storage.saveFamilies([
        storage.loadFamilies().single.copyWith(name: 'Current Family Updated'),
      ]);
      expect(
        (await firstService.database.getAll(
          'SELECT name FROM families WHERE id = ?',
          [familyId],
        )).single['name'],
        'Current Family Updated',
      );

      await firstService.dispose();
      firstService = null;
      await prefs.setString(
        'mercy_chart_profiles_v1',
        jsonEncode([
          ChildProfile(
            id: 'legacy-stale-child',
            name: 'Stale duplicate',
            avatarEmoji: '🌟',
            avatarColorValue: 0xFF2D7D6F,
            prizes: const [],
            resetFrequency: ResetFrequency.daily,
            lastResetAt: createdAt,
          ).toJson(),
        ]),
      );

      final restoredStorage = StorageService(prefs);
      secondService = await PowerSyncService.open(
        legacyStorage: restoredStorage,
        databasePath: databasePath,
        initializeSupabase: false,
      );

      expect(restoredStorage.loadProfiles().map((profile) => profile.name), [
        'Maya Updated',
      ]);
      expect(
        restoredStorage.loadFamilies().single.name,
        'Current Family Updated',
      );
      expect(restoredStorage.loadActiveChildId(), childId);
      expect(prefs.getString('mercy_chart_profiles_v1'), isNull);
      expect(restoredStorage.loadThemeMode(), ThemeMode.dark);
      expect(restoredStorage.loadCurrentUserId(), userId);
    });
    test(
      'only mirrors the active family when legacy data has stale families',
      () async {
        final temp = await Directory.systemTemp.createTemp(
          'mercy_chart_family_scope_',
        );
        addTearDown(() async {
          if (temp.existsSync()) {
            await temp.delete(recursive: true);
          }
        });
        final storage = await _memoryStorage();
        const ownerId = '10000000-0000-4000-8000-000000000001';
        const activeFamilyId = '20000000-0000-4000-8000-000000000002';
        const staleFamilyId = '30000000-0000-4000-8000-000000000003';
        const activeInviteCode = 'ACTIVE12';
        const staleInviteCode = 'STALE123';

        await storage.saveAuthUsers([
          UserAccount(
            id: ownerId,
            email: 'parent@example.com',
            provider: AuthProvider.email,
            familyId: activeFamilyId,
            createdAt: DateTime.utc(2026, 12, 27),
          ),
        ]);
        await storage.saveFamilies([
          Family(
            id: activeFamilyId,
            ownerId: ownerId,
            name: 'Current Family',
            createdAt: DateTime.utc(2026, 12, 27),
          ),
          Family(
            id: staleFamilyId,
            ownerId: 'old-owner',
            name: 'Stale Family',
            createdAt: DateTime.utc(2025, 12, 27),
          ),
        ]);
        await storage.saveFamilyMembers([
          FamilyMember(
            familyId: activeFamilyId,
            userId: ownerId,
            role: FamilyRole.owner,
            joinedAt: DateTime.utc(2026, 12, 27),
          ),
          FamilyMember(
            familyId: staleFamilyId,
            userId: 'old-owner',
            role: FamilyRole.owner,
            joinedAt: DateTime.utc(2025, 12, 27),
          ),
        ]);
        await storage.saveFamilyInvites([
          FamilyInvite(
            code: activeInviteCode,
            familyId: activeFamilyId,
            createdByUserId: ownerId,
            createdAt: DateTime.utc(2026, 12, 27),
            expiresAt: DateTime.utc(2027, 1, 3),
          ),
          FamilyInvite(
            code: staleInviteCode,
            familyId: staleFamilyId,
            createdByUserId: 'old-owner',
            createdAt: DateTime.utc(2025, 12, 27),
            expiresAt: DateTime.utc(2026, 1, 3),
          ),
        ]);
        await storage.saveCurrentUserId(ownerId);

        final service = await PowerSyncService.open(
          legacyStorage: storage,
          databasePath: '${temp.path}/mercy_chart.sqlite',
          initializeSupabase: false,
        );
        addTearDown(service.dispose);

        expect(
          (await service.database.getAll('SELECT id FROM families'))
              .map((row) => row['id']),
          [activeFamilyId],
        );
        expect(
          (await service.database.getAll(
            'SELECT family_id FROM family_members',
          )).map((row) => row['family_id']),
          [activeFamilyId],
        );
        expect(
          (await service.database.getAll('SELECT code FROM invites'))
              .map((row) => row['code']),
          [activeInviteCode],
        );

        final operations = await _crudEntries(service.database);
        expect(
          operations
              .where((op) => op['type'] == 'families')
              .map((op) => op['id']),
          [activeFamilyId],
        );
        expect(
          operations
              .where((op) => op['type'] == 'family_members')
              .map((op) => op['data']['family_id']),
          [activeFamilyId],
        );
        expect(
          operations
              .where((op) => op['type'] == 'invites')
              .map((op) => op['data']['code']),
          [activeInviteCode],
        );
      },
    );

    test('migrates profiles, prizes, chart_state, and x_marks once', () async {
      final harness = await _openHarness();
      addTearDown(harness.dispose);
      final storage = await _memoryStorage();
      final resetAt = DateTime.utc(2026, 12, 20, 8);
      final firstMark = XMark(
        timestamp: DateTime.utc(2026, 12, 20, 9),
        note: 'Helped with dishes',
        childId: 'legacy-child',
        prizeId: 'legacy-prize',
        prizeName: 'Cake',
        prizeEmoji: '🎂',
        prizeAwarded: true,
      );
      final secondMark = XMark(
        timestamp: DateTime.utc(2026, 12, 20, 17),
        note: 'Shared toys',
        childId: 'legacy-child',
      );
      final profile = ChildProfile(
        id: 'legacy-child',
        name: 'Maya',
        avatarEmoji: '🦊',
        avatarColorValue: 0xFF123456,
        prizes: const [
          PrizeConfig(
            id: 'legacy-prize',
            name: 'Cake',
            emoji: '🎂',
            category: PrizeCategory.treat,
            colorValue: 0xFFE09132,
            period: PrizePeriod.weekly,
            isActive: true,
          ),
        ],
        currentXCount: 2,
        totalXsPlaced: 5,
        prizesEarned: 1,
        prizeClaimedThisCycle: true,
        resetFrequency: ResetFrequency.weekly,
        xMarks: [firstMark, secondMark],
        lastResetAt: resetAt,
      );
      await storage.saveProfiles([profile]);
      await storage.saveActiveChildId('legacy-child');
      await storage.saveXMarkHistory([firstMark, secondMark]);

      expect(storage.isPowerSyncMigrated(), isFalse);
      final inserted = await harness.service.migrateFromLegacy(storage);
      expect(inserted, 1);
      expect(storage.isPowerSyncMigrated(), isTrue);

      final db = harness.database;
      final childRows = await harness.service.childrenForFamily(
        localOfflineFamilyId,
      );
      expect(childRows, hasLength(1));
      expect(childRows.single['name'], 'Maya');
      expect(childRows.single['avatar_emoji'], '🦊');
      expect(childRows.single['avatar_color'], 0xFF123456);
      expect(childRows.single['reset_frequency'], 'weekly');
      expect(childRows.single['total_xs_placed'], 5);
      expect(childRows.single['prizes_earned'], 1);
      expect(childRows.single['prize_claimed_this_cycle'], 1);

      final prizes = await harness.service.prizesForChild('legacy-child');
      expect(prizes, hasLength(1));
      expect(prizes.single['name'], 'Cake');
      expect(prizes.single['emoji'], '🎂');
      expect(prizes.single['period'], 'weekly');

      final state = await harness.service.chartStateFor('legacy-child');
      expect(state.single['x_count'], 2);
      expect(state.single['last_reset_at'], resetAt.toIso8601String());

      final marks = await harness.service.xMarksForChild('legacy-child');
      expect(marks, hasLength(2));
      final first = marks.firstWhere((m) => m['note'] == 'Helped with dishes');
      expect(first['prize_name'], 'Cake');
      expect(first['prize_awarded'], 1);
      expect(first['timestamp'], firstMark.timestamp.toIso8601String());

      final prefs = await harness.service.database.getAll(
        "SELECT value FROM local_preferences WHERE key = 'active_child_id'",
      );
      expect(prefs.single['value'], 'legacy-child');

      // A second run is a guarded no-op.
      expect(await harness.service.migrateFromLegacy(storage), 0);
      expect(
        await harness.service.childrenForFamily(localOfflineFamilyId),
        hasLength(1),
      );

      // Even if forced, deterministic checks prevent duplicate rows.
      expect(await harness.service.migrateFromLegacy(storage, force: true), 0);
      expect(
        await harness.service.childrenForFamily(localOfflineFamilyId),
        hasLength(1),
      );
      expect(
        await harness.service.prizesForChild('legacy-child'),
        hasLength(1),
      );
      expect(await harness.service.chartStateFor('legacy-child'), hasLength(1));
      expect(
        await harness.service.xMarksForChild('legacy-child'),
        hasLength(2),
      );

      // Migration rows are queued for upload, and reading back into the
      // legacy cache preserves the chart.
      expect(await harness.service.pendingUploadCount(), greaterThan(0));
      expect(
        await harness.service.hydrateChartCacheFromPowerSync(storage),
        isFalse,
      );
      final loadedProfiles = storage.loadProfiles();
      expect(loadedProfiles, hasLength(1));
      expect(loadedProfiles.single.currentXCount, 2);
      expect(loadedProfiles.single.xMarks, hasLength(2));
      expect(storage.loadXMarkHistory(), hasLength(2));
      expect(await db.getAll('SELECT id FROM x_marks'), hasLength(2));
    });

    test(
      'open() initializes SQLite in documents path and marks migration',
      () async {
        final temp = await Directory.systemTemp.createTemp('mercy_chart_open_');
        addTearDown(() async {
          if (temp.existsSync()) {
            await temp.delete(recursive: true);
          }
        });
        final storage = await _memoryStorage();
        await storage.saveProfiles([
          ChildProfile(
            id: 'legacy-child',
            name: 'Maya',
            avatarEmoji: '🌟',
            avatarColorValue: 0xFF2D7D6F,
            prizes: const [
              PrizeConfig(
                id: 'p1',
                name: 'Treat',
                emoji: '🍦',
                category: PrizeCategory.treat,
                colorValue: 0xFFE09132,
              ),
            ],
            resetFrequency: ResetFrequency.daily,
            lastResetAt: DateTime.utc(2026, 12, 27),
          ),
        ]);

        final service = await PowerSyncService.open(
          legacyStorage: storage,
          databasePath: '${temp.path}/mercy_chart.sqlite',
        );
        addTearDown(service.dispose);

        expect(File('${temp.path}/mercy_chart.sqlite').existsSync(), isTrue);
        expect(storage.isPowerSyncMigrated(), isTrue);
        expect(
          await service.childrenForFamily(localOfflineFamilyId),
          hasLength(1),
        );
        expect(service.syncIndicator.status, SyncIndicatorStatus.offline);
      },
    );

    test(
      'restored owner membership re-mirrors legacy children after membership',
      () async {
        final temp = await Directory.systemTemp.createTemp(
          'mercy_chart_membership_repair_',
        );
        addTearDown(() async {
          if (temp.existsSync()) {
            await temp.delete(recursive: true);
          }
        });
        final storage = await _memoryStorage();
        const userId = '10000000-0000-4000-8000-000000000001';
        const familyId = '20000000-0000-4000-8000-000000000002';
        const childId = '30000000-0000-4000-8000-000000000003';
        await storage.saveAuthUsers([
          UserAccount(
            id: userId,
            email: 'parent@example.com',
            provider: AuthProvider.email,
            familyId: familyId,
            createdAt: DateTime.utc(2026, 12, 27),
          ),
        ]);
        await storage.saveFamilies([
          Family(
            id: familyId,
            ownerId: userId,
            name: 'Parent Family',
            createdAt: DateTime.utc(2026, 12, 27),
          ),
        ]);
        await storage.saveCurrentUserId(userId);
        await storage.saveProfiles([
          ChildProfile(
            id: childId,
            name: 'Maya',
            avatarEmoji: '🌟',
            avatarColorValue: 0xFF2D7D6F,
            prizes: const [],
            resetFrequency: ResetFrequency.daily,
            lastResetAt: DateTime.utc(2026, 12, 27),
          ),
        ]);

        final service = await PowerSyncService.open(
          legacyStorage: storage,
          databasePath: '${temp.path}/mercy_chart.sqlite',
        );
        addTearDown(service.dispose);
        await _clearCrudQueue(service.database);
        await service.database.execute('DELETE FROM children WHERE id = ?', [
          childId,
        ]);
        await _clearCrudQueue(service.database);

        await storage.saveFamilyMembers([
          FamilyMember(
            familyId: familyId,
            userId: userId,
            role: FamilyRole.owner,
            joinedAt: DateTime.utc(2026, 12, 27),
          ),
        ]);

        expect(await service.childrenForFamily(familyId), hasLength(1));
        final ops = await _crudEntries(service.database);
        final membershipIndex = ops.indexWhere(
          (op) => op['type'] == 'family_members' && op['op'] == 'PUT',
        );
        final childIndex = ops.indexWhere(
          (op) => op['type'] == 'children' && op['op'] == 'PUT',
        );
        expect(membershipIndex, greaterThanOrEqualTo(0));
        expect(childIndex, greaterThan(membershipIndex));
      },
    );
  });

  group('MC-051 sync activation and legacy upload ordering', () {
    test('owner sign-in connects before the remote family exists', () async {
      const userId = '10000000-0000-4000-8000-000000000001';
      const familyId = '20000000-0000-4000-8000-000000000002';
      final httpClient = _FakeSupabaseHttpClient(
        familyMembersUpsertError: const {
          'code': '23503',
          'message': 'insert or update on table "family_members" violates foreign key constraint',
          'details': null,
          'hint': null,
        },
      );
      final supabase = await _cloudSupabaseClient(
        userId: userId,
        httpClient: httpClient,
      );
      final connects = <ConnectRequest>[];
      final harness = await _openHarness(
        config: const AppConfig(
          supabaseUrl: 'https://example.supabase.co',
          supabasePublishableKey: 'publishable-key',
          powersyncUrl: 'https://example.powersync.test',
        ),
        supabaseClient: supabase,
        connectOverride: (request) async {
          connects.add(request);
        },
      );
      addTearDown(harness.dispose);
      await _seedFamily(harness, familyId: familyId, ownerId: userId);
      await _seedLocalUser(
        harness,
        id: userId,
        email: 'owner@example.com',
        familyId: familyId,
      );
      await _clearCrudQueue(harness.database);

      await harness.service.onSignedIn(
        userId: userId,
        familyId: familyId,
        ownerFamilyId: familyId,
        email: 'owner@example.com',
        accessToken: 'test-access-token',
      );

      expect(connects, hasLength(1));
      expect(
        httpClient.requests.where(
          (request) => request.contains('/rest/v1/family_members'),
        ),
        isEmpty,
      );
    });

    test(
      'restored session still connects when owner membership lookup fails',
      () async {
        const userId = '10000000-0000-4000-8000-000000000001';
        const familyId = '20000000-0000-4000-8000-000000000002';
        final now = DateTime.utc(2026, 12, 27);
        final storage = await _memoryStorage();
        await storage.saveAuthUsers([
          UserAccount(
            id: userId,
            email: 'parent@example.com',
            provider: AuthProvider.email,
            familyId: familyId,
            createdAt: now,
          ),
        ]);
        await storage.saveFamilies([
          Family(id: familyId, ownerId: userId, name: 'Family', createdAt: now),
        ]);
        await storage.saveFamilyMembers([
          FamilyMember(
            familyId: familyId,
            userId: userId,
            role: FamilyRole.owner,
            joinedAt: now,
          ),
        ]);
        await storage.saveCurrentUserId(userId);

        final supabase = await _cloudSupabaseClient(userId: userId);
        final connects = <ConnectRequest>[];
        final harness = await _openHarness(
          config: const AppConfig(
            supabaseUrl: 'https://example.supabase.co',
            supabasePublishableKey: 'publishable-key',
            powersyncUrl: 'https://example.powersync.test',
          ),
          supabaseClient: supabase,
          connectOverride: (request) async {
            connects.add(request);
          },
        );
        addTearDown(harness.dispose);
        final remote = _FailingOwnerLookupRemoteAuth(
          RemoteAuthSession(
            userId: userId,
            email: 'parent@example.com',
            accessToken: 'test-token',
            expiresAt: DateTime.utc(2027, 1, 1),
          ),
        );
        final container = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            powerSyncServiceProvider.overrideWithValue(harness.service),
            authServiceProvider.overrideWithValue(
              AuthService(
                storageService: storage,
                remoteAuth: remote,
                requireRemoteAuth: true,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(authControllerProvider).isSignedIn, isTrue);
        await _settle(50);
        expect(connects, hasLength(1));
      },
    );

    test(
      'connect failure surfaces unavailable and retries on next sign-in',
      () async {
        const userId = '10000000-0000-4000-8000-000000000001';
        const familyId = '20000000-0000-4000-8000-000000000002';
        final supabase = await _cloudSupabaseClient(userId: userId);
        var attempts = 0;
        final harness = await _openHarness(
          config: const AppConfig(
            supabaseUrl: 'https://example.supabase.co',
            supabasePublishableKey: 'publishable-key',
            powersyncUrl: 'https://example.powersync.test',
          ),
          supabaseClient: supabase,
          connectOverride: (request) async {
            attempts++;
            if (attempts == 1) {
              throw StateError('connect failed');
            }
          },
        );
        addTearDown(harness.dispose);
        await _seedFamily(harness, familyId: familyId, ownerId: userId);
        await _seedLocalUser(
          harness,
          id: userId,
          email: 'owner@example.com',
          familyId: familyId,
        );

        await harness.service.onSignedIn(userId: userId, familyId: familyId);
        expect(
          harness.service.syncIndicator.status,
          SyncIndicatorStatus.unavailable,
        );

        await harness.service.onSignedIn(userId: userId, familyId: familyId);
        expect(attempts, 2);
        expect(
          harness.service.syncIndicator.status,
          isNot(SyncIndicatorStatus.unavailable),
        );
      },
    );

    test('legacy migration queues family and owner before children', () async {
      final temp = await Directory.systemTemp.createTemp(
        'mercy_chart_legacy_order_',
      );
      addTearDown(() async {
        if (temp.existsSync()) {
          await temp.delete(recursive: true);
        }
      });
      final storage = await _memoryStorage();
      const ownerId = '10000000-0000-4000-8000-000000000001';
      const familyId = '20000000-0000-4000-8000-000000000002';
      final now = DateTime.utc(2026, 12, 27);
      await storage.saveAuthUsers([
        UserAccount(
          id: ownerId,
          email: 'parent@example.com',
          provider: AuthProvider.email,
          familyId: familyId,
          createdAt: now,
        ),
      ]);
      await storage.saveFamilies([
        Family(id: familyId, ownerId: ownerId, name: 'Family', createdAt: now),
      ]);
      await storage.saveFamilyMembers([
        FamilyMember(
          familyId: familyId,
          userId: ownerId,
          role: FamilyRole.owner,
          joinedAt: now,
        ),
      ]);
      await storage.saveCurrentUserId(ownerId);
      await storage.saveProfiles([
        ChildProfile(
          id: 'legacy-child',
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: const [],
          resetFrequency: ResetFrequency.daily,
          lastResetAt: now,
        ),
      ]);

      final service = await PowerSyncService.open(
        legacyStorage: storage,
        databasePath: '${temp.path}/mercy_chart.sqlite',
        initializeSupabase: false,
      );
      addTearDown(service.dispose);

      final operations = await _crudEntries(service.database);
      final familyIndex = operations.indexWhere(
        (op) => op['type'] == 'families' && op['op'] == 'PUT',
      );
      final memberIndex = operations.indexWhere(
        (op) => op['type'] == 'family_members' && op['op'] == 'PUT',
      );
      final childIndex = operations.indexWhere(
        (op) => op['type'] == 'children' && op['op'] == 'PUT',
      );
      expect(familyIndex, greaterThanOrEqualTo(0));
      expect(memberIndex, greaterThan(familyIndex));
      expect(childIndex, greaterThan(memberIndex));
    });

    test(
      'local-only legacy rows upload under the signed-in family after sign-in',
      () async {
        final temp = await Directory.systemTemp.createTemp(
          'mercy_chart_legacy_reupload_',
        );
        addTearDown(() async {
          if (temp.existsSync()) {
            await temp.delete(recursive: true);
          }
        });
        final storage = await _memoryStorage();
        final now = DateTime.utc(2026, 12, 27);
        final mark = XMark(
          timestamp: DateTime.utc(2026, 12, 27, 9),
          note: 'Helped out',
          childId: 'legacy-child',
        );
        final profile = ChildProfile(
          id: 'legacy-child',
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: const [
            PrizeConfig(
              id: 'legacy-prize',
              name: 'Cake',
              emoji: '🎂',
              category: PrizeCategory.treat,
              colorValue: 0xFFE09132,
            ),
          ],
          xMarks: [mark],
          lastResetAt: now,
        );
        await storage.saveProfiles([profile]);
        await storage.saveActiveChildId(profile.id);
        await storage.saveXMarkHistory([mark]);

        final service = await PowerSyncService.open(
          legacyStorage: storage,
          databasePath: '${temp.path}/mercy_chart.sqlite',
          initializeSupabase: false,
        );
        addTearDown(service.dispose);
        expect(
          await service.childrenForFamily(localOfflineFamilyId),
          hasLength(1),
        );

        const userId = '10000000-0000-4000-8000-000000000001';
        const familyId = '20000000-0000-4000-8000-000000000002';
        await storage.saveFamilies([
          Family(id: familyId, ownerId: userId, name: 'Family', createdAt: now),
        ]);
        await storage.saveFamilyMembers([
          FamilyMember(
            familyId: familyId,
            userId: userId,
            role: FamilyRole.owner,
            joinedAt: now,
          ),
        ]);
        await storage.saveAuthUsers([
          UserAccount(
            id: userId,
            email: 'parent@example.com',
            provider: AuthProvider.email,
            familyId: familyId,
            createdAt: now,
          ),
        ]);
        await storage.saveCurrentUserId(userId);
        await service.onSignedIn(userId: userId, familyId: familyId);

        final writer = _RecordingWriter();
        final uploader = SupabaseMutationUploader(writer);
        await uploader.drainAllQueuedChanges(service.database);

        final calls = writer.calls;
        expect(
          calls.where(
            (call) =>
                call.values?['family_id']?.toString() == localOfflineFamilyId,
          ),
          isEmpty,
        );
        final familyIndex = calls.indexWhere(
          (call) => call.op == 'insert' && call.table == 'families',
        );
        final memberIndex = calls.indexWhere(
          (call) => call.op == 'insert' && call.table == 'family_members',
        );
        final childIndex = calls.indexWhere(
          (call) => call.op == 'insert' && call.table == 'children',
        );
        final prizeIndex = calls.indexWhere(
          (call) => call.op == 'insert' && call.table == 'prizes',
        );
        final stateIndex = calls.indexWhere(
          (call) => call.op == 'insert' && call.table == 'chart_state',
        );
        final markIndex = calls.indexWhere(
          (call) => call.op == 'insert' && call.table == 'x_marks',
        );
        expect(familyIndex, greaterThanOrEqualTo(0));
        expect(memberIndex, greaterThan(familyIndex));
        expect(childIndex, greaterThan(memberIndex));
        expect(prizeIndex, greaterThan(childIndex));
        expect(stateIndex, greaterThan(childIndex));
        expect(markIndex, greaterThan(childIndex));
        expect(
          calls
              .where((call) => call.op == 'insert' && call.table == 'children')
              .single
              .values?['family_id'],
          familyId,
        );
      },
    );
  });

  group('MC-049 sync indicator state', () {
    test('tooltips match required copy for every state', () {
      expect(const SyncIndicatorState.offline().tooltip, 'Not signed in');
      expect(const SyncIndicatorState.synced().tooltip, 'All changes synced');
      expect(const SyncIndicatorState.pending(1).tooltip, '1 change pending');
      expect(const SyncIndicatorState.pending(3).tooltip, '3 changes pending');
    });
  });
}

// powersync_service.dart

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:powersync/powersync.dart';
import 'package:sqlite_async/sqlite_async.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/models/child_profile.dart';
import '../../domain/models/family.dart';
import '../../domain/models/family_invite.dart';
import '../../domain/models/prize_config.dart';
import '../../domain/models/reset_frequency.dart';
import '../../domain/models/user_account.dart';
import '../../domain/models/x_mark.dart';
import '../../domain/services/family_service.dart'
    show FamilyException, FamilyService;
import '../services/storage_service.dart';
import 'app_config.dart';
import 'backend_write_executor.dart';
import 'mutation_uploader.dart';
import 'powersync_schema.dart';
import 'supabase_authenticator.dart';
import 'sync_indicator_state.dart';

/// Family ID used for data created before a parent has signed in.
///
/// Uses a deterministic UUID so rows remain compatible with Postgres `uuid`
/// columns once synced.
const String localOfflineFamilyId = '00000000-0000-4000-8000-000000000001';

/// Owns the single PowerSync-managed SQLite database for the app lifetime.
///
/// Responsibilities:
/// - open/initialize [PowerSyncDatabase] with [mercyChartSchema];
/// - expose reactive `.watch()` streams for every chart query;
/// - implement the local-first write path (X marks, reset, invites, removal);
/// - migrate legacy SharedPreferences data once;
/// - attach/detach the Supabase backend connector; and
/// - derive the sync indicator state from connection + upload queue status.
class PowerSyncService {
  PowerSyncService._({
    required this.database,
    required this.config,
    SupabaseClient? supabaseClient,
    this._connectOverride,
  }) : _supabase = supabaseClient {
    _updatesSubscription = database.updates.listen((_) {
      _scheduleSyncStateRefresh();
    });
    _statusSubscription = database.statusStream.listen((status) {
      _lastSyncStatus = status;
      developer.log(
        'SyncStatus: connected=${status.connected}, '
        'connecting=${status.connecting}, '
        'downloading=${status.downloading}, '
        'uploading=${status.uploading}, '
        'lastSyncedAt=${status.lastSyncedAt}, '
        'error=${status.anyError}',
        name: 'MercyChart.PowerSync',
      );
      _emitSyncIndicator();
    });
    _authSubscription = supabaseClient?.auth.onAuthStateChange.listen((
      data,
    ) async {
      final event = data.event;
      if (event == AuthChangeEvent.signedIn) {
        final userId = data.session?.user.id;
        if (userId != null) {
          _signedIn = true;
          _currentUserId = userId;
          await _refreshSyncIndicator();
        }
      } else if (event == AuthChangeEvent.signedOut) {
        try {
          await onSignedOut();
        } on Object catch (error, stackTrace) {
          developer.log(
            'PowerSync sign-out cleanup failed.',
            name: 'MercyChart.PowerSync',
            error: error,
            stackTrace: stackTrace,
          );
        }
      } else if (event == AuthChangeEvent.tokenRefreshed) {
        _authenticator?.clearCachedToken();
      }
    });
  }

  static const Uuid _uuid = Uuid();
  static const String inviteCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const String _legacyImportKey = 'legacy_shared_preferences_import_v2';
  static const String _legacyImportCompleteValue = 'complete';
  static final Random _random = Random.secure();

  final PowerSyncDatabase database;
  final AppConfig config;
  final SupabaseClient? _supabase;
  final Future<void> Function(ConnectRequest request)? _connectOverride;
  SupabaseAuthenticator? _authenticator;

  StreamSubscription<void>? _updatesSubscription;
  StreamSubscription<SyncStatus>? _statusSubscription;
  StreamSubscription<AuthState>? _authSubscription;
  final StreamController<SyncIndicatorState> _indicatorController =
      StreamController<SyncIndicatorState>.broadcast();
  SyncIndicatorState _indicator = const SyncIndicatorState.offline();
  SyncStatus? _lastSyncStatus;
  bool _signedIn = false;
  bool _connecting = false;
  bool _connectFailed = false;
  int _connectRetryAttempt = 0;
  Timer? _connectRetryTimer;
  String? _currentUserId;
  String? _signedInFamilyId;
  String? _lastChartHydrationDiagnostic;
  int _pendingChanges = 0;
  Timer? _syncRefreshTimer;

  final Map<String, Set<String>> _knownChildIdsByFamily = {};
  final Map<String, Set<String>> _knownPrizeIdsByChild = {};
  final Map<String, Set<String>> _knownMarkKeysByFamily = {};
  final Set<String> _knownMemberKeys = {};
  final Map<String, String> _knownInviteFamilyByCode = {};
  final Set<String> _knownFamilyIds = {};
  final Set<String> _knownUserIds = {};

  Future<void> _mirrorQueue = Future<void>.value();
  bool _mirroring = false;
  bool _applyingRemoteData = false;
  bool _disposed = false;
  Future<void>? _signedOutCleanup;
  int _chartWriteEpoch = 0;

  /// Queues a write behind the legacy mirror so direct chart transactions and
  /// mirror snapshots cannot interleave and delete freshly created rows.
  Future<T> _enqueueExclusive<T>(Future<T> Function() action) {
    final result = _mirrorQueue.catchError((_) {}).then((_) => action());
    _mirrorQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  // ---------------------------------------------------------------------------
  // Construction / lifecycle
  // ---------------------------------------------------------------------------

  /// Opens the database, initializes Supabase when configured, imports legacy
  /// data once, and hydrates [legacyStorage] as an in-memory compatibility
  /// cache backed by PowerSync.
  static Future<PowerSyncService> open({
    AppConfig config = const AppConfig(),
    StorageService? legacyStorage,
    String? databasePath,
    SupabaseClient? supabaseClient,
    bool initializeSupabase = true,
  }) async {
    SupabaseClient? client = supabaseClient;
    if (client == null && config.isCloudEnabled && initializeSupabase) {
      try {
        await Supabase.initialize(
          url: config.supabaseUrl,
          publishableKey: config.supabasePublishableKey,
        );
        client = Supabase.instance.client;
      } on Object catch (error) {
        developer.log(
          'Supabase unavailable, continuing offline: $error',
          name: 'MercyChart.PowerSync',
        );
      }
    }

    final path =
        databasePath ??
        (kIsWeb
            ? 'mercy_chart_powersync.sqlite'
            : '${(await getApplicationDocumentsDirectory()).path}/mercy_chart_powersync.sqlite');

    final database = PowerSyncDatabase(schema: mercyChartSchema, path: path);
    await database.initialize();

    final initialSession = client?.auth.currentSession;
    if (initialSession?.user.isAnonymous == true) {
      await database.disconnectAndClear();
      await legacyStorage?.discardAnonymousAccountData();
      final authClient = client;
      if (authClient == null) {
        throw StateError('Supabase Auth client is unavailable.');
      }
      try {
        await authClient.auth.signOut();
      } on Exception catch (error, stackTrace) {
        developer.log(
          'Could not end the anonymous Supabase session.',
          name: 'MercyChart.Auth',
          error: error,
          stackTrace: stackTrace,
        );
        rethrow;
      }
    }

    final service = PowerSyncService._(
      database: database,
      config: config,
      supabaseClient: client,
    );

    if (legacyStorage != null) {
      if (!await service._legacyImportComplete()) {
        // Families and owner memberships must be uploaded before any chart
        // rows that depend on them, so mirror them ahead of the chart import.
        await service._mirrorFamilyData(legacyStorage, preserveExisting: true);
        await service._mirrorAuthUsers(legacyStorage, preserveExisting: true);
        await service.migrateFromLegacy(legacyStorage, force: true);
        await service._mirrorPreferences(legacyStorage);
        await service._markLegacyImportComplete();
      }

      legacyStorage.setChangeListener(service._handleLegacyStorageChanged);
      await service.hydrateAuthUsersFromPowerSync(legacyStorage);
      await service.hydrateFamilyCacheFromPowerSync(legacyStorage);
      await service.hydrateChartCacheFromPowerSync(legacyStorage, force: true);
      legacyStorage.usePowerSyncAsSourceOfTruth();
      service._seedKnownFromLegacy(legacyStorage);
      await legacyStorage.clearLegacySyncedData();
    }

    final signedInSession = client?.auth.currentSession;
    if (service.isCloudConfigured &&
        signedInSession != null &&
        !signedInSession.user.isAnonymous) {
      service._signedIn = true;
      service._currentUserId = signedInSession.user.id;
    }

    return service;
  }

  /// Creates a service around an already opened database. Primarily useful
  /// for tests that want full control over the local file.
  factory PowerSyncService.forTesting({
    required PowerSyncDatabase database,
    AppConfig config = const AppConfig(),
    SupabaseClient? supabaseClient,
    Future<void> Function(ConnectRequest request)? connectOverride,
  }) {
    return PowerSyncService._(
      database: database,
      config: config,
      supabaseClient: supabaseClient,
      connectOverride: connectOverride,
    );
  }

  bool get isSignedIn => _signedIn;
  String? get currentUserId => _currentUserId;
  String? get signedInFamilyId => _signedInFamilyId;
  SupabaseClient? get supabaseClient => _supabase;
  bool get isCloudConfigured => config.isCloudEnabled;
  SyncStatus? get lastSyncStatus => _lastSyncStatus;

  Future<void> dispose() async {
    _disposed = true;
    _syncRefreshTimer?.cancel();
    _connectRetryTimer?.cancel();
    await _updatesSubscription?.cancel();
    await _statusSubscription?.cancel();
    await _authSubscription?.cancel();
    await _indicatorController.close();
    await database.close();
  }

  // ---------------------------------------------------------------------------
  // Auth / connection lifecycle (MC-043, MC-048, MC-049)
  // ---------------------------------------------------------------------------

  /// Called after sign-in/sign-up/OAuth. Connects PowerSync when Supabase and
  /// PowerSync credentials are configured; otherwise the local database stays
  /// offline-first and accumulates uploads until cloud mode is available.
  Future<void> onSignedIn({
    required String userId,
    String? familyId,
    // Kept for call-site compatibility. Owner membership is uploaded by
    // PowerSync itself after the family row, so no REST preflight is needed.
    String? ownerFamilyId,
    String? email,
    String? accessToken,
  }) async {
    _signedIn = true;
    _currentUserId = userId;
    _signedInFamilyId = familyId;

    if (familyId != null && familyId.isNotEmpty) {
      try {
        await _rebaseLocalOfflineQueue(familyId);
      } on Object catch (error, stackTrace) {
        // Local queue repair must never prevent PowerSync from connecting;
        // the uploader still skips sentinel rows if repair is incomplete.
        developer.log(
          'Could not rebase local-only guest rows on sign-in.',
          name: 'MercyChart.PowerSync',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    await _refreshSyncIndicator();

    if (!isCloudConfigured) {
      return _emitSyncIndicator();
    }

    await _connect();
  }

  /// Re-queues rows created before sign-in under the signed-in family.
  ///
  /// Guest writes were queued against [localOfflineFamilyId], which must never
  /// be uploaded. Once a real family is known, discard those queued guest
  /// transactions and re-insert the local rows so PowerSync uploads them in
  /// dependency order (families -> members -> children -> dependents).
  Future<void> _rebaseLocalOfflineQueue(String familyId) async {
    if (familyId == localOfflineFamilyId) return;

    final transactions = await database.getCrudTransactions().toList();
    final guestChildIds = <String>{};
    final localOfflineChildren = await database.getAll(
      'SELECT id FROM children WHERE family_id = ?',
      [localOfflineFamilyId],
    );
    for (final row in localOfflineChildren) {
      guestChildIds.add(row['id'] as String);
    }
    final rebasedChildIds = <String>{};
    for (final transaction in transactions) {
      for (final entry in transaction.crud) {
        if (entry.table != 'children') continue;
        if (entry.opData?['family_id'] == localOfflineFamilyId) {
          guestChildIds.add(entry.id);
        } else if (entry.op == UpdateType.put &&
            entry.opData?['family_id'] == familyId) {
          rebasedChildIds.add(entry.id);
        }
      }
    }
    if (guestChildIds.isEmpty) return;

    final guestRowKeys = <String>{};
    for (final childId in guestChildIds) {
      guestRowKeys.add('children|$childId');
      for (final table in _childDependentTables) {
        final rows = await database.getAll(
          'SELECT id FROM "$table" WHERE child_id = ?',
          [childId],
        );
        for (final row in rows) {
          guestRowKeys.add('$table|${row['id']}');
        }
      }
    }
    for (final transaction in transactions) {
      for (final entry in transaction.crud) {
        if (_childDependentTables.contains(entry.table)) {
          final childId = entry.opData?['child_id'];
          if (childId is String && guestChildIds.contains(childId)) {
            guestRowKeys.add('${entry.table}|${entry.id}');
          }
        }
      }
    }

    bool isGuestEntry(CrudEntry entry) {
      if (entry.table == 'families' && entry.id == localOfflineFamilyId) {
        return true;
      }
      if (entry.opData?['family_id'] == familyId) return false;
      if (entry.opData?['family_id'] == localOfflineFamilyId) return true;
      return guestRowKeys.contains('${entry.table}|${entry.id}');
    }

    var leadingGuestTransactions = 0;
    for (final transaction in transactions) {
      if (transaction.crud.every(isGuestEntry)) {
        leadingGuestTransactions++;
      } else {
        break;
      }
    }
    if (leadingGuestTransactions > 0) {
      await transactions[leadingGuestTransactions - 1].complete();
    }

    final childrenToRebase = guestChildIds
        .where((id) => !rebasedChildIds.contains(id))
        .toSet();
    if (childrenToRebase.isEmpty) return;

    final childRows = <Map<String, Object?>>[];
    final prizeRows = <Map<String, Object?>>[];
    final stateRows = <Map<String, Object?>>[];
    final markRows = <Map<String, Object?>>[];
    for (final childId in childrenToRebase) {
      final children = await database.getAll(
        'SELECT * FROM children WHERE id = ?',
        [childId],
      );
      if (children.isNotEmpty) {
        childRows.add(<String, Object?>{
          ...children.first,
          'family_id': familyId,
        });
      }
      for (final row in await database.getAll(
        'SELECT * FROM prizes WHERE child_id = ?',
        [childId],
      )) {
        prizeRows.add(Map<String, Object?>.from(row));
      }
      for (final row in await database.getAll(
        'SELECT * FROM chart_state WHERE child_id = ?',
        [childId],
      )) {
        stateRows.add(Map<String, Object?>.from(row));
      }
      for (final row in await database.getAll(
        'SELECT * FROM x_marks WHERE child_id = ?',
        [childId],
      )) {
        markRows.add(Map<String, Object?>.from(row));
      }
    }

    await database.writeTransaction((tx) async {
      for (final row in childRows) {
        await _deleteAndReinsertRow(tx, 'children', row);
      }
      for (final row in prizeRows) {
        await _deleteAndReinsertRow(tx, 'prizes', row);
      }
      for (final row in stateRows) {
        await _deleteAndReinsertRow(tx, 'chart_state', row);
      }
      for (final row in markRows) {
        await _deleteAndReinsertRow(tx, 'x_marks', row);
      }
    });
  }

  static const Set<String> _childDependentTables = {
    'prizes',
    'chart_state',
    'x_marks',
  };

  Future<void> _deleteAndReinsertRow(
    SqliteWriteContext tx,
    String table,
    Map<String, Object?> row,
  ) async {
    final id = row['id'];
    if (id == null) return;
    final columns = row.keys.map((column) => '"$column"').join(', ');
    final placeholders = List<String>.filled(row.length, '?').join(', ');
    await tx.execute('DELETE FROM "$table" WHERE id = ?', [id]);
    await tx.execute(
      'INSERT INTO "$table" ($columns) VALUES ($placeholders)',
      row.values.toList(growable: false),
    );
  }

  Future<void> _connect() async {
    if (!isCloudConfigured) {
      developer.log(
        'Skipping PowerSync connect: cloud config missing ($config). '
        'Run with --dart-define-from-file=.env.',
        name: 'MercyChart.PowerSync',
      );
      return _emitSyncIndicator();
    }

    final client = _supabase;
    final session = client?.auth.currentSession;
    if (client == null || session == null || session.user.isAnonymous) {
      developer.log(
        'Skipping PowerSync connect: a permanent Supabase Auth session is required.',
        name: 'MercyChart.PowerSync',
      );
      return _emitSyncIndicator();
    }

    if (_connecting) return;
    _connecting = true;
    try {
      final authenticator = SupabaseAuthenticator();
      _authenticator = authenticator;
      final uploader = SupabaseMutationUploader(SupabaseWriteExecutor(client));

      developer.log(
        'Connecting to PowerSync endpoint ${config.powersyncUrl}...',
        name: 'MercyChart.PowerSync',
      );
      final request = ConnectRequest(
        endpoint: config.powersyncUrl,
        authenticator: authenticator,
        uploader: uploader,
      );
      final connectOverride = _connectOverride;
      if (connectOverride != null) {
        await connectOverride(request);
      } else {
        await database.connect(connector: request);
      }
      _connectFailed = false;
      _connectRetryAttempt = 0;
      _connectRetryTimer?.cancel();
      _connectRetryTimer = null;
    } on Object catch (error, stackTrace) {
      _connectFailed = true;
      developer.log(
        'PowerSync connect failed; staying offline and retrying: $error',
        name: 'MercyChart.PowerSync',
        error: error,
        stackTrace: stackTrace,
      );
      _scheduleConnectRetry();
    } finally {
      _connecting = false;
      await _refreshSyncIndicator();
    }
  }

  void _scheduleConnectRetry() {
    if (_disposed || !_signedIn) return;
    _connectRetryTimer?.cancel();
    final delaySeconds = min(5 * (1 << min(_connectRetryAttempt, 3)), 60);
    _connectRetryAttempt++;
    _connectRetryTimer = Timer(Duration(seconds: delaySeconds), () {
      if (_disposed || !_signedIn) return;
      unawaited(_connect());
    });
  }

  /// Disconnects and clears account data when the parent signs out.
  ///
  /// Pending writes prevent cleanup so they cannot be uploaded under another
  /// account or silently discarded.
  Future<void> onSignedOut() {
    final existingCleanup = _signedOutCleanup;
    if (existingCleanup != null) {
      return existingCleanup;
    }
    final cleanup = _performSignedOut();
    _signedOutCleanup = cleanup;
    return cleanup.whenComplete(() {
      if (identical(_signedOutCleanup, cleanup)) {
        _signedOutCleanup = null;
      }
    });
  }

  Future<void> _performSignedOut() async {
    final pending = await pendingUploadCount();
    if (pending > 0) {
      throw StateError(
        'Cannot clear PowerSync account data while $pending changes are pending upload.',
      );
    }

    _signedIn = false;
    _currentUserId = null;
    _signedInFamilyId = null;
    _authenticator = null;
    _connectFailed = false;
    _connectRetryAttempt = 0;
    _connectRetryTimer?.cancel();
    _connectRetryTimer = null;
    await database.disconnectAndClear();
    _lastSyncStatus = null;
    _pendingChanges = 0;
    _emitSyncIndicator();
  }

  Future<void> disconnect() => onSignedOut();

  /// Number of local changes waiting in PowerSync's upload queue.
  Future<int> pendingUploadCount() async {
    try {
      final rows = await database.getAll(
        'SELECT COUNT(*) AS count FROM ps_crud',
      );
      if (rows.isEmpty) {
        return 0;
      }
      return (rows.first['count'] as num?)?.toInt() ?? 0;
    } on Object {
      return 0;
    }
  }

  /// Current sync indicator state (also available through [syncIndicatorStream]).
  SyncIndicatorState get syncIndicator => _indicator;

  Stream<SyncIndicatorState> syncIndicatorStream() async* {
    await _refreshSyncIndicator();
    yield _indicator;
    yield* _indicatorController.stream;
  }

  Stream<SyncStatus> get connectionStatusStream => database.statusStream;

  void _scheduleSyncStateRefresh() {
    if (_disposed) return;
    _syncRefreshTimer?.cancel();
    _syncRefreshTimer = Timer(const Duration(milliseconds: 20), () {
      _refreshSyncIndicator();
    });
  }

  Future<void> _refreshSyncIndicator() async {
    _pendingChanges = _signedIn ? await pendingUploadCount() : 0;
    _computeIndicator();
    _emitSyncIndicator();
  }

  void _computeIndicator() {
    if (!_signedIn) {
      _indicator = const SyncIndicatorState.offline();
      return;
    }
    if (_connectFailed) {
      _indicator = const SyncIndicatorState.unavailable();
      return;
    }
    final status = _lastSyncStatus;
    final connected =
        status?.connected == true &&
        status?.uploading != true &&
        status?.downloading != true;
    if (connected && _pendingChanges == 0) {
      _indicator = const SyncIndicatorState.synced();
    } else {
      _indicator = SyncIndicatorState.pending(_pendingChanges);
    }
  }

  void _emitSyncIndicator() {
    _computeIndicator();
    if (!_disposed && !_indicatorController.isClosed) {
      _indicatorController.add(_indicator);
    }
  }

  // ---------------------------------------------------------------------------
  // Reactive query subscriptions (MC-045)
  // ---------------------------------------------------------------------------

  List<Map<String, Object?>> _rows(Iterable<Map<String, dynamic>> rows) {
    return rows
        .map((row) => Map<String, Object?>.from(row))
        .toList(growable: false);
  }

  /// `chart_state` for a child, emitted on every local or remote change.
  Stream<List<Map<String, Object?>>> watchChartState(String childId) {
    return database
        .watch(
          'SELECT * FROM chart_state WHERE child_id = ?',
          parameters: [childId],
        )
        .map(_rows);
  }

  /// Child profiles in a family, emitted on every local or remote change.
  Stream<List<Map<String, Object?>>> watchChildren(String familyId) {
    return database
        .watch(
          'SELECT * FROM children WHERE family_id = ? ORDER BY created_at ASC',
          parameters: [familyId],
        )
        .map(_rows);
  }

  /// Active prizes for a child.
  Stream<List<Map<String, Object?>>> watchPrizes(String childId) {
    return database
        .watch(
          'SELECT * FROM prizes WHERE child_id = ? AND is_active = 1 '
          'ORDER BY created_at ASC',
          parameters: [childId],
        )
        .map(_rows);
  }

  /// X mark history for a child ordered newest first.
  Stream<List<Map<String, Object?>>> watchXMarkHistory(String childId) {
    return database
        .watch(
          'SELECT * FROM x_marks WHERE child_id = ? ORDER BY "timestamp" DESC',
          parameters: [childId],
        )
        .map(_rows);
  }

  Stream<List<Map<String, Object?>>> watchInvites(String familyId) {
    return database
        .watch(
          'SELECT * FROM invites WHERE family_id = ? ORDER BY created_at DESC',
          parameters: [familyId],
        )
        .map(_rows);
  }

  Stream<List<Map<String, Object?>>> watchFamilyMembers(String familyId) {
    return database
        .watch(
          'SELECT * FROM family_members WHERE family_id = ? ORDER BY joined_at ASC',
          parameters: [familyId],
        )
        .map(_rows);
  }

  /// Fires whenever a synced family table changes, locally or remotely.
  Stream<void> watchFamilyDataChanges() {
    return database.updates
        .where((notification) => notification.containsAny(syncedTableNames))
        .map((_) {});
  }

  Future<List<Map<String, Object?>>> chartStateFor(String childId) async {
    final rows = await database.getAll(
      'SELECT * FROM chart_state WHERE child_id = ?',
      [childId],
    );
    return _rows(rows);
  }

  Future<List<Map<String, Object?>>> childrenForFamily(String familyId) async {
    final rows = await database.getAll(
      'SELECT * FROM children WHERE family_id = ? ORDER BY created_at ASC',
      [familyId],
    );
    return _rows(rows);
  }

  Future<List<Map<String, Object?>>> prizesForChild(String childId) async {
    final rows = await database.getAll(
      'SELECT * FROM prizes WHERE child_id = ? AND is_active = 1 '
      'ORDER BY created_at ASC',
      [childId],
    );
    return _rows(rows);
  }

  Future<List<Map<String, Object?>>> xMarksForChild(String childId) async {
    final rows = await database.getAll(
      'SELECT * FROM x_marks WHERE child_id = ? ORDER BY "timestamp" DESC',
      [childId],
    );
    return _rows(rows);
  }

  Future<List<Map<String, Object?>>> invitesForFamily(String familyId) async {
    final rows = await database.getAll(
      'SELECT * FROM invites WHERE family_id = ? ORDER BY created_at DESC',
      [familyId],
    );
    return _rows(rows);
  }

  Future<List<Map<String, Object?>>> membersForFamily(String familyId) async {
    final rows = await database.getAll(
      'SELECT * FROM family_members WHERE family_id = ? ORDER BY joined_at ASC',
      [familyId],
    );
    return _rows(rows);
  }

  // ---------------------------------------------------------------------------
  // MC-050 — one-time migration from SharedPreferences
  // ---------------------------------------------------------------------------

  /// Imports legacy offline data into SQLite. Idempotent: guarded by the
  /// SharedPreferences flag and by `INSERT OR IGNORE` on deterministic ids.
  Future<int> migrateFromLegacy(
    StorageService storage, {
    bool force = false,
  }) async {
    if (!force && storage.isPowerSyncMigrated()) {
      return 0;
    }

    final profiles = storage.loadProfiles();
    final history = storage.loadXMarkHistory();
    final activeChildId = storage.loadActiveChildId();
    final familyId = _legacyFamilyId(storage);
    var insertedChildren = 0;

    await database.writeTransaction((tx) async {
      for (final profile in profiles) {
        final existing = await tx.getAll(
          'SELECT id FROM children WHERE id = ?',
          [profile.id],
        );
        if (existing.isEmpty) {
          insertedChildren++;
        }
        final createdAt = profile.lastResetAt.toUtc().toIso8601String();
        await tx.execute(
          'INSERT OR IGNORE INTO children('
          'id, family_id, name, avatar_url, created_at, avatar_emoji, '
          'avatar_color, reset_frequency, total_xs_placed, prizes_earned, '
          'prize_claimed_this_cycle'
          ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            profile.id,
            familyId,
            profile.name,
            '',
            createdAt,
            profile.avatarEmoji,
            profile.avatarColorValue,
            profile.resetFrequency.name,
            profile.totalXsPlaced,
            profile.prizesEarned,
            profile.prizeClaimedThisCycle ? 1 : 0,
          ],
        );

        for (var i = 0; i < profile.prizes.length; i++) {
          final prize = profile.prizes[i];
          await tx.execute(
            'INSERT OR IGNORE INTO prizes('
            'id, child_id, name, image_url, theme_color, category, period, '
            'is_active, created_at, emoji'
            ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              prize.id,
              profile.id,
              prize.name,
              '',
              _colorToThemeColor(prize.colorValue),
              prize.category.name,
              prize.period.name,
              prize.isActive ? 1 : 0,
              createdAt,
              prize.emoji,
            ],
          );
        }

        final existingState = await tx.getAll(
          'SELECT id FROM chart_state WHERE child_id = ?',
          [profile.id],
        );
        if (existingState.isEmpty) {
          await tx.execute(
            'INSERT OR IGNORE INTO chart_state('
            'id, child_id, x_count, last_reset_at, reset_mode'
            ') VALUES (?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              profile.id,
              profile.currentXCount.clamp(0, ChildProfile.maxXs),
              profile.lastResetAt.toUtc().toIso8601String(),
              profile.resetFrequency.name,
            ],
          );
        }

        for (final mark in profile.xMarks) {
          await _insertMigratedMark(tx, mark, familyId: familyId);
        }
      }

      for (final mark in history) {
        await _insertMigratedMark(tx, mark, familyId: familyId);
      }

      if (activeChildId != null && activeChildId.isNotEmpty) {
        await _putLocalPreference(tx, 'active_child_id', activeChildId);
      }
    });

    await storage.markPowerSyncMigrated();
    developer.log(
      'PowerSync migration complete: ${profiles.length} profiles, '
      '${history.length} history marks, $insertedChildren new children.',
      name: 'MercyChart.PowerSync',
    );
    _scheduleSyncStateRefresh();
    return insertedChildren;
  }

  Future<void> _insertMigratedMark(
    SqliteWriteContext tx,
    XMark mark, {
    required String familyId,
  }) async {
    final ts = mark.timestamp.toUtc().toIso8601String();
    final existing = await tx.getAll(
      'SELECT id FROM x_marks WHERE child_id = ? AND "timestamp" = ?',
      [mark.childId, ts],
    );
    if (existing.isNotEmpty) return;
    final child = await tx.getAll(
      'SELECT id FROM children WHERE id = ? AND family_id = ?',
      [mark.childId, familyId],
    );
    if (child.isEmpty) return;
    await tx.execute(
      'INSERT OR IGNORE INTO x_marks('
      'id, child_id, "timestamp", note, created_by, created_at, prize_id, '
      'prize_name, prize_emoji, prize_awarded'
      ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _markId(mark.childId, mark.timestamp),
        mark.childId,
        ts,
        mark.note,
        null,
        ts,
        mark.prizeId,
        mark.prizeName,
        mark.prizeEmoji,
        mark.prizeAwarded == null ? null : (mark.prizeAwarded! ? 1 : 0),
      ],
    );
  }

  String _legacyFamilyId(StorageService storage) =>
      _resolveActiveFamilyId(storage);

  String _resolveActiveFamilyId(StorageService storage) {
    final userId = storage.loadCurrentUserId();
    if (userId != null) {
      final signedInFamilyId = _signedInFamilyId;
      if (_currentUserId == userId &&
          signedInFamilyId != null &&
          signedInFamilyId.isNotEmpty) {
        return signedInFamilyId;
      }
      for (final user in storage.loadAuthUsers()) {
        if (user.id == userId && user.familyId.isNotEmpty) {
          return user.familyId;
        }
      }
    }
    return localOfflineFamilyId;
  }

  bool _isCurrentUserOwner(StorageService storage) {
    final userId = storage.loadCurrentUserId();
    if (userId == null) {
      return false;
    }
    final familyId = _resolveActiveFamilyId(storage);
    return storage.loadFamilyMembers().any(
      (member) =>
          member.familyId == familyId &&
          member.userId == userId &&
          member.isOwner,
    );
  }

  String? _currentFamilyId(StorageService storage) {
    if (storage.loadCurrentUserId() == null) {
      return null;
    }
    return _resolveActiveFamilyId(storage);
  }

  List<Family> _familiesToMirror(StorageService storage) {
    final userId = storage.loadCurrentUserId();
    final familyId = _currentFamilyId(storage);
    if (userId == null || familyId == null) {
      return const [];
    }
    return storage
        .loadFamilies()
        .where(
          (family) => family.id == familyId && family.ownerUserId == userId,
        )
        .toList(growable: false);
  }

  List<FamilyMember> _familyMembersToMirror(StorageService storage) {
    final userId = storage.loadCurrentUserId();
    final familyId = _currentFamilyId(storage);
    if (userId == null || familyId == null) {
      return const [];
    }
    final isOwner = _isCurrentUserOwner(storage);
    return storage
        .loadFamilyMembers()
        .where(
          (member) =>
              member.familyId == familyId &&
              (isOwner || member.userId == userId),
        )
        .toList(growable: false);
  }

  List<FamilyInvite> _familyInvitesToMirror(StorageService storage) {
    final familyId = _currentFamilyId(storage);
    if (familyId == null || !_isCurrentUserOwner(storage)) {
      return const [];
    }
    return storage
        .loadFamilyInvites()
        .where((invite) => invite.familyId == familyId)
        .toList(growable: false);
  }

  String _memberKey(FamilyMember member) =>
      '${member.familyId}|${member.userId}';

  // ---------------------------------------------------------------------------
  // MC-046 — local-first write path
  // ---------------------------------------------------------------------------

  /// Creates a child and its chart rows directly in the PowerSync database.
  Future<void> createChild(ChildProfile profile) async {
    final userId = _currentUserId;
    final familyId = _signedInFamilyId;
    if (!_signedIn || userId == null || familyId == null || familyId.isEmpty) {
      throw StateError('A signed-in family is required to create a child.');
    }

    await _enqueueExclusive(() async {
      _chartWriteEpoch++;
      try {
        await database.writeTransaction((tx) async {
          await _upsertChildProfile(tx, profile, familyId: familyId);
          for (final mark in profile.xMarks) {
            if (mark.childId == profile.id) {
              await _upsertMark(tx, mark, createdBy: userId);
            }
          }
          await _putLocalPreference(tx, 'active_child_id', profile.id);
        });
      } finally {
        _chartWriteEpoch++;
      }

      _knownChildIdsByFamily.putIfAbsent(familyId, () => {}).add(profile.id);
      _knownPrizeIdsByChild[profile.id] = profile.prizes
          .map((prize) => prize.id)
          .toSet();
      _knownMarkKeysByFamily
          .putIfAbsent(familyId, () => {})
          .addAll(
            profile.xMarks
                .where((mark) => mark.childId == profile.id)
                .map((mark) => _markKey(mark.childId, mark.timestamp)),
          );
    });
    _scheduleSyncStateRefresh();
  }

  /// Places one X mark for [childId] in a single local transaction.
  Future<bool> placeX(
    String childId, {
    String? note,
    String? createdBy,
    DateTime? timestamp,
    String? prizeId,
    String? prizeName,
    String? prizeEmoji,
  }) async {
    final now = (timestamp ?? DateTime.now()).toUtc();
    final ts = now.toIso8601String();
    final normalizedNote = XMark.normalizeNote(note);
    final placed = await _enqueueExclusive(() async {
      _chartWriteEpoch++;
      try {
        return await database.writeTransaction((tx) async {
          final child = await tx.getAll(
            'SELECT id, total_xs_placed FROM children WHERE id = ?',
            [childId],
          );
          if (child.isEmpty) return false;

          var state = await tx.getAll(
            'SELECT x_count FROM chart_state WHERE child_id = ?',
            [childId],
          );
          if (state.isEmpty) {
            await tx.execute(
              'INSERT INTO chart_state('
              'id, child_id, x_count, last_reset_at, reset_mode'
              ') VALUES (?, ?, 0, ?, ?)',
              [_uuid.v4(), childId, ts, ResetFrequency.daily.name],
            );
            state = await tx.getAll(
              'SELECT x_count FROM chart_state WHERE child_id = ?',
              [childId],
            );
          }

          final xCount = (state.first['x_count'] as num?)?.toInt() ?? 0;
          if (xCount >= ChildProfile.maxXs) return false;

          await tx.execute(
            'INSERT INTO x_marks('
            'id, child_id, "timestamp", note, created_by, created_at, '
            'prize_id, prize_name, prize_emoji, prize_awarded'
            ') VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
            [
              _uuid.v4(),
              childId,
              ts,
              normalizedNote,
              createdBy,
              ts,
              prizeId,
              prizeName,
              prizeEmoji,
              null,
            ],
          );
          await tx.execute(
            'UPDATE chart_state SET x_count = x_count + 1 '
            'WHERE child_id = ? AND x_count < ?',
            [childId, ChildProfile.maxXs],
          );
          await tx.execute(
            'UPDATE children SET total_xs_placed = total_xs_placed + 1 '
            'WHERE id = ?',
            [childId],
          );
          return true;
        });
      } finally {
        _chartWriteEpoch++;
      }
    });
    _scheduleSyncStateRefresh();
    return placed;
  }

  /// Resets a child's current chart to zero X marks.
  Future<bool> resetChart(String childId, {DateTime? timestamp}) async {
    final ts = (timestamp ?? DateTime.now()).toUtc().toIso8601String();
    final reset = await _enqueueExclusive(() async {
      _chartWriteEpoch++;
      try {
        return await database.writeTransaction((tx) async {
          final state = await tx.getAll(
            'SELECT child_id FROM chart_state WHERE child_id = ?',
            [childId],
          );
          if (state.isEmpty) return false;
          await tx.execute(
            'UPDATE chart_state SET x_count = 0, last_reset_at = ? '
            'WHERE child_id = ?',
            [ts, childId],
          );
          await tx.execute(
            'UPDATE children SET prize_claimed_this_cycle = 0 WHERE id = ?',
            [childId],
          );
          return true;
        });
      } finally {
        _chartWriteEpoch++;
      }
    });
    _scheduleSyncStateRefresh();
    return reset;
  }

  // ---------------------------------------------------------------------------
  // MC-047 — invite, accept-invite and member removal via PowerSync
  // ---------------------------------------------------------------------------

  /// Creates a fresh 8-character invite, invalidating any previous active
  /// invite for the family. Owner-only.
  Future<FamilyInvite> createInvite(
    String familyId, {
    required String createdBy,
    DateTime? now,
  }) async {
    final clock = (now ?? DateTime.now()).toUtc();
    final createdAt = clock.toIso8601String();
    final expiresAt = clock.add(FamilyInvite.validity);
    final expiresIso = expiresAt.toIso8601String();

    return database
        .writeTransaction((tx) async {
          final family = await tx.getAll(
            'SELECT id FROM families WHERE id = ?',
            [familyId],
          );
          if (family.isEmpty) {
            throw const FamilyException('Family not found.');
          }
          final owner = await tx.getAll(
            'SELECT role FROM family_members WHERE family_id = ? AND user_id = ?',
            [familyId, createdBy],
          );
          if (owner.isEmpty || owner.first['role'] != FamilyRole.owner.name) {
            throw const FamilyException(
              'Only the family owner can invite members.',
            );
          }

          await tx.execute(
            'UPDATE invites SET invalidated_at = ? '
            'WHERE family_id = ? AND used_at IS NULL AND cancelled_at IS NULL '
            'AND invalidated_at IS NULL AND expires_at > ?',
            [createdAt, familyId, createdAt],
          );

          final existingRows = await tx.getAll('SELECT code FROM invites');
          final usedCodes = {
            for (final row in existingRows) row['code'] as String? ?? '',
          };
          final code = _generateUniqueCode(usedCodes);

          await tx.execute(
            'INSERT INTO invites('
            'id, family_id, code, expires_at, created_by, created_at'
            ') VALUES (?, ?, ?, ?, ?, ?)',
            [_uuid.v4(), familyId, code, expiresIso, createdBy, createdAt],
          );

          return FamilyInvite(
            code: code,
            familyId: familyId,
            createdByUserId: createdBy,
            createdAt: clock,
            expiresAt: expiresAt,
          );
        })
        .whenComplete(_scheduleSyncStateRefresh);
  }

  /// Accepts an invite inside one local transaction.
  Future<FamilyMember> acceptInvite(
    String inviteCode,
    String userId, {
    DateTime? now,
  }) async {
    final clock = (now ?? DateTime.now()).toUtc();
    final nowIso = clock.toIso8601String();
    final code = inviteCode.trim().toUpperCase();

    final result = await database.writeTransaction((tx) async {
      final inviteRows = await tx.getAll(
        'SELECT * FROM invites WHERE code = ?',
        [code],
      );
      if (inviteRows.isEmpty) {
        throw const FamilyException('Invite code not found.');
      }
      final invite = inviteRows.first;
      final expiresAt = DateTime.tryParse(invite['expires_at'] as String? ?? '')
          ?.toUtc();
      if (expiresAt == null) {
        throw const FamilyException('This invite is no longer active.');
      }
      if (invite['used_at'] != null) {
        throw const FamilyException('This invite has already been used.');
      }
      if (invite['cancelled_at'] != null) {
        throw const FamilyException('This invite is no longer active.');
      }
      if (invite['invalidated_at'] != null) {
        throw const FamilyException(
          'This invite was replaced by a newer invite.',
        );
      }
      if (!clock.isBefore(expiresAt)) {
        throw const FamilyException('This invite has expired.');
      }

      final familyId = invite['family_id'] as String;
      final familyRows = await tx.getAll(
        'SELECT id FROM families WHERE id = ?',
        [familyId],
      );
      if (familyRows.isEmpty) {
        throw const FamilyException(
          'The family for this invite no longer exists.',
        );
      }

      final accountRows = await tx.getAll(
        'SELECT id FROM local_auth_users WHERE id = ?',
        [userId],
      );
      if (accountRows.isEmpty) {
        throw const FamilyException(
          'No account found. Sign up first, then accept the invite.',
        );
      }

      final targetExisting = await tx.getAll(
        'SELECT id FROM family_members WHERE family_id = ? AND user_id = ?',
        [familyId, userId],
      );
      if (targetExisting.isNotEmpty) {
        await tx.execute('DELETE FROM invites WHERE id = ?', [invite['id']]);
        throw const FamilyException("You're already a member of this family.");
      }

      final otherMemberships = await tx.getAll(
        'SELECT fm.family_id, fm.role, f.owner_id, '
        '(SELECT COUNT(*) FROM family_members m2 WHERE m2.family_id = fm.family_id) AS member_count '
        'FROM family_members fm JOIN families f ON f.id = fm.family_id '
        'WHERE fm.user_id = ?',
        [userId],
      );
      if (otherMemberships.isNotEmpty) {
        final other = otherMemberships.first;
        final placeholderFamilyId = other['family_id'] as String;
        final placeholders = await _getPlaceholderFamilyIds(tx);
        final placeholderChildren = await tx.getAll(
          'SELECT id FROM children WHERE family_id = ? LIMIT 1',
          [placeholderFamilyId],
        );
        final isSoloOwnerPlaceholder =
            otherMemberships.length == 1 &&
            other['role'] == FamilyRole.owner.name &&
            other['owner_id'] == userId &&
            ((other['member_count'] as num?)?.toInt() ?? 0) <= 1 &&
            placeholders.contains(placeholderFamilyId) &&
            placeholderChildren.isEmpty;
        if (!isSoloOwnerPlaceholder) {
          throw const FamilyException(FamilyService.alreadyInFamilyMessage);
        }
        await tx.execute('DELETE FROM family_members WHERE family_id = ?', [
          placeholderFamilyId,
        ]);
        await tx.execute('DELETE FROM families WHERE id = ?', [
          placeholderFamilyId,
        ]);
      }

      await tx.execute(
        'INSERT INTO family_members(id, family_id, user_id, role, joined_at) '
        'VALUES (?, ?, ?, ?, ?)',
        [_uuid.v4(), familyId, userId, FamilyRole.member.name, nowIso],
      );
      await tx.execute(
        'UPDATE local_auth_users SET family_id = ? WHERE id = ?',
        [familyId, userId],
      );
      await tx.execute('DELETE FROM invites WHERE id = ?', [invite['id']]);

      return FamilyMember(
        familyId: familyId,
        userId: userId,
        role: FamilyRole.member,
        joinedAt: clock,
      );
    });
    if (_currentUserId == userId) {
      _signedInFamilyId = result.familyId;
    }
    _scheduleSyncStateRefresh();
    return result;
  }

  /// Removes [userId] from [familyId]. Only the owner may remove members.
  Future<List<FamilyMember>> removeMember(
    String familyId,
    String userId, {
    required String requesterId,
    DateTime? now,
  }) async {
    await database.writeTransaction((tx) async {
      final ownerRows = await tx.getAll(
        'SELECT role FROM family_members WHERE family_id = ? AND user_id = ?',
        [familyId, requesterId],
      );
      if (ownerRows.isEmpty ||
          ownerRows.first['role'] != FamilyRole.owner.name) {
        throw const FamilyException(
          'Only the family owner can remove members.',
        );
      }
      final targetRows = await tx.getAll(
        'SELECT role FROM family_members WHERE family_id = ? AND user_id = ?',
        [familyId, userId],
      );
      if (targetRows.isEmpty) {
        throw const FamilyException(
          'That person is not a member of this family.',
        );
      }
      if (userId == requesterId) {
        throw const FamilyException(
          'You cannot remove yourself. Transfer ownership or delete the family.',
        );
      }
      if (targetRows.first['role'] == FamilyRole.owner.name) {
        throw const FamilyException('The family owner cannot be removed.');
      }
      await tx.execute(
        'DELETE FROM family_members WHERE family_id = ? AND user_id = ?',
        [familyId, userId],
      );
      await tx.execute(
        "UPDATE local_auth_users SET family_id = '' "
        'WHERE id = ? AND family_id = ?',
        [userId, familyId],
      );
    });
    _scheduleSyncStateRefresh();
    return _loadMembers(familyId);
  }

  Future<List<FamilyMember>> _loadMembers(String familyId) async {
    final rows = await database.getAll(
      'SELECT * FROM family_members WHERE family_id = ? ORDER BY joined_at ASC',
      [familyId],
    );
    return rows.map(_memberFromRow).toList(growable: false);
  }

  FamilyMember _memberFromRow(Map<String, dynamic> row) {
    return FamilyMember(
      familyId: row['family_id'] as String? ?? '',
      userId: row['user_id'] as String? ?? '',
      role: FamilyRole.fromName(row['role'] as String?),
      joinedAt:
          DateTime.tryParse(row['joined_at'] as String? ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
    );
  }

  Future<Set<String>> _getPlaceholderFamilyIds(SqliteWriteContext tx) async {
    final rows = await tx.getAll(
      "SELECT value FROM local_preferences WHERE key = 'placeholder_family_ids'",
    );
    if (rows.isEmpty) return const {};
    final raw = rows.first['value'] as String?;
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toSet();
      }
    } on FormatException {
      // Ignore malformed stored preference value and fall back to empty set.
    }
    return const {};
  }

  String _generateUniqueCode(Set<String> existingCodes) {
    for (var attempt = 0; attempt < 200; attempt++) {
      final buffer = StringBuffer();
      for (var i = 0; i < FamilyInvite.codeLength; i++) {
        buffer.write(
          inviteCodeAlphabet[_random.nextInt(inviteCodeAlphabet.length)],
        );
      }
      final code = buffer.toString();
      if (!existingCodes.contains(code)) return code;
    }
    final stamp = DateTime.now().microsecondsSinceEpoch
        .toRadixString(36)
        .toUpperCase();
    return stamp.padLeft(FamilyInvite.codeLength, 'X').substring(0, 8);
  }

  // ---------------------------------------------------------------------------
  // Legacy compatibility mirror
  // ---------------------------------------------------------------------------

  void _seedKnownFromLegacy(StorageService storage) {
    _knownFamilyIds
      ..clear()
      ..addAll(_familiesToMirror(storage).map((f) => f.id));
    _knownMemberKeys
      ..clear()
      ..addAll(_familyMembersToMirror(storage).map(_memberKey));
    _knownInviteFamilyByCode
      ..clear()
      ..addEntries(
        _familyInvitesToMirror(storage)
            .map((invite) => MapEntry(invite.code, invite.familyId)),
      );
    _knownUserIds
      ..clear()
      ..addAll(storage.loadAuthUsers().map((u) => u.id));
    _knownChildIdsByFamily.clear();
    _knownPrizeIdsByChild.clear();
    _knownMarkKeysByFamily.clear();
    final familyId = _legacyFamilyId(storage);
    final profiles = storage.loadProfiles();
    _knownChildIdsByFamily[familyId] = profiles.map((p) => p.id).toSet();
    for (final profile in profiles) {
      _knownPrizeIdsByChild[profile.id] = profile.prizes
          .map((p) => p.id)
          .toSet();
      _knownMarkKeysByFamily[familyId] = {
        ...?_knownMarkKeysByFamily[familyId],
        ...profile.xMarks.map(
          (m) => '${m.childId}|${m.timestamp.toUtc().toIso8601String()}',
        ),
      };
    }
    _knownMarkKeysByFamily[familyId] = {
      ...?_knownMarkKeysByFamily[familyId],
      ...storage.loadXMarkHistory().map(
        (m) => '${m.childId}|${m.timestamp.toUtc().toIso8601String()}',
      ),
    };
  }

  Future<bool> _legacyImportComplete() async {
    final rows = await database.getAll(
      'SELECT value FROM local_preferences WHERE key = ?',
      [_legacyImportKey],
    );
    return rows.isNotEmpty && rows.first['value'] == _legacyImportCompleteValue;
  }

  Future<void> _markLegacyImportComplete() async {
    await database.writeTransaction((tx) async {
      await _putLocalPreference(
        tx,
        _legacyImportKey,
        _legacyImportCompleteValue,
      );
    });
  }

  Future<void> _handleLegacyStorageChanged(
    StorageChangeKind kind,
    StorageService storage,
  ) {
    if (_applyingRemoteData) return Future<void>.value();
    return _enqueueExclusive(() async {
      if (_mirroring || _disposed) return;
      _mirroring = true;
      try {
        switch (kind) {
          case StorageChangeKind.profiles:
          case StorageChangeKind.xMarkHistory:
            await _mirrorChartData(storage);
          case StorageChangeKind.families:
          case StorageChangeKind.familyInvites:
            await _mirrorFamilyData(storage);
          case StorageChangeKind.familyMembers:
            await _mirrorFamilyData(storage);
            if (_isCurrentUserOwner(storage)) {
              await _mirrorChartData(storage);
            }
          case StorageChangeKind.authUsers:
            await _mirrorAuthUsers(storage);
          case StorageChangeKind.activeChildId:
            await _mirrorPreferences(storage);
          case StorageChangeKind.placeholderFamilies:
            await _mirrorPreferences(storage);
          case StorageChangeKind.themeMode:
          case StorageChangeKind.pinHash:
            break;
          case StorageChangeKind.currentUserId:
            if (storage.loadCurrentUserId() != null) {
              await _mirrorFamilyData(storage);
            }
            if (_isCurrentUserOwner(storage)) {
              await _mirrorChartData(storage);
            }
          case StorageChangeKind.cloudSnapshots:
          case StorageChangeKind.pendingChanges:
          case StorageChangeKind.authToken:
            break;
        }
      } finally {
        _mirroring = false;
        _scheduleSyncStateRefresh();
      }
    });
  }

  Future<void> _mirrorChartData(StorageService storage) async {
    final familyId = _resolveActiveFamilyId(storage);
    final revision = storage.chartDataRevision;
    final profiles = storage.loadProfiles();
    final history = storage.loadXMarkHistory();
    final activeChildId = storage.loadActiveChildId();
    final ownerId = storage.loadCurrentUserId() ?? '';

    await database.writeTransaction((tx) async {
      // A newer local write is already queued behind this mirror; skip the
      // stale snapshot instead of deleting rows it does not know about.
      if (storage.chartDataRevision != revision) return;
      if (familyId != localOfflineFamilyId) {
        await tx.execute(
          'UPDATE children SET family_id = ? WHERE family_id = ?',
          [familyId, localOfflineFamilyId],
        );
      }

      final childIds = profiles.map((p) => p.id).toSet();
      final previousKnownChildren = Set<String>.from(
        _knownChildIdsByFamily[familyId] ?? const <String>{},
      );
      final desiredMarkKeys = <String>{};
      final allowedChildIds = childIds;

      for (final profile in profiles) {
        await _upsertChildProfile(tx, profile, familyId: familyId);

        for (final mark in profile.xMarks) {
          if (mark.childId != profile.id) continue;
          final key = _markKey(mark.childId, mark.timestamp);
          desiredMarkKeys.add(key);
          await _upsertMark(tx, mark, createdBy: ownerId);
        }
      }

      final combined = <String, XMark>{};
      for (final mark in history) {
        if (!allowedChildIds.contains(mark.childId)) continue;
        combined[_markKey(mark.childId, mark.timestamp)] = mark;
      }
      for (final profile in profiles) {
        for (final mark in profile.xMarks) {
          if (mark.childId == profile.id) {
            combined[_markKey(mark.childId, mark.timestamp)] = mark;
          }
        }
      }
      for (final entry in combined.entries) {
        desiredMarkKeys.add(entry.key);
        await _upsertMark(tx, entry.value, createdBy: ownerId);
      }

      final knownMarks = _knownMarkKeysByFamily[familyId] ?? const <String>{};
      final existingMarkRows = await tx.getAll(
        'SELECT x.id, x.child_id, x."timestamp" AS timestamp '
        'FROM x_marks x JOIN children c ON c.id = x.child_id '
        'WHERE c.family_id = ?',
        [familyId],
      );
      for (final row in existingMarkRows) {
        final key = '${row['child_id']}|${row['timestamp']}';
        if (knownMarks.contains(key) && !desiredMarkKeys.contains(key)) {
          await tx.execute('DELETE FROM x_marks WHERE id = ?', [row['id']]);
        }
      }
      _knownMarkKeysByFamily[familyId] = desiredMarkKeys;
      if (storage.chartDataRevision != revision) return;

      for (final childId in previousKnownChildren) {
        if (!childIds.contains(childId)) {
          await tx.execute('DELETE FROM prizes WHERE child_id = ?', [childId]);
          await tx.execute('DELETE FROM chart_state WHERE child_id = ?', [
            childId,
          ]);
          await tx.execute('DELETE FROM x_marks WHERE child_id = ?', [childId]);
          await tx.execute('DELETE FROM children WHERE id = ?', [childId]);
        }
      }
      _knownChildIdsByFamily[familyId] = Set<String>.from(childIds);

      await _putLocalPreference(tx, 'active_child_id', activeChildId);
    });
  }

  Future<void> _upsertChildProfile(
    SqliteWriteContext tx,
    ChildProfile profile, {
    required String familyId,
  }) async {
    final createdAt = profile.lastResetAt.toUtc().toIso8601String();
    await _upsertRow(
      tx,
      table: 'children',
      idColumn: 'id',
      id: profile.id,
      values: {
        'id': profile.id,
        'family_id': familyId,
        'name': profile.name,
        'avatar_url': '',
        'created_at': createdAt,
        'avatar_emoji': profile.avatarEmoji,
        'avatar_color': profile.avatarColorValue,
        'reset_frequency': profile.resetFrequency.name,
        'total_xs_placed': profile.totalXsPlaced,
        'prizes_earned': profile.prizesEarned,
        'prize_claimed_this_cycle': profile.prizeClaimedThisCycle ? 1 : 0,
      },
    );

    final desiredPrizeIds = profile.prizes.map((prize) => prize.id).toSet();
    for (final prize in profile.prizes) {
      await _upsertRow(
        tx,
        table: 'prizes',
        idColumn: 'id',
        id: prize.id,
        values: {
          'id': prize.id,
          'child_id': profile.id,
          'name': prize.name,
          'image_url': '',
          'theme_color': _colorToThemeColor(prize.colorValue),
          'category': prize.category.name,
          'period': prize.period.name,
          'is_active': prize.isActive ? 1 : 0,
          'created_at': createdAt,
          'emoji': prize.emoji,
        },
      );
    }
    final knownPrizes = _knownPrizeIdsByChild[profile.id] ?? const {};
    final existingPrizeRows = await tx.getAll(
      'SELECT id FROM prizes WHERE child_id = ?',
      [profile.id],
    );
    for (final row in existingPrizeRows) {
      final id = row['id'] as String;
      if (knownPrizes.contains(id) && !desiredPrizeIds.contains(id)) {
        await tx.execute('DELETE FROM prizes WHERE id = ?', [id]);
      }
    }
    _knownPrizeIdsByChild[profile.id] = desiredPrizeIds;

    final existingState = await tx.getAll(
      'SELECT * FROM chart_state WHERE child_id = ?',
      [profile.id],
    );
    final stateValues = <String, Object?>{
      'id': existingState.isEmpty ? _uuid.v4() : existingState.first['id'],
      'child_id': profile.id,
      'x_count': profile.currentXCount.clamp(0, ChildProfile.maxXs),
      'last_reset_at': profile.lastResetAt.toUtc().toIso8601String(),
      'reset_mode': profile.resetFrequency.name,
    };
    if (existingState.isEmpty) {
      await _insertRow(tx, 'chart_state', stateValues);
    } else {
      await _updateRowIfChanged(
        tx,
        table: 'chart_state',
        idColumn: 'child_id',
        id: profile.id,
        values: stateValues,
        existing: existingState.first,
      );
    }
  }

  Future<void> _upsertMark(
    SqliteWriteContext tx,
    XMark mark, {
    required String createdBy,
  }) async {
    final ts = mark.timestamp.toUtc().toIso8601String();
    final existing = await tx.getAll(
      'SELECT id, created_by FROM x_marks '
      'WHERE child_id = ? AND "timestamp" = ?',
      [mark.childId, ts],
    );
    final id = existing.isNotEmpty
        ? existing.first['id'] as String
        : _uuid.v4();
    final values = <String, Object?>{
      'id': id,
      'child_id': mark.childId,
      'timestamp': ts,
      'note': mark.note,
      'created_by': existing.isNotEmpty
          ? existing.first['created_by']
          : (createdBy.isEmpty ? null : createdBy),
      'created_at': ts,
      'prize_id': mark.prizeId,
      'prize_name': mark.prizeName,
      'prize_emoji': mark.prizeEmoji,
      'prize_awarded': mark.prizeAwarded == null
          ? null
          : (mark.prizeAwarded! ? 1 : 0),
    };
    if (existing.isEmpty) {
      await _insertRow(tx, 'x_marks', values);
    } else {
      final row = await tx.getAll('SELECT * FROM x_marks WHERE id = ?', [id]);
      await _updateRowIfChanged(
        tx,
        table: 'x_marks',
        idColumn: 'id',
        id: id,
        values: values,
        existing: row.first,
      );
    }
  }

  Future<void> _mirrorFamilyData(
    StorageService storage, {
    bool preserveExisting = false,
  }) async {
    final familyId = _currentFamilyId(storage);
    final userId = storage.loadCurrentUserId();
    if (familyId == null || userId == null) return;
    final isOwner = _isCurrentUserOwner(storage);
    final families = _familiesToMirror(storage);
    final members = _familyMembersToMirror(storage);
    final invites = _familyInvitesToMirror(storage);

    await database.writeTransaction((tx) async {
      for (final family in families) {
        final values = <String, Object?>{
          'id': family.id,
          'name': family.name,
          'owner_id': family.ownerId,
          'created_at': family.createdAt.toUtc().toIso8601String(),
        };
        if (preserveExisting) {
          final existing = await tx.getAll(
            'SELECT id FROM families WHERE id = ?',
            [family.id],
          );
          if (existing.isEmpty) await _insertRow(tx, 'families', values);
        } else {
          await _upsertRow(
            tx,
            table: 'families',
            idColumn: 'id',
            id: family.id,
            values: values,
          );
        }
      }
      if (isOwner) {
        for (final knownId in _knownFamilyIds.where((id) => id == familyId)) {
          if (!families.any((family) => family.id == knownId)) {
            await tx.execute('DELETE FROM families WHERE id = ?', [knownId]);
            final memberRows = await tx.getAll(
              'SELECT id FROM family_members WHERE family_id = ?',
              [knownId],
            );
            for (final row in memberRows) {
              await tx.execute('DELETE FROM family_members WHERE id = ?', [
                row['id'],
              ]);
            }
          }
        }
        _knownFamilyIds.remove(familyId);
        _knownFamilyIds.addAll(families.map((family) => family.id));
      }

      final desiredMembers = members.map(_memberKey).toSet();
      for (final member in members) {
        final existing = await tx.getAll(
          'SELECT id FROM family_members WHERE family_id = ? AND user_id = ?',
          [member.familyId, member.userId],
        );
        if (preserveExisting && existing.isNotEmpty) continue;
        final id = existing.isNotEmpty
            ? existing.first['id'] as String
            : _uuid.v4();
        final values = <String, Object?>{
          'id': id,
          'family_id': member.familyId,
          'user_id': member.userId,
          'role': member.role.name,
          'joined_at': member.joinedAt.toUtc().toIso8601String(),
        };
        if (existing.isEmpty) {
          await _insertRow(tx, 'family_members', values);
        } else {
          final row = await tx.getAll(
            'SELECT * FROM family_members WHERE id = ?',
            [id],
          );
          await _updateRowIfChanged(
            tx,
            table: 'family_members',
            idColumn: 'id',
            id: id,
            values: values,
            existing: row.first,
          );
        }
      }
      if (isOwner) {
        final knownFamilyMembers = _knownMemberKeys
            .where((key) => key.startsWith('$familyId|'))
            .toList();
        for (final key in knownFamilyMembers) {
          if (desiredMembers.contains(key)) continue;
          final parts = key.split('|');
          if (parts.length == 2) {
            await tx.execute(
              'DELETE FROM family_members WHERE family_id = ? AND user_id = ?',
              [parts[0], parts[1]],
            );
          }
        }
        _knownMemberKeys
          ..removeAll(knownFamilyMembers)
          ..addAll(desiredMembers);
      } else {
        _knownMemberKeys.addAll(desiredMembers);
      }

      if (isOwner) {
        final desiredInviteCodes = <String>{};
        for (final invite in invites) {
          if (invite.isUsed) {
            if (!preserveExisting) {
              await tx.execute('DELETE FROM invites WHERE code = ?', [
                invite.code,
              ]);
            }
            continue;
          }
          desiredInviteCodes.add(invite.code);
          final existing = await tx.getAll(
            'SELECT id FROM invites WHERE code = ?',
            [invite.code],
          );
          if (preserveExisting && existing.isNotEmpty) continue;
          final id = existing.isNotEmpty
              ? existing.first['id'] as String
              : _uuid.v4();
          final values = <String, Object?>{
            'id': id,
            'family_id': invite.familyId,
            'code': invite.code,
            'expires_at': invite.expiresAt.toUtc().toIso8601String(),
            'created_by': invite.createdByUserId,
            'created_at': invite.createdAt.toUtc().toIso8601String(),
            'used_at': invite.usedAt?.toUtc().toIso8601String(),
            'used_by': invite.usedByUserId,
            'cancelled_at': invite.cancelledAt?.toUtc().toIso8601String(),
            'invalidated_at': invite.invalidatedAt?.toUtc().toIso8601String(),
          };
          if (existing.isEmpty) {
            await _insertRow(tx, 'invites', values);
          } else {
            final row = await tx.getAll('SELECT * FROM invites WHERE id = ?', [
              id,
            ]);
            await _updateRowIfChanged(
              tx,
              table: 'invites',
              idColumn: 'id',
              id: id,
              values: values,
              existing: row.first,
            );
          }
        }

        final knownFamilyInvites = _knownInviteFamilyByCode.entries
            .where((entry) => entry.value == familyId)
            .map((entry) => entry.key)
            .toList();
        for (final code in knownFamilyInvites) {
          if (!desiredInviteCodes.contains(code)) {
            await tx.execute('DELETE FROM invites WHERE code = ?', [code]);
          }
        }
        _knownInviteFamilyByCode
          ..removeWhere((_, knownFamilyId) => knownFamilyId == familyId)
          ..addEntries(
            invites
                .where((invite) => !invite.isUsed)
                .map((invite) => MapEntry(invite.code, invite.familyId)),
          );
      }
    });
  }

  Future<void> _mirrorAuthUsers(
    StorageService storage, {
    bool preserveExisting = false,
  }) async {
    final users = storage.loadAuthUsers();
    final activeFamilyId = _resolveActiveFamilyId(storage);
    await database.writeTransaction((tx) async {
      for (final user in users) {
        final values = <String, Object?>{
          'id': user.id,
          'email': user.email,
          'provider': user.provider.name,
          'family_id': user.familyId,
          'created_at': user.createdAt.toUtc().toIso8601String(),
          'password_hash': user.passwordHash,
        };
        final existing = await tx.getAll(
          'SELECT id FROM local_auth_users WHERE id = ?',
          [user.id],
        );
        if (preserveExisting && existing.isNotEmpty) continue;
        if (existing.isEmpty) {
          await _insertRow(tx, 'local_auth_users', values);
        } else {
          final row = await tx.getAll(
            'SELECT * FROM local_auth_users WHERE id = ?',
            [user.id],
          );
          await _updateRowIfChanged(
            tx,
            table: 'local_auth_users',
            idColumn: 'id',
            id: user.id,
            values: values,
            existing: row.first,
          );
        }
      }
      for (final id in _knownUserIds) {
        if (!users.any((u) => u.id == id)) {
          await tx.execute('DELETE FROM local_auth_users WHERE id = ?', [id]);
        }
      }
      _knownUserIds
        ..clear()
        ..addAll(users.map((u) => u.id));

      if (activeFamilyId != localOfflineFamilyId) {
        await tx.execute(
          'UPDATE children SET family_id = ? WHERE family_id = ?',
          [activeFamilyId, localOfflineFamilyId],
        );
      }
    });
  }

  Future<void> _mirrorPreferences(StorageService storage) async {
    if (_applyingRemoteData) return;
    final placeholders = storage.loadPlaceholderFamilyIds().toList()..sort();
    final values = <String, String?>{
      'active_child_id': storage.loadActiveChildId(),
      'placeholder_family_ids': jsonEncode(placeholders),
    };
    await database.writeTransaction((tx) async {
      for (final entry in values.entries) {
        await _putLocalPreference(tx, entry.key, entry.value);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Remote -> legacy refresh
  // ---------------------------------------------------------------------------

  /// Loads PowerSync chart data for the active family into the in-memory
  /// [StorageService] cache so synchronous services can
  /// render it. Returns true when something changed.
  Future<bool> hydrateChartCacheFromPowerSync(
    StorageService storage, {
    String? familyId,
    bool force = false,
  }) async {
    final resolvedFamilyId = familyId ?? _resolveActiveFamilyId(storage);
    final familyToRead = await _resolveChartHydrateFamily(resolvedFamilyId);
    // Capture the cache revision before reading SQLite. A local chart write
    // can commit while this read is in flight; applying the older snapshot
    // afterwards would wipe the newer child/history data.
    final expectedRevision = storage.chartDataRevision;
    final expectedWriteEpoch = _chartWriteEpoch;
    final data = await _readChartData(familyToRead);
    if (familyId == null &&
        resolvedFamilyId != _resolveActiveFamilyId(storage)) {
      return false;
    }
    if (_chartWriteEpoch != expectedWriteEpoch) return false;
    if (data == null) {
      if (!force && !storage.isPowerSyncSourceOfTruth) return false;
      final unchanged =
          storage.loadProfiles().isEmpty &&
          storage.loadXMarkHistory().isEmpty &&
          storage.loadActiveChildId() == null;
      if (unchanged) return false;
      _applyingRemoteData = true;
      try {
        if (_chartWriteEpoch != expectedWriteEpoch) return false;
        final applied = await storage.applyCloudSnapshotToLocal({
          'profiles': const [],
          'activeChildId': null,
          'xMarkHistory': const [],
        }, expectedRevision: expectedRevision);
        if (!applied) return false;
        _knownChildIdsByFamily[familyToRead] = {};
        _knownMarkKeysByFamily[familyToRead] = {};
      } finally {
        _applyingRemoteData = false;
      }
      return true;
    }

    final currentProfiles = storage.loadProfiles();
    final currentHistory = storage.loadXMarkHistory();
    final unchanged =
        !force &&
        listEquals(currentProfiles, data.profiles) &&
        listEquals(currentHistory, data.history) &&
        storage.loadActiveChildId() == data.activeChildId;
    if (unchanged) return false;

    if (currentProfiles.isEmpty && data.profiles.isNotEmpty) {
      developer.log(
        'PowerSync chart hydration loaded ${data.profiles.length} profiles.',
        name: 'MercyChart.PowerSync',
      );
    }

    _applyingRemoteData = true;
    try {
      if (_chartWriteEpoch != expectedWriteEpoch) return false;
      final applied = await storage.applyCloudSnapshotToLocal({
        'profiles': data.profiles
            .map((profile) => profile.toJson())
            .toList(growable: false),
        'activeChildId': data.activeChildId,
        'xMarkHistory': data.history
            .map((mark) => mark.toJson())
            .toList(growable: false),
      }, expectedRevision: expectedRevision);
      if (!applied) return false;

      _knownChildIdsByFamily[familyToRead] = data.profiles
          .map((profile) => profile.id)
          .toSet();
      for (final profile in data.profiles) {
        _knownPrizeIdsByChild[profile.id] = profile.prizes
            .map((prize) => prize.id)
            .toSet();
      }
      _knownMarkKeysByFamily[familyToRead] = {
        ...data.history.map((mark) => _markKey(mark.childId, mark.timestamp)),
        for (final profile in data.profiles)
          ...profile.xMarks.map(
            (mark) => _markKey(mark.childId, mark.timestamp),
          ),
      };
    } finally {
      _applyingRemoteData = false;
    }
    return true;
  }

  Future<bool> hydrateSignedInChartCache(StorageService storage) async {
    final familyId = _signedInFamilyId;
    if (familyId == null || familyId.isEmpty) return false;
    if (await _readChartData(familyId) == null) return false;
    return hydrateChartCacheFromPowerSync(
      storage,
      familyId: familyId,
      force: true,
    );
  }

  /// Loads PowerSync family, member, and invite rows into the in-memory
  /// [StorageService] cache so synchronous family UI reflects remote changes.
  Future<bool> hydrateFamilyCacheFromPowerSync(StorageService storage) async {
    final familyRows = await database.getAll(
      'SELECT * FROM families ORDER BY created_at ASC',
    );
    final memberRows = await database.getAll(
      'SELECT * FROM family_members ORDER BY joined_at ASC',
    );
    final inviteRows = await database.getAll(
      'SELECT * FROM invites ORDER BY created_at DESC',
    );

    final families = familyRows
        .map(
          (row) => Family(
            id: row['id'] as String? ?? '',
            name: row['name'] as String?,
            ownerId: row['owner_id'] as String? ?? '',
            createdAt:
                DateTime.tryParse(row['created_at'] as String? ?? '')
                    ?.toUtc() ??
                DateTime.now().toUtc(),
          ),
        )
        .where((family) => family.id.isNotEmpty)
        .toList(growable: false);
    final members = memberRows
        .map(_memberFromRow)
        .where(
          (member) => member.familyId.isNotEmpty && member.userId.isNotEmpty,
        )
        .toList(growable: false);
    final invites = inviteRows
        .map((row) {
          final createdAt =
              DateTime.tryParse(row['created_at'] as String? ?? '')?.toUtc() ??
              DateTime.now().toUtc();
          return FamilyInvite(
            code: row['code'] as String? ?? '',
            familyId: row['family_id'] as String? ?? '',
            createdByUserId: row['created_by'] as String? ?? '',
            createdAt: createdAt,
            expiresAt:
                DateTime.tryParse(row['expires_at'] as String? ?? '')
                    ?.toUtc() ??
                createdAt.add(FamilyInvite.validity),
            usedAt: DateTime.tryParse(row['used_at'] as String? ?? '')?.toUtc(),
            usedByUserId: row['used_by'] as String?,
            cancelledAt: DateTime.tryParse(row['cancelled_at'] as String? ?? '')
                ?.toUtc(),
            invalidatedAt: DateTime.tryParse(
              row['invalidated_at'] as String? ?? '',
            )?.toUtc(),
          );
        })
        .where((invite) => invite.code.isNotEmpty)
        .toList(growable: false);

    final unchanged =
        listEquals(storage.loadFamilies(), families) &&
        listEquals(storage.loadFamilyMembers(), members) &&
        listEquals(storage.loadFamilyInvites(), invites);
    if (unchanged) return false;

    _applyingRemoteData = true;
    try {
      await storage.saveFamilies(families);
      await storage.saveFamilyMembers(members);
      await storage.saveFamilyInvites(invites);
      _knownFamilyIds
        ..clear()
        ..addAll(families.map((family) => family.id));
      _knownMemberKeys
        ..clear()
        ..addAll(members.map((m) => '${m.familyId}|${m.userId}'));
      _knownInviteFamilyByCode
        ..clear()
        ..addEntries(
          invites.map((invite) => MapEntry(invite.code, invite.familyId)),
        );
    } finally {
      _applyingRemoteData = false;
    }
    return true;
  }

  /// Loads local-only account rows into the in-memory [StorageService] cache.
  Future<bool> hydrateAuthUsersFromPowerSync(StorageService storage) async {
    final rows = await database.getAll(
      'SELECT * FROM local_auth_users ORDER BY created_at ASC',
    );
    final users = rows
        .map(
          (row) => UserAccount(
            id: row['id'] as String? ?? '',
            email: row['email'] as String? ?? '',
            provider: AuthProvider.fromName(row['provider'] as String?),
            familyId: row['family_id'] as String? ?? '',
            createdAt:
                DateTime.tryParse(row['created_at'] as String? ?? '')
                    ?.toUtc() ??
                DateTime.now().toUtc(),
            passwordHash: row['password_hash'] as String?,
          ),
        )
        .where((user) => user.id.isNotEmpty && user.email.isNotEmpty)
        .toList(growable: false);
    if (listEquals(storage.loadAuthUsers(), users)) return false;
    _applyingRemoteData = true;
    try {
      await storage.saveAuthUsers(users);
      _knownUserIds
        ..clear()
        ..addAll(users.map((user) => user.id));
    } finally {
      _applyingRemoteData = false;
    }
    return true;
  }

  Future<String> _resolveChartHydrateFamily(String activeFamilyId) async {
    final signedInFamilyId = _signedInFamilyId;
    if (signedInFamilyId == null ||
        signedInFamilyId.isEmpty ||
        signedInFamilyId == activeFamilyId) {
      return activeFamilyId;
    }
    final activeHasChildren = await _readChartData(activeFamilyId) != null;
    if (activeHasChildren) {
      return activeFamilyId;
    }
    final signedInHasChildren = await _readChartData(signedInFamilyId) != null;
    return signedInHasChildren ? signedInFamilyId : activeFamilyId;
  }

  Future<_PowerSyncChartData?> _readChartData(String familyId) async {
    final childRows = await database.getAll(
      'SELECT * FROM children WHERE family_id = ? ORDER BY created_at ASC',
      [familyId],
    );
    if (childRows.isEmpty) {
      final counts = await database.getAll(
        'SELECT COUNT(*) AS child_count FROM children',
      );
      final localChildCount = counts.isEmpty
          ? 0
          : (counts.first['child_count'] as num?)?.toInt() ?? 0;
      final diagnostic =
          'PowerSync chart hydration found no children for the active family; '
          'local child rows: $localChildCount.';
      if (_lastChartHydrationDiagnostic != diagnostic) {
        developer.log(diagnostic, name: 'MercyChart.PowerSync');
        _lastChartHydrationDiagnostic = diagnostic;
      }
      return null;
    }
    _lastChartHydrationDiagnostic = null;

    final profiles = <ChildProfile>[];
    final history = <XMark>[];

    for (final child in childRows) {
      final childId = child['id'] as String;
      final prizeRows = await database.getAll(
        'SELECT * FROM prizes WHERE child_id = ? ORDER BY created_at ASC',
        [childId],
      );
      final prizes = prizeRows.map(_prizeFromRow).toList(growable: false);
      final stateRows = await database.getAll(
        'SELECT * FROM chart_state WHERE child_id = ?',
        [childId],
      );
      final state = stateRows.isEmpty ? null : stateRows.first;
      final markRows = await database.getAll(
        'SELECT * FROM x_marks WHERE child_id = ? ORDER BY "timestamp" ASC',
        [childId],
      );
      final allMarks = markRows.map(_xMarkFromRow).toList(growable: false);
      history.addAll(allMarks);

      final lastResetAt =
          DateTime.tryParse(
            state?['last_reset_at'] as String? ??
                child['created_at'] as String? ??
                '',
          )?.toUtc() ??
          DateTime.now().toUtc();
      final currentMarks = allMarks
          .where((mark) => !mark.timestamp.toUtc().isBefore(lastResetAt))
          .toList(growable: false);

      final resetMode =
          state?['reset_mode'] as String? ??
          child['reset_frequency'] as String?;
      final xCount =
          ((state?['x_count'] as num?)?.toInt() ?? currentMarks.length).clamp(
            0,
            ChildProfile.maxXs,
          );

      profiles.add(
        ChildProfile(
          id: childId,
          name: child['name'] as String? ?? 'Child',
          avatarEmoji: child['avatar_emoji'] as String? ?? '🌟',
          avatarColorValue:
              (child['avatar_color'] as num?)?.toInt() ?? 0xFF2D7D6F,
          prizes: prizes,
          currentXCount: xCount,
          totalXsPlaced:
              (child['total_xs_placed'] as num?)?.toInt() ?? allMarks.length,
          prizesEarned: (child['prizes_earned'] as num?)?.toInt() ?? 0,
          prizeClaimedThisCycle:
              ((child['prize_claimed_this_cycle'] as num?)?.toInt() ?? 0) != 0,
          resetFrequency: ResetFrequency.fromName(resetMode),
          xMarks: currentMarks,
          lastResetAt: lastResetAt,
        ),
      );
    }

    history.sort((a, b) => a.timestamp.compareTo(b.timestamp));

    String? activeChildId;
    final prefRows = await database.getAll(
      "SELECT value FROM local_preferences WHERE key = 'active_child_id'",
    );
    if (prefRows.isNotEmpty) {
      activeChildId = prefRows.first['value'] as String?;
    }
    if (activeChildId == null ||
        !profiles.any((profile) => profile.id == activeChildId)) {
      activeChildId = profiles.first.id;
    }

    return _PowerSyncChartData(
      profiles: List<ChildProfile>.unmodifiable(profiles),
      history: List<XMark>.unmodifiable(history),
      activeChildId: activeChildId,
    );
  }

  PrizeConfig _prizeFromRow(Map<String, dynamic> row) {
    final rawColor = row['theme_color'] as String?;
    return PrizeConfig(
      id: row['id'] as String? ?? '',
      name: row['name'] as String? ?? 'Special Prize',
      emoji: row['emoji'] as String? ?? '🎁',
      category: PrizeCategory.fromName(row['category'] as String?),
      colorValue: _themeColorToColor(rawColor),
      period: PrizePeriod.fromName(row['period'] as String?),
      isActive: ((row['is_active'] as num?)?.toInt() ?? 1) != 0,
    );
  }

  XMark _xMarkFromRow(Map<String, dynamic> row) {
    return XMark(
      timestamp:
          DateTime.tryParse(row['timestamp'] as String? ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      note: row['note'] as String?,
      childId: row['child_id'] as String? ?? '',
      prizeId: row['prize_id'] as String?,
      prizeName: row['prize_name'] as String?,
      prizeEmoji: row['prize_emoji'] as String?,
      prizeAwarded: row['prize_awarded'] == null
          ? null
          : ((row['prize_awarded'] as num).toInt() != 0),
    );
  }

  // ---------------------------------------------------------------------------
  // SQL / conversion helpers
  // ---------------------------------------------------------------------------

  String _quoteColumn(String column) {
    if (column == 'timestamp') return '"timestamp"';
    return column;
  }

  Future<void> _insertRow(
    SqliteWriteContext tx,
    String table,
    Map<String, Object?> values,
  ) async {
    final columns = values.keys.map(_quoteColumn).join(', ');
    final placeholders = List.filled(values.length, '?').join(', ');
    await tx.execute(
      'INSERT INTO $table ($columns) VALUES ($placeholders)',
      values.values.toList(growable: false),
    );
  }

  Future<void> _updateRowIfChanged(
    SqliteWriteContext tx, {
    required String table,
    required String idColumn,
    required String id,
    required Map<String, Object?> values,
    required Map<String, dynamic> existing,
  }) async {
    final changedColumns = <String>[];
    final changedValues = <Object?>[];
    for (final entry in values.entries) {
      if (entry.key == idColumn) continue;
      final before = existing[entry.key];
      final after = entry.value;
      final same =
          before == after ||
          (before == null && after == null) ||
          (before is num && after is num && before == after);
      if (!same) {
        changedColumns.add('${_quoteColumn(entry.key)} = ?');
        changedValues.add(after);
      }
    }
    if (changedColumns.isEmpty) return;
    changedValues.add(id);
    await tx.execute(
      'UPDATE $table SET ${changedColumns.join(', ')} WHERE $idColumn = ?',
      changedValues,
    );
  }

  Future<void> _upsertRow(
    SqliteWriteContext tx, {
    required String table,
    required String idColumn,
    required String id,
    required Map<String, Object?> values,
  }) async {
    final existing = await tx.getAll(
      'SELECT * FROM $table WHERE $idColumn = ?',
      [id],
    );
    if (existing.isEmpty) {
      await _insertRow(tx, table, values);
    } else {
      await _updateRowIfChanged(
        tx,
        table: table,
        idColumn: idColumn,
        id: id,
        values: values,
        existing: existing.first,
      );
    }
  }

  Future<void> _putLocalPreference(
    SqliteWriteContext tx,
    String key,
    String? value,
  ) async {
    final existing = await tx.getAll(
      'SELECT key FROM local_preferences WHERE key = ?',
      [key],
    );
    if (existing.isEmpty) {
      await tx.execute(
        'INSERT INTO local_preferences(id, key, value) VALUES (?, ?, ?)',
        [key, key, value],
      );
    } else {
      final current = await tx.getAll(
        'SELECT value FROM local_preferences WHERE key = ?',
        [key],
      );
      if (current.first['value'] != value) {
        await tx.execute(
          'UPDATE local_preferences SET value = ? WHERE key = ?',
          [value, key],
        );
      }
    }
  }

  String _markKey(String childId, DateTime timestamp) =>
      '$childId|${timestamp.toUtc().toIso8601String()}';

  String _markId(String childId, DateTime timestamp) => _uuid.v5(
    Namespace.url.value,
    'mercychart:xmark:$childId:${timestamp.toUtc().microsecondsSinceEpoch}',
  );

  static String _colorToThemeColor(int colorValue) =>
      '#${colorValue.toRadixString(16).padLeft(8, '0').toUpperCase()}';

  static int _themeColorToColor(String? raw) {
    if (raw == null || raw.isEmpty) return 0xFFE09132;
    final cleaned = raw.replaceFirst('#', '');
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) return 0xFFE09132;
    return cleaned.length <= 6 ? (0xFF000000 | parsed) : parsed;
  }
}

class _PowerSyncChartData {
  const _PowerSyncChartData({
    required this.profiles,
    required this.history,
    required this.activeChildId,
  });

  final List<ChildProfile> profiles;
  final List<XMark> history;
  final String? activeChildId;
}

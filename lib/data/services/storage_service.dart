import 'dart:convert';
import 'dart:developer' as developer;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/child_profile.dart';
import '../../domain/models/family.dart';
import '../../domain/models/family_invite.dart';
import '../../domain/models/user_account.dart';
import '../../domain/models/x_mark.dart';

/// Kinds of writes performed through [StorageService].
enum StorageChangeKind {
  profiles,
  xMarkHistory,
  activeChildId,
  themeMode,
  pinHash,
  authUsers,
  families,
  familyMembers,
  familyInvites,
  pendingChanges,
  cloudSnapshots,
  placeholderFamilies,
  authToken,
  currentUserId,
}

/// Listener invoked after a storage write succeeds.
typedef StorageChangeListener = Future<void> Function(
  StorageChangeKind kind,
  StorageService storage,
);

/// Synchronous app-data cache and legacy SharedPreferences migration source.
///
/// Once PowerSync is initialized, chart and family data live durably in its
/// local database; this class keeps only the in-memory view needed by existing
/// synchronous services. Device settings and auth-session metadata remain in
/// SharedPreferences.
class StorageService {
  StorageService(this._prefs);

  static const String powerSyncMigrationFlagKey =
      'mercy_chart_powersync_migration_v1';

  static const String _profilesKey = 'mercy_chart_profiles_v1';
  static const String _activeChildIdKey = 'mercy_chart_active_child_id_v1';
  static const String _themeModeKey = 'mercy_chart_theme_mode_v1';
  static const String _pinHashKey = 'mercy_chart_pin_hash_v1';
  static const String _xMarkHistoryKey = 'mercy_chart_x_mark_history_v1';
  static const String _authUsersKey = 'mercy_chart_auth_users_v1';
  static const String _familiesKey = 'mercy_chart_families_v1';
  static const String _authTokenKey = 'mercy_chart_auth_token_v1';
  static const String _currentUserIdKey = 'mercy_chart_auth_user_id_v1';
  static const String _cloudSnapshotsKey = 'mercy_chart_cloud_snapshots_v1';
  static const String _familyMembersKey = 'mercy_chart_family_members_v1';
  static const String _familyInvitesKey = 'mercy_chart_family_invites_v1';
  static const String _pendingFamilyChangesKey =
      'mercy_chart_pending_family_changes_v1';
  static const String _placeholderFamiliesKey =
      'mercy_chart_placeholder_families_v1';
  static const List<String> _legacyEntityKeys = [
    _profilesKey,
    _xMarkHistoryKey,
    _activeChildIdKey,
    _authUsersKey,
    _familiesKey,
    _familyMembersKey,
    _familyInvitesKey,
    _cloudSnapshotsKey,
    _pendingFamilyChangesKey,
  ];

  final SharedPreferences _prefs;
  StorageChangeListener? _changeListener;
  bool _powerSyncIsSourceOfTruth = false;
  int _chartDataRevision = 0;
  List<ChildProfile>? _profilesCache;
  List<XMark>? _historyCache;
  String? _activeChildIdCache;
  List<UserAccount>? _authUsersCache;
  List<Family>? _familiesCache;
  List<FamilyMember>? _familyMembersCache;
  List<FamilyInvite>? _familyInvitesCache;
  Map<String, dynamic>? _cloudSnapshotsCache;
  List<Map<String, dynamic>>? _pendingFamilyChangesCache;

  /// Registers the PowerSync mirror (or removes it with `null`).
  void setChangeListener(StorageChangeListener? listener) {
    _changeListener = listener;
  }

  bool get isPowerSyncSourceOfTruth => _powerSyncIsSourceOfTruth;

  /// Monotonic revision for the in-memory chart cache.
  ///
  /// PowerSync hydration snapshots this before reading SQLite so a stale
  /// snapshot cannot overwrite chart data written locally while it was in
  /// flight.
  int get chartDataRevision => _chartDataRevision;

  /// Stops reading or writing durable legacy copies of synced app data.
  ///
  /// Call after the legacy rows have been imported and the cache has been
  /// hydrated from PowerSync.
  void usePowerSyncAsSourceOfTruth() {
    if (_powerSyncIsSourceOfTruth) return;
    _profilesCache = loadProfiles();
    _historyCache = loadXMarkHistory();
    _activeChildIdCache = loadActiveChildId();
    _authUsersCache = loadAuthUsers();
    _familiesCache = loadFamilies();
    _familyMembersCache = loadFamilyMembers();
    _familyInvitesCache = loadFamilyInvites();
    _cloudSnapshotsCache = const {};
    _pendingFamilyChangesCache = const [];
    _powerSyncIsSourceOfTruth = true;
  }

  /// Clears account-owned in-memory data after PowerSync clears its database.
  ///
  /// Device settings and auth-session metadata are intentionally retained.
  void clearPowerSyncAccountCache() {
    if (!_powerSyncIsSourceOfTruth) return;
    _profilesCache = const [];
    _historyCache = const [];
    _activeChildIdCache = null;
    _authUsersCache = const [];
    _familiesCache = const [];
    _familyMembersCache = const [];
    _familyInvitesCache = const [];
    _cloudSnapshotsCache = const {};
    _pendingFamilyChangesCache = const [];
    _chartDataRevision++;
  }

  /// Removes the old duplicated entity snapshots after PowerSync hydration.
  Future<void> clearLegacySyncedData() async {
    if (!_powerSyncIsSourceOfTruth) {
      throw StateError(
        'PowerSync must be authoritative before clearing legacy data.',
      );
    }
    for (final key in _legacyEntityKeys) {
      final removed = await _prefs.remove(key);
      if (!removed) {
        throw StateError('Could not remove legacy storage key $key.');
      }
    }
  }

  /// Discards legacy guest-owned data before a permanent account can use it.
  Future<void> discardAnonymousAccountData() async {
    for (final key in [
      ..._legacyEntityKeys,
      _authTokenKey,
      _currentUserIdKey,
    ]) {
      final removed = await _prefs.remove(key);
      if (!removed) {
        throw StateError('Could not remove legacy storage key $key.');
      }
    }
  }

  static bool _affectsChartCache(StorageChangeKind kind) =>
      kind == StorageChangeKind.profiles ||
      kind == StorageChangeKind.xMarkHistory ||
      kind == StorageChangeKind.activeChildId;

  Future<bool> _savePowerSyncValue<T>({
    required StorageChangeKind kind,
    required T previous,
    required T next,
    required void Function(T value) updateCache,
  }) async {
    updateCache(next);
    if (_affectsChartCache(kind)) {
      _chartDataRevision++;
    }
    try {
      return await _afterWrite(true, kind);
    } on Object {
      updateCache(previous);
      rethrow;
    }
  }

  Future<bool> _afterWrite(bool ok, StorageChangeKind kind) async {
    if (!ok) {
      return ok;
    }
    final listener = _changeListener;
    if (listener == null) {
      if (_powerSyncIsSourceOfTruth &&
          switch (kind) {
            StorageChangeKind.profiles ||
            StorageChangeKind.xMarkHistory ||
            StorageChangeKind.activeChildId ||
            StorageChangeKind.authUsers ||
            StorageChangeKind.families ||
            StorageChangeKind.familyMembers ||
            StorageChangeKind.familyInvites => true,
            _ => false,
          }) {
        throw StateError('PowerSync storage listener is not configured.');
      }
      return ok;
    }
    if (_powerSyncIsSourceOfTruth) {
      await listener(kind, this);
      return true;
    }
    try {
      await listener(kind, this);
    } on Object catch (error, stackTrace) {
      // A mirror failure must never lose or block the local write.
      developer.log(
        'Storage mirror failed for $kind: $error',
        name: 'MercyChart.Storage',
        error: error,
        stackTrace: stackTrace,
      );
    }
    return ok;
  }

  /// Whether the one-time SharedPreferences → PowerSync migration has run.
  bool isPowerSyncMigrated() {
    try {
      return _prefs.getBool(powerSyncMigrationFlagKey) == true;
    } on TypeError {
      return false;
    }
  }

  /// Marks the one-time migration finished. Logged for debugging.
  Future<bool> markPowerSyncMigrated() {
    developer.log(
      'Marking SharedPreferences → PowerSync migration complete.',
      name: 'MercyChart.PowerSync',
    );
    return _prefs.setBool(powerSyncMigrationFlagKey, true);
  }

  List<ChildProfile> loadProfiles() {
    if (_powerSyncIsSourceOfTruth) {
      return _profilesCache ?? const [];
    }
    final String? raw;
    try {
      raw = _prefs.getString(_profilesKey);
    } on TypeError {
      return const [];
    }
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final profiles = <ChildProfile>[];
      for (final entry in decoded) {
        if (entry is! Map<String, dynamic>) {
          continue;
        }
        try {
          profiles.add(ChildProfile.fromJson(entry));
        } on Object {
          // Skip a single corrupted profile entry so remaining local data stays usable.
        }
      }
      return List<ChildProfile>.unmodifiable(profiles);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> saveProfiles(List<ChildProfile> profiles) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.profiles,
        previous: _profilesCache ?? const [],
        next: List<ChildProfile>.unmodifiable(profiles),
        updateCache: (value) => _profilesCache = value,
      );
    }
    final encoded = jsonEncode(
      profiles.map((profile) => profile.toJson()).toList(growable: false),
    );
    _chartDataRevision++;
    final ok = await _prefs.setString(_profilesKey, encoded);
    return _afterWrite(ok, StorageChangeKind.profiles);
  }

  String? loadActiveChildId() {
    if (_powerSyncIsSourceOfTruth) {
      return _activeChildIdCache;
    }
    try {
      return _prefs.getString(_activeChildIdKey);
    } on TypeError {
      return null;
    }
  }

  Future<bool> saveActiveChildId(String? id) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.activeChildId,
        previous: _activeChildIdCache,
        next: id,
        updateCache: (value) => _activeChildIdCache = value,
      );
    }
    _chartDataRevision++;
    final ok = id == null
        ? await _prefs.remove(_activeChildIdKey)
        : await _prefs.setString(_activeChildIdKey, id);
    return _afterWrite(ok, StorageChangeKind.activeChildId);
  }

  ThemeMode loadThemeMode() {
    final String? raw;
    try {
      raw = _prefs.getString(_themeModeKey);
    } on TypeError {
      return ThemeMode.system;
    }
    return switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<bool> saveThemeMode(ThemeMode mode) async {
    final ok = await _prefs.setString(_themeModeKey, mode.name);
    return _afterWrite(ok, StorageChangeKind.themeMode);
  }

  String? loadPinHash() {
    try {
      final value = _prefs.getString(_pinHashKey);
      return (value == null || value.isEmpty) ? null : value;
    } on TypeError {
      return null;
    }
  }

  Future<bool> savePinHash(String? pinHash) async {
    final ok = (pinHash == null || pinHash.isEmpty)
        ? await _prefs.remove(_pinHashKey)
        : await _prefs.setString(_pinHashKey, pinHash);
    return _afterWrite(ok, StorageChangeKind.pinHash);
  }

  List<XMark> loadXMarkHistory() {
    if (_powerSyncIsSourceOfTruth) {
      return _historyCache ?? const [];
    }
    final String? raw;
    try {
      raw = _prefs.getString(_xMarkHistoryKey);
    } on TypeError {
      return const [];
    }
    if (raw == null || raw.isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final marks = <XMark>[];
      for (final entry in decoded) {
        if (entry is! Map<String, dynamic>) {
          continue;
        }
        try {
          marks.add(XMark.fromJson(entry));
        } on Object {
          // Skip corrupted history entry so remaining history stays readable.
        }
      }
      return List<XMark>.unmodifiable(marks);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> saveXMarkHistory(List<XMark> history) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.xMarkHistory,
        previous: _historyCache ?? const [],
        next: List<XMark>.unmodifiable(history),
        updateCache: (value) => _historyCache = value,
      );
    }
    final encoded = jsonEncode(
      history.map((mark) => mark.toJson()).toList(growable: false),
    );
    _chartDataRevision++;
    final ok = await _prefs.setString(_xMarkHistoryKey, encoded);
    return _afterWrite(ok, StorageChangeKind.xMarkHistory);
  }

  List<UserAccount> loadAuthUsers() {
    if (_powerSyncIsSourceOfTruth) {
      return _authUsersCache ?? const [];
    }
    final raw = _readString(_authUsersKey);
    if (raw == null) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final users = <UserAccount>[];
      for (final entry in decoded) {
        if (entry is Map<String, dynamic>) {
          try {
            users.add(UserAccount.fromJson(entry));
          } on Object {
            // Skip corrupted account entry.
          }
        }
      }
      return List<UserAccount>.unmodifiable(users);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> saveAuthUsers(List<UserAccount> users) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.authUsers,
        previous: _authUsersCache ?? const [],
        next: List<UserAccount>.unmodifiable(users),
        updateCache: (value) => _authUsersCache = value,
      );
    }
    final encoded = jsonEncode(
      users.map((user) => user.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_authUsersKey, encoded);
    return _afterWrite(ok, StorageChangeKind.authUsers);
  }

  List<Family> loadFamilies() {
    if (_powerSyncIsSourceOfTruth) {
      return _familiesCache ?? const [];
    }
    final raw = _readString(_familiesKey);
    if (raw == null) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final families = <Family>[];
      for (final entry in decoded) {
        if (entry is Map<String, dynamic>) {
          try {
            families.add(Family.fromJson(entry));
          } on Object {
            // Skip corrupted family entry.
          }
        }
      }
      return List<Family>.unmodifiable(families);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> saveFamilies(List<Family> families) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.families,
        previous: _familiesCache ?? const [],
        next: List<Family>.unmodifiable(families),
        updateCache: (value) => _familiesCache = value,
      );
    }
    final encoded = jsonEncode(
      families.map((family) => family.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_familiesKey, encoded);
    return _afterWrite(ok, StorageChangeKind.families);
  }

  String? loadAuthToken() => _readString(_authTokenKey);

  Future<bool> saveAuthToken(String? token) async {
    final ok = (token == null || token.isEmpty)
        ? await _prefs.remove(_authTokenKey)
        : await _prefs.setString(_authTokenKey, token);
    return _afterWrite(ok, StorageChangeKind.authToken);
  }

  String? loadCurrentUserId() => _readString(_currentUserIdKey);

  Future<bool> saveCurrentUserId(String? userId) async {
    final ok = (userId == null || userId.isEmpty)
        ? await _prefs.remove(_currentUserIdKey)
        : await _prefs.setString(_currentUserIdKey, userId);
    return _afterWrite(ok, StorageChangeKind.currentUserId);
  }

  Map<String, dynamic> loadCloudSnapshots() {
    if (_powerSyncIsSourceOfTruth) {
      return Map<String, dynamic>.unmodifiable(
        _cloudSnapshotsCache ?? const {},
      );
    }
    final raw = _readString(_cloudSnapshotsKey);
    if (raw == null) {
      return const {};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return Map<String, dynamic>.unmodifiable(decoded);
      }
      return const {};
    } on FormatException {
      return const {};
    }
  }

  Map<String, dynamic>? loadCloudSnapshot(String familyId) {
    final snapshots = loadCloudSnapshots();
    final snapshot = snapshots[familyId];
    if (snapshot is Map<String, dynamic>) {
      return Map<String, dynamic>.unmodifiable(snapshot);
    }
    return null;
  }

  Future<bool> saveCloudSnapshot(
    String familyId,
    Map<String, dynamic> snapshot,
  ) async {
    if (_powerSyncIsSourceOfTruth) {
      final previous = _cloudSnapshotsCache ?? const <String, dynamic>{};
      final next = Map<String, dynamic>.from(previous)..[familyId] = snapshot;
      return _savePowerSyncValue(
        kind: StorageChangeKind.cloudSnapshots,
        previous: previous,
        next: Map<String, dynamic>.unmodifiable(next),
        updateCache: (value) => _cloudSnapshotsCache = value,
      );
    }
    final snapshots = Map<String, dynamic>.from(loadCloudSnapshots());
    snapshots[familyId] = snapshot;
    final ok = await _prefs.setString(
      _cloudSnapshotsKey,
      jsonEncode(snapshots),
    );
    return _afterWrite(ok, StorageChangeKind.cloudSnapshots);
  }

  /// Exports all local offline data for cloud upload after authentication.
  Map<String, dynamic> exportLocalData() {
    return {
      'profiles': loadProfiles()
          .map((profile) => profile.toJson())
          .toList(growable: false),
      'activeChildId': loadActiveChildId(),
      'themeMode': loadThemeMode().name,
      'pinHash': loadPinHash(),
      'xMarkHistory': loadXMarkHistory()
          .map((mark) => mark.toJson())
          .toList(growable: false),
    };
  }

  List<FamilyMember> loadFamilyMembers() {
    if (_powerSyncIsSourceOfTruth) {
      return _familyMembersCache ?? const [];
    }
    final raw = _readString(_familyMembersKey);
    if (raw == null) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final members = <FamilyMember>[];
      for (final entry in decoded) {
        if (entry is Map<String, dynamic>) {
          try {
            members.add(FamilyMember.fromJson(entry));
          } on Object {
            // Skip corrupted member entry.
          }
        }
      }
      return List<FamilyMember>.unmodifiable(members);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> saveFamilyMembers(List<FamilyMember> members) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.familyMembers,
        previous: _familyMembersCache ?? const [],
        next: List<FamilyMember>.unmodifiable(members),
        updateCache: (value) => _familyMembersCache = value,
      );
    }
    final encoded = jsonEncode(
      members.map((member) => member.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_familyMembersKey, encoded);
    return _afterWrite(ok, StorageChangeKind.familyMembers);
  }

  List<FamilyInvite> loadFamilyInvites() {
    if (_powerSyncIsSourceOfTruth) {
      return _familyInvitesCache ?? const [];
    }
    final raw = _readString(_familyInvitesKey);
    if (raw == null) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      final invites = <FamilyInvite>[];
      for (final entry in decoded) {
        if (entry is Map<String, dynamic>) {
          try {
            invites.add(FamilyInvite.fromJson(entry));
          } on Object {
            // Skip corrupted invite entry.
          }
        }
      }
      return List<FamilyInvite>.unmodifiable(invites);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> saveFamilyInvites(List<FamilyInvite> invites) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.familyInvites,
        previous: _familyInvitesCache ?? const [],
        next: List<FamilyInvite>.unmodifiable(invites),
        updateCache: (value) => _familyInvitesCache = value,
      );
    }
    final encoded = jsonEncode(
      invites.map((invite) => invite.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_familyInvitesKey, encoded);
    return _afterWrite(ok, StorageChangeKind.familyInvites);
  }

  /// Family IDs auto-created on sign-up that have no real chart data yet.
  Set<String> loadPlaceholderFamilyIds() {
    final raw = _readString(_placeholderFamiliesKey);
    if (raw == null) {
      return const {};
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<String>().toSet();
      }
      return const {};
    } on FormatException {
      return const {};
    }
  }

  Future<bool> savePlaceholderFamilyIds(Set<String> familyIds) async {
    final ok = await _prefs.setString(
      _placeholderFamiliesKey,
      jsonEncode(familyIds.toList()),
    );
    return _afterWrite(ok, StorageChangeKind.placeholderFamilies);
  }

  Future<void> markPlaceholderFamily(String familyId) async {
    final ids = Set<String>.from(loadPlaceholderFamilyIds())..add(familyId);
    await savePlaceholderFamilyIds(ids);
  }

  Future<void> unmarkPlaceholderFamily(String familyId) async {
    final ids = Set<String>.from(loadPlaceholderFamilyIds());
    if (ids.remove(familyId)) {
      await savePlaceholderFamilyIds(ids);
    }
  }

  bool isPlaceholderFamily(String familyId) =>
      loadPlaceholderFamilyIds().contains(familyId);

  List<Map<String, dynamic>> loadPendingFamilyChanges() {
    if (_powerSyncIsSourceOfTruth) {
      return _pendingFamilyChangesCache ?? const [];
    }
    final raw = _readString(_pendingFamilyChangesKey);
    if (raw == null) {
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(Map<String, dynamic>.unmodifiable)
          .toList(growable: false);
    } on FormatException {
      return const [];
    }
  }

  Future<bool> savePendingFamilyChanges(
    List<Map<String, dynamic>> changes,
  ) async {
    if (_powerSyncIsSourceOfTruth) {
      return _savePowerSyncValue(
        kind: StorageChangeKind.pendingChanges,
        previous: _pendingFamilyChangesCache ?? const [],
        next: List<Map<String, dynamic>>.unmodifiable(changes),
        updateCache: (value) => _pendingFamilyChangesCache = value,
      );
    }
    final ok = await _prefs.setString(
      _pendingFamilyChangesKey,
      jsonEncode(changes),
    );
    return _afterWrite(ok, StorageChangeKind.pendingChanges);
  }

  /// Replaces the device's local chart data with a family cloud snapshot.
  ///
  /// Family-scoped data (children, charts, prizes, history) is applied while
  /// device-local preferences such as the parental PIN are left untouched.
  List<ChildProfile> _profilesFromSnapshot(Object? rawProfiles) {
    final profiles = <ChildProfile>[];
    if (rawProfiles is! List) return profiles;
    for (final entry in rawProfiles) {
      if (entry is Map<String, dynamic>) {
        try {
          profiles.add(ChildProfile.fromJson(entry));
        } on Object {
          // Skip corrupted profile entry.
        }
      }
    }
    return profiles;
  }

  List<XMark> _historyFromSnapshot(Object? rawHistory) {
    final history = <XMark>[];
    if (rawHistory is! List) return history;
    for (final entry in rawHistory) {
      if (entry is Map<String, dynamic>) {
        try {
          history.add(XMark.fromJson(entry));
        } on Object {
          // Skip corrupted history entry.
        }
      }
    }
    return history;
  }

  Future<bool> applyCloudSnapshotToLocal(
    Map<String, dynamic> snapshot, {
    int? expectedRevision,
  }) async {
    if (expectedRevision != null && _chartDataRevision != expectedRevision) {
      return false;
    }
    if (_powerSyncIsSourceOfTruth) {
      // Apply the whole snapshot synchronously so concurrent local writes
      // cannot interleave between profiles, active child, and history.
      final rawProfiles = snapshot['profiles'];
      final rawHistory = snapshot['xMarkHistory'];
      _profilesCache = List<ChildProfile>.unmodifiable(
        rawProfiles is List
            ? _profilesFromSnapshot(rawProfiles)
            : (_profilesCache ?? const []),
      );
      final activeChildId = snapshot['activeChildId'];
      _activeChildIdCache = activeChildId is String && activeChildId.isNotEmpty
          ? activeChildId
          : null;
      _historyCache = List<XMark>.unmodifiable(
        rawHistory is List
            ? _historyFromSnapshot(rawHistory)
            : (_historyCache ?? const []),
      );
      _chartDataRevision++;
      return true;
    }

    final rawProfiles = snapshot['profiles'];
    if (rawProfiles is List) {
      await saveProfiles(_profilesFromSnapshot(rawProfiles));
    }
    final activeChildId = snapshot['activeChildId'];
    if (activeChildId is String && activeChildId.isNotEmpty) {
      await saveActiveChildId(activeChildId);
    } else {
      await saveActiveChildId(null);
    }
    final rawHistory = snapshot['xMarkHistory'];
    if (rawHistory is List) {
      await saveXMarkHistory(_historyFromSnapshot(rawHistory));
    }
    return true;
  }

  /// Whether local storage currently contains offline data worth syncing.
  bool hasLocalData() {
    return loadProfiles().isNotEmpty ||
        loadXMarkHistory().isNotEmpty ||
        loadActiveChildId() != null ||
        loadPinHash() != null ||
        loadThemeMode() != ThemeMode.system;
  }

  String? _readString(String key) {
    try {
      final value = _prefs.getString(key);
      return (value == null || value.isEmpty) ? null : value;
    } on TypeError {
      return null;
    }
  }
}

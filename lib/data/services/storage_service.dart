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

/// Listener invoked after a legacy write succeeds.
typedef StorageChangeListener = Future<void> Function(
  StorageChangeKind kind,
  StorageService storage,
);

/// Local persistence cache and PowerSync migration source.
///
/// Historically this class was the app's only storage (SharedPreferences).
/// With PowerSync enabled it is retained as a synchronous in-memory-first
/// cache for the existing controllers and as the one-time migration source
/// (MC-050). In the real app a [StorageChangeListener] mirrors every write
/// into the PowerSync SQLite database. SharedPreferences is still used for
/// small device-only session/preference values and the migration flag.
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

  final SharedPreferences _prefs;
  StorageChangeListener? _changeListener;

  /// Registers the PowerSync mirror (or removes it with `null`).
  void setChangeListener(StorageChangeListener? listener) {
    _changeListener = listener;
  }

  Future<bool> _afterWrite(bool ok, StorageChangeKind kind) async {
    if (!ok || _changeListener == null) {
      return ok;
    }
    try {
      await _changeListener!(kind, this);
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
    final encoded = jsonEncode(
      profiles.map((profile) => profile.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_profilesKey, encoded);
    return _afterWrite(ok, StorageChangeKind.profiles);
  }

  String? loadActiveChildId() {
    try {
      return _prefs.getString(_activeChildIdKey);
    } on TypeError {
      return null;
    }
  }

  Future<bool> saveActiveChildId(String? id) async {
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
    final encoded = jsonEncode(
      history.map((mark) => mark.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_xMarkHistoryKey, encoded);
    return _afterWrite(ok, StorageChangeKind.xMarkHistory);
  }

  List<UserAccount> loadAuthUsers() {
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
    final encoded = jsonEncode(
      users.map((user) => user.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_authUsersKey, encoded);
    return _afterWrite(ok, StorageChangeKind.authUsers);
  }

  List<Family> loadFamilies() {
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
    final encoded = jsonEncode(
      members.map((member) => member.toJson()).toList(growable: false),
    );
    final ok = await _prefs.setString(_familyMembersKey, encoded);
    return _afterWrite(ok, StorageChangeKind.familyMembers);
  }

  List<FamilyInvite> loadFamilyInvites() {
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
  Future<void> applyCloudSnapshotToLocal(Map<String, dynamic> snapshot) async {
    final rawProfiles = snapshot['profiles'];
    if (rawProfiles is List) {
      final profiles = <ChildProfile>[];
      for (final entry in rawProfiles) {
        if (entry is Map<String, dynamic>) {
          try {
            profiles.add(ChildProfile.fromJson(entry));
          } on Object {
            // Skip corrupted profile entry.
          }
        }
      }
      await saveProfiles(profiles);
    }
    final activeChildId = snapshot['activeChildId'];
    if (activeChildId is String && activeChildId.isNotEmpty) {
      await saveActiveChildId(activeChildId);
    } else {
      await saveActiveChildId(null);
    }
    final rawHistory = snapshot['xMarkHistory'];
    if (rawHistory is List) {
      final history = <XMark>[];
      for (final entry in rawHistory) {
        if (entry is Map<String, dynamic>) {
          try {
            history.add(XMark.fromJson(entry));
          } on Object {
            // Skip corrupted history entry.
          }
        }
      }
      await saveXMarkHistory(history);
    }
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

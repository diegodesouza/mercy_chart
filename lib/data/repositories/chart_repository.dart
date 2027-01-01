import 'package:material_ui/material_ui.dart';

import '../../domain/models/child_profile.dart';
import '../../domain/models/x_mark.dart';
import '../services/storage_service.dart';

/// Snapshot of persisted Mercy Chart data loaded by [ChartRepository].
@immutable
class LoadedChartData {
  const LoadedChartData({
    required this.profiles,
    required this.activeChildId,
    required this.themeMode,
    required this.autoResetChildNames,
    this.xMarkHistory = const [],
    this.hasPin = false,
    this.profilesChanged = false,
    this.activeChildIdChanged = false,
  });

  final List<ChildProfile> profiles;
  final String? activeChildId;
  final ThemeMode themeMode;
  final List<String> autoResetChildNames;
  final List<XMark> xMarkHistory;
  final bool hasPin;
  final bool profilesChanged;
  final bool activeChildIdChanged;

  bool get needsPersist => profilesChanged || activeChildIdChanged;
}

/// Synchronous chart-data repository over the app's local cache.
///
/// In the application, PowerSync hydrates and persists the chart data behind
/// this compatibility cache; standalone tests can use SharedPreferences.
class ChartRepository {
  ChartRepository({
    required StorageService storageService,
    DateTime Function()? clock,
  }) : _storage = storageService,
       _clock = clock ?? DateTime.now;

  final StorageService _storage;
  final DateTime Function() _clock;

  /// Synchronously reads persisted local state and computes any due
  /// daily/weekly auto-resets so the UI can render on the very first frame.
  LoadedChartData loadSnapshot() {
    final now = _clock();
    final storedProfiles = _storage.loadProfiles();
    final autoResetNames = <String>[];
    var profilesChanged = false;

    final profiles = storedProfiles
        .map((profile) {
          if (profile.resetFrequency.shouldReset(
            lastReset: profile.lastResetAt,
            now: now,
          )) {
            profilesChanged = true;
            if (profile.currentXCount > 0 || profile.prizeClaimedThisCycle) {
              autoResetNames.add(profile.name);
            }
            return profile.copyWith(
              currentXCount: 0,
              prizeClaimedThisCycle: false,
              xMarks: const [],
              lastResetAt: now,
            );
          }
          return profile;
        })
        .toList(growable: false);

    final storedActiveId = _storage.loadActiveChildId();
    final resolvedActiveId = profiles.any((p) => p.id == storedActiveId)
        ? storedActiveId
        : (profiles.isNotEmpty ? profiles.first.id : null);

    return LoadedChartData(
      profiles: profiles,
      activeChildId: resolvedActiveId,
      themeMode: _storage.loadThemeMode(),
      autoResetChildNames: autoResetNames,
      xMarkHistory: _storage.loadXMarkHistory(),
      hasPin: _storage.loadPinHash() != null,
      profilesChanged: profilesChanged,
      activeChildIdChanged: resolvedActiveId != storedActiveId,
    );
  }

  /// Loads persisted data and immediately writes back any due auto-resets or
  /// repaired active selection to local disk.
  Future<LoadedChartData> loadAndApplyAutoResets() async {
    final snapshot = loadSnapshot();
    await persistSnapshot(snapshot);
    return snapshot;
  }

  /// Persists any pending mutations produced by [loadSnapshot].
  Future<void> persistSnapshot(LoadedChartData snapshot) async {
    if (snapshot.profilesChanged) {
      await _storage.saveProfiles(snapshot.profiles);
    }
    if (snapshot.activeChildIdChanged) {
      await _storage.saveActiveChildId(snapshot.activeChildId);
    }
  }

  Future<bool> saveProfiles(List<ChildProfile> profiles) =>
      _storage.saveProfiles(profiles);

  Future<bool> saveActiveChildId(String? id) => _storage.saveActiveChildId(id);

  Future<bool> saveThemeMode(ThemeMode mode) => _storage.saveThemeMode(mode);

  String? loadPinHash() => _storage.loadPinHash();

  Future<bool> savePinHash(String? pinHash) => _storage.savePinHash(pinHash);

  Future<bool> saveXMarkHistory(List<XMark> history) =>
      _storage.saveXMarkHistory(history);

  DateTime now() => _clock();
}

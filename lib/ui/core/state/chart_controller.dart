import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../data/powersync/powersync_providers.dart';
import '../../../data/powersync/powersync_service.dart';
import '../../../data/repositories/chart_repository.dart';
import '../../../data/services/storage_service.dart';
import '../../../domain/models/child_profile.dart';
import '../../../domain/models/prize_config.dart';
import '../../../domain/models/reset_frequency.dart';
import '../../../domain/models/x_mark.dart';
import '../../../domain/services/chart_service.dart';
import '../../../domain/services/family_service.dart';
import '../../../domain/services/pin_service.dart';

/// Immutable UI state exposed by [ChartController].
@immutable
class AppChartState {
  const AppChartState({
    this.profiles = const [],
    this.activeChildId,
    this.selectedPeriod,
    this.themeMode = ThemeMode.system,
    this.hasPin = false,
    this.xMarkHistory = const [],
    this.autoResetNoticeNames = const [],
    this.isInitialized = false,
  });

  final List<ChildProfile> profiles;
  final String? activeChildId;

  /// Optional manual period override used by `ChartService.selectActivePrize`.
  final PrizePeriod? selectedPeriod;
  final ThemeMode themeMode;
  final bool hasPin;
  final List<XMark> xMarkHistory;
  final List<String> autoResetNoticeNames;
  final bool isInitialized;

  ChildProfile? get activeChild {
    if (profiles.isEmpty) {
      return null;
    }
    for (final profile in profiles) {
      if (profile.id == activeChildId) {
        return profile;
      }
    }
    return profiles.first;
  }

  AppChartState copyWith({
    List<ChildProfile>? profiles,
    Object? activeChildId = _sentinel,
    Object? selectedPeriod = _sentinel,
    ThemeMode? themeMode,
    bool? hasPin,
    List<XMark>? xMarkHistory,
    List<String>? autoResetNoticeNames,
    bool? isInitialized,
  }) {
    return AppChartState(
      profiles: profiles ?? this.profiles,
      activeChildId: identical(activeChildId, _sentinel)
          ? this.activeChildId
          : activeChildId as String?,
      selectedPeriod: identical(selectedPeriod, _sentinel)
          ? this.selectedPeriod
          : selectedPeriod as PrizePeriod?,
      themeMode: themeMode ?? this.themeMode,
      hasPin: hasPin ?? this.hasPin,
      xMarkHistory: xMarkHistory ?? this.xMarkHistory,
      autoResetNoticeNames: autoResetNoticeNames ?? this.autoResetNoticeNames,
      isInitialized: isInitialized ?? this.isInitialized,
    );
  }

  static const Object _sentinel = Object();
}

/// Must be overridden in `ProviderScope` with an initialized [StorageService].
final storageServiceProvider = Provider<StorageService>((ref) {
  throw UnimplementedError(
    'storageServiceProvider must be overridden before use.',
  );
});

/// Optional clock override for deterministic tests.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final chartServiceProvider = Provider<ChartService>(
  (ref) => const ChartService(),
);

final pinServiceProvider = Provider<PinService>((ref) => const PinService());

final chartRepositoryProvider = Provider<ChartRepository>((ref) {
  return ChartRepository(
    storageService: ref.watch(storageServiceProvider),
    clock: ref.watch(clockProvider),
  );
});

final chartControllerProvider =
    NotifierProvider<ChartController, AppChartState>(ChartController.new);

/// Manages Mercy Chart state, actions, and persistence via [ChartRepository].
class ChartController extends Notifier<AppChartState> {
  static const _uuid = Uuid();

  ChartRepository get _repository => ref.read(chartRepositoryProvider);
  ChartService get _chartService => ref.read(chartServiceProvider);
  PinService get _pinService => ref.read(pinServiceProvider);

  StreamSubscription<void>? _powerSyncSubscription;
  bool _reloadingFromPowerSync = false;
  bool _powerSyncReloadQueued = false;

  @override
  AppChartState build() {
    final powerSync = ref.watch(powerSyncServiceProvider);
    _powerSyncSubscription?.cancel();
    if (powerSync != null) {
      // Local writes and remote sync downloads both surface as SQLite update
      // notifications. Refresh the synchronous UI cache reactively (MC-045).
      _powerSyncSubscription = powerSync.watchFamilyDataChanges().listen((_) {
        unawaited(_reloadFromPowerSync(powerSync));
      });
      // Sync may finish before this provider subscribes, so read the local
      // PowerSync snapshot once to catch rows whose update event was missed.
      Future<void>.microtask(() {
        if (ref.mounted) {
          unawaited(_reloadFromPowerSync(powerSync));
        }
      });
      ref.onDispose(() {
        _powerSyncSubscription?.cancel();
      });
    }

    final snapshot = _repository.loadSnapshot();
    if (snapshot.needsPersist || snapshot.autoResetChildNames.isNotEmpty) {
      Future.microtask(() async {
        await _repository.persistSnapshot(snapshot);
        if (ref.mounted && snapshot.autoResetChildNames.isNotEmpty) {
          state = state.copyWith(
            autoResetNoticeNames: snapshot.autoResetChildNames,
          );
        }
      });
    }

    return AppChartState(
      profiles: snapshot.profiles,
      activeChildId: snapshot.activeChildId,
      themeMode: snapshot.themeMode,
      hasPin: snapshot.hasPin,
      xMarkHistory: snapshot.xMarkHistory,
      isInitialized: true,
    );
  }

  /// Applies PowerSync data to the in-memory cache and updates the UI.
  /// Coalesces bursts of table notifications.
  Future<void> _reloadFromPowerSync(
    PowerSyncService powerSync, {
    bool force = false,
  }) async {
    if (_reloadingFromPowerSync) {
      _powerSyncReloadQueued = true;
      return;
    }
    _reloadingFromPowerSync = true;
    try {
      final changed = await powerSync.hydrateChartCacheFromPowerSync(
        ref.read(storageServiceProvider),
        force: force,
      );
      if (!ref.mounted || (!changed && !force)) {
        return;
      }
      final loaded = await _repository.loadAndApplyAutoResets();
      if (!ref.mounted) {
        return;
      }
      state = AppChartState(
        profiles: loaded.profiles,
        activeChildId: loaded.activeChildId,
        themeMode: loaded.themeMode,
        hasPin: loaded.hasPin,
        xMarkHistory: loaded.xMarkHistory,
        autoResetNoticeNames: loaded.autoResetChildNames,
        isInitialized: true,
      );
    } finally {
      _reloadingFromPowerSync = false;
      if (_powerSyncReloadQueued && ref.mounted) {
        _powerSyncReloadQueued = false;
        unawaited(_reloadFromPowerSync(powerSync));
      }
    }
  }

  /// Synchronously loads current data from the repository when initialized,
  /// and runs any due automatic daily/weekly resets.
  Future<void> refreshAndCheckResets() async {
    final loaded = await _repository.loadAndApplyAutoResets();
    state = AppChartState(
      profiles: loaded.profiles,
      activeChildId: loaded.activeChildId,
      themeMode: loaded.themeMode,
      hasPin: loaded.hasPin,
      xMarkHistory: loaded.xMarkHistory,
      autoResetNoticeNames: loaded.autoResetChildNames,
      isInitialized: true,
    );
  }

  void clearAutoResetNotice() {
    if (state.autoResetNoticeNames.isEmpty) {
      return;
    }
    state = state.copyWith(autoResetNoticeNames: const []);
  }

  void selectPeriod(PrizePeriod period) {
    if (state.selectedPeriod == period) {
      return;
    }
    state = state.copyWith(selectedPeriod: period);
  }

  Future<void> selectChild(String childId) async {
    if (state.activeChildId == childId ||
        !state.profiles.any((p) => p.id == childId)) {
      return;
    }
    state = state.copyWith(activeChildId: childId, selectedPeriod: null);
    await _repository.saveActiveChildId(childId);
  }

  Future<ChildProfile> addChild({
    required String name,
    required String avatarEmoji,
    required int avatarColorValue,
    required List<PrizeConfig> prizes,
    required ResetFrequency resetFrequency,
  }) async {
    final normalizedPrizes = prizes
        .map(
          (prize) => prize.id.isEmpty ? prize.copyWith(id: _uuid.v4()) : prize,
        )
        .toList(growable: false);

    final profile = ChildProfile(
      id: _uuid.v4(),
      name: name.trim(),
      avatarEmoji: avatarEmoji,
      avatarColorValue: avatarColorValue,
      prizes: normalizedPrizes,
      resetFrequency: resetFrequency,
      lastResetAt: _repository.now(),
    );

    final powerSync = ref.read(powerSyncServiceProvider);
    List<ChildProfile> baseProfiles;
    if (powerSync != null) {
      await powerSync.createChild(profile);
      final storage = ref.read(storageServiceProvider);
      await powerSync.hydrateSignedInChartCache(storage);
      baseProfiles = storage.loadProfiles();
    } else {
      baseProfiles = state.profiles;
    }

    // Re-read after the async write: a watcher reload may have updated
    // profiles while createChild was in flight.
    final updated = [
      ...baseProfiles.where((candidate) => candidate.id != profile.id),
      profile,
    ];
    state = state.copyWith(
      profiles: updated,
      activeChildId: profile.id,
      selectedPeriod: null,
      isInitialized: true,
    );
    await _repository.saveProfiles(updated);
    await _repository.saveActiveChildId(profile.id);
    if (powerSync != null) {
      await powerSync.hydrateSignedInChartCache(
        ref.read(storageServiceProvider),
      );
    }
    await _syncFamilyData('child_added');
    return profile;
  }

  Future<void> addPrize(String childId, PrizeConfig prize) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return;
    }
    final normalized = prize.id.isEmpty
        ? prize.copyWith(id: _uuid.v4())
        : prize;
    await updateChild(_chartService.upsertPrize(target, normalized));
  }

  Future<void> updatePrize(String childId, PrizeConfig prize) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return;
    }
    await updateChild(_chartService.upsertPrize(target, prize));
  }

  Future<void> removePrize(String childId, String prizeId) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return;
    }
    await updateChild(_chartService.removePrize(target, prizeId));
  }

  Future<void> togglePrizeActive(String childId, String prizeId) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return;
    }
    await updateChild(_chartService.togglePrizeActive(target, prizeId));
  }

  Future<void> updateChild(ChildProfile updatedProfile) async {
    final updated = state.profiles
        .map((p) => p.id == updatedProfile.id ? updatedProfile : p)
        .toList(growable: false);
    state = state.copyWith(profiles: updated);
    await _repository.saveProfiles(updated);
    await _syncFamilyData('child_updated');
  }

  Future<void> deleteChild(String childId) async {
    final updated = state.profiles
        .where((p) => p.id != childId)
        .toList(growable: false);
    final updatedHistory = state.xMarkHistory
        .where((mark) => mark.childId != childId)
        .toList(growable: false);
    final nextActiveId = state.activeChildId == childId
        ? (updated.isNotEmpty ? updated.first.id : null)
        : state.activeChildId;

    state = state.copyWith(
      profiles: updated,
      activeChildId: nextActiveId,
      xMarkHistory: updatedHistory,
    );
    await _repository.saveProfiles(updated);
    await _repository.saveActiveChildId(nextActiveId);
    await _repository.saveXMarkHistory(updatedHistory);
    await _syncFamilyData('child_deleted');
  }

  /// Places one X mark on the active child's chart (up to 3) with an optional
  /// short context [note] (max 200 chars).
  Future<bool> placeX([String? childId, String? note]) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return false;
    }

    final activePrize = _chartService.selectActivePrize(
      target,
      period: state.selectedPeriod,
    );
    final powerSync = ref.read(powerSyncServiceProvider);
    if (powerSync != null) {
      final placed = await powerSync.placeX(
        target.id,
        note: note,
        createdBy: powerSync.supabaseClient?.auth.currentUser?.id,
        timestamp: _repository.now(),
        prizeId: activePrize.id.isEmpty ? null : activePrize.id,
        prizeName: activePrize.name,
        prizeEmoji: activePrize.emoji,
      );
      if (!placed) {
        return false;
      }
      await _reloadFromPowerSync(powerSync, force: true);
      return true;
    }
    final updated = _chartService.placeX(
      target,
      note: note,
      timestamp: _repository.now(),
      prize: activePrize,
    );
    if (updated == target) {
      return false;
    }
    final newMark = updated.xMarks.last;
    final updatedHistory = [...state.xMarkHistory, newMark];
    final updatedProfiles = state.profiles
        .map((p) => p.id == updated.id ? updated : p)
        .toList(growable: false);
    state = state.copyWith(
      profiles: updatedProfiles,
      xMarkHistory: updatedHistory,
    );
    await _repository.saveProfiles(updatedProfiles);
    await _repository.saveXMarkHistory(updatedHistory);
    await _syncFamilyData('x_placed');
    return true;
  }

  /// Updates the note attached to a specific X mark on [childId]'s chart.
  Future<void> updateXMarkNote(
    String childId, {
    required int markIndex,
    String? note,
  }) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return;
    }
    final updated = _chartService.updateXMarkNote(
      target,
      markIndex: markIndex,
      note: note,
    );
    if (updated == target) {
      return;
    }
    final updatedMark = updated.xMarks[markIndex];
    final updatedHistory = state.xMarkHistory
        .map(
          (mark) =>
              mark.childId == updatedMark.childId &&
                  mark.timestamp == updatedMark.timestamp
              ? updatedMark
              : mark,
        )
        .toList(growable: false);
    final updatedProfiles = state.profiles
        .map((p) => p.id == updated.id ? updated : p)
        .toList(growable: false);
    state = state.copyWith(
      profiles: updatedProfiles,
      xMarkHistory: updatedHistory,
    );
    await _repository.saveProfiles(updatedProfiles);
    await _repository.saveXMarkHistory(updatedHistory);
    await _syncFamilyData('x_mark_note_updated');
  }

  /// Removes the most recent X mark (and its note) on the active child's chart.
  Future<bool> undoX([String? childId]) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return false;
    }

    final removedMark = target.xMarks.isNotEmpty ? target.xMarks.last : null;
    final updated = _chartService.undoX(target);
    if (updated == target) {
      return false;
    }
    var updatedHistory = state.xMarkHistory;
    if (removedMark != null) {
      final index = updatedHistory.lastIndexWhere(
        (mark) =>
            mark.childId == removedMark.childId &&
            mark.timestamp == removedMark.timestamp,
      );
      if (index >= 0) {
        final copy = List<XMark>.from(updatedHistory)..removeAt(index);
        updatedHistory = List<XMark>.unmodifiable(copy);
      }
    }
    final updatedProfiles = state.profiles
        .map((p) => p.id == updated.id ? updated : p)
        .toList(growable: false);
    state = state.copyWith(
      profiles: updatedProfiles,
      xMarkHistory: updatedHistory,
    );
    await _repository.saveProfiles(updatedProfiles);
    await _repository.saveXMarkHistory(updatedHistory);
    await _syncFamilyData('x_undone');
    return true;
  }

  /// Celebrates and marks the current cycle's prize as earned.
  Future<bool> claimPrize([String? childId]) async {
    final target = _resolveTarget(childId);
    if (target == null || !target.canEarnPrize) {
      return false;
    }

    final activePrize = _chartService.selectActivePrize(
      target,
      period: state.selectedPeriod,
    );
    final updated = target.copyWith(
      prizesEarned: target.prizesEarned + 1,
      prizeClaimedThisCycle: true,
    );
    final claimedTrack = target.xMarks;
    final updatedHistory = state.xMarkHistory
        .map((mark) {
          final claimed = claimedTrack.any(
            (entry) =>
                entry.timestamp == mark.timestamp &&
                entry.childId == mark.childId,
          );
          if (!claimed) {
            return mark;
          }
          return mark.copyWith(
            prizeId:
                mark.prizeId ??
                (activePrize.id.isEmpty ? null : activePrize.id),
            prizeName: mark.prizeName ?? activePrize.name,
            prizeEmoji: mark.prizeEmoji ?? activePrize.emoji,
            prizeAwarded: true,
          );
        })
        .toList(growable: false);
    state = state.copyWith(xMarkHistory: updatedHistory);
    await updateChild(updated);
    await _repository.saveXMarkHistory(updatedHistory);
    await _syncFamilyData('prize_claimed');
    return true;
  }

  /// Resets the target child's chart to 0 X marks for a fresh start.
  Future<void> resetChart([String? childId]) async {
    final target = _resolveTarget(childId);
    if (target == null) {
      return;
    }

    final powerSync = ref.read(powerSyncServiceProvider);
    if (powerSync != null) {
      await powerSync.resetChart(target.id, timestamp: _repository.now());
      await _reloadFromPowerSync(powerSync, force: true);
      return;
    }

    final updated = _chartService.resetChart(
      target,
      timestamp: _repository.now(),
    );
    await updateChild(updated);
    await _syncFamilyData('chart_reset');
  }

  /// Resets every child's chart to 0 X marks while keeping profiles & history.
  Future<void> resetAllCharts() async {
    final now = _repository.now();
    final powerSync = ref.read(powerSyncServiceProvider);
    if (powerSync != null) {
      // Reset each child transactionally; history is retained in x_marks.
      for (final profile in state.profiles) {
        await powerSync.resetChart(profile.id, timestamp: now);
      }
      await _reloadFromPowerSync(powerSync, force: true);
      return;
    }
    final updated = state.profiles
        .map((profile) => _chartService.resetChart(profile, timestamp: now))
        .toList(growable: false);
    state = state.copyWith(profiles: updated);
    await _repository.saveProfiles(updated);
    await _syncFamilyData('charts_reset');
  }

  Future<void> updateThemeMode(ThemeMode mode) async {
    if (state.themeMode == mode) {
      return;
    }
    state = state.copyWith(themeMode: mode);
    await _repository.saveThemeMode(mode);
  }

  /// Verifies a 4-digit PIN against the locally stored SHA-256 hash.
  bool verifyPin(String pin) {
    return _pinService.verifyPin(pin, _repository.loadPinHash());
  }

  /// Sets a new 4-digit parental PIN stored as a salted SHA-256 hash.
  Future<bool> setPin(String pin) async {
    if (!_pinService.isValidPin(pin)) {
      return false;
    }
    final hash = _pinService.hashPin(pin);
    final saved = await _repository.savePinHash(hash);
    if (saved) {
      state = state.copyWith(hasPin: true);
    }
    return saved;
  }

  /// Replaces the existing PIN after verifying [currentPin].
  Future<bool> changePin({
    required String currentPin,
    required String newPin,
  }) async {
    if (!verifyPin(currentPin) || !_pinService.isValidPin(newPin)) {
      return false;
    }
    return setPin(newPin);
  }

  /// Resets the parental PIN to [PinService.defaultPin] (`1234`), stored as a
  /// salted SHA-256 hash.
  Future<bool> resetPinToDefault() => setPin(PinService.defaultPin);

  /// Removes PIN protection after verifying [currentPin].
  Future<bool> removePin(String currentPin) async {
    if (!verifyPin(currentPin)) {
      return false;
    }
    final removed = await _repository.savePinHash(null);
    if (removed) {
      state = state.copyWith(hasPin: false);
    }
    return removed;
  }

  /// Pushes the latest local chart data to the signed-in user's family cloud
  /// snapshot so all members receive the change.
  Future<void> _syncFamilyData(String event) async {
    if (ref.read(powerSyncServiceProvider) != null) {
      // PowerSync replicates the normalized tables directly.
      return;
    }
    final storage = ref.read(storageServiceProvider);
    final userId = storage.loadCurrentUserId();
    if (userId == null) {
      return;
    }
    UserAccount? user;
    for (final candidate in storage.loadAuthUsers()) {
      if (candidate.id == userId) {
        user = candidate;
        break;
      }
    }
    final familyId = user?.familyId;
    if (familyId == null || familyId.isEmpty) {
      return;
    }
    final familyService = FamilyService(
      storageService: storage,
      clock: ref.read(clockProvider),
    );
    if (!familyService.isMemberOf(familyId, userId)) {
      return;
    }
    try {
      await familyService.pushCurrentLocalData(
        familyId,
        userId,
        event: event,
        updatedAt: ref.read(clockProvider)().toUtc(),
      );
    } on Object {
      // Keep local changes safe even if the cloud push fails.
    }
  }

  ChildProfile? _resolveTarget(String? childId) {
    if (childId == null) {
      return state.activeChild;
    }
    for (final profile in state.profiles) {
      if (profile.id == childId) {
        return profile;
      }
    }
    return null;
  }
}

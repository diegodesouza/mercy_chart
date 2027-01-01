import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/powersync/powersync_providers.dart';
import '../../../data/powersync/powersync_service.dart';
import '../../../domain/services/family_service.dart';
import 'auth_controller.dart';
import 'chart_controller.dart';

/// Immutable UI state for the current user's family/membership.
@immutable
class FamilyState {
  const FamilyState({
    this.family,
    this.members = const [],
    this.activeInvite,
    this.isOwner = false,
    this.isLoading = false,
    this.isInitialized = false,
  });

  final Family? family;
  final List<FamilyMemberView> members;
  final FamilyInvite? activeInvite;
  final bool isOwner;
  final bool isLoading;
  final bool isInitialized;

  bool get hasFamily => family != null;
  List<FamilyMemberView> get otherMembers =>
      members.where((member) => !member.isOwner).toList(growable: false);
  bool get hasOtherMembers => otherMembers.isNotEmpty;

  FamilyState copyWith({
    Family? family,
    bool clearFamily = false,
    List<FamilyMemberView>? members,
    FamilyInvite? activeInvite,
    bool clearInvite = false,
    bool? isOwner,
    bool? isLoading,
    bool? isInitialized,
  }) {
    return FamilyState(
      family: clearFamily ? null : (family ?? this.family),
      members: members ?? this.members,
      activeInvite: clearInvite ? null : (activeInvite ?? this.activeInvite),
      isOwner: isOwner ?? this.isOwner,
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
    );
  }
}

final familyServiceProvider = Provider<FamilyService>((ref) {
  return FamilyService(
    storageService: ref.watch(storageServiceProvider),
    clock: ref.watch(clockProvider),
  );
});

final familyControllerProvider =
    NotifierProvider<FamilyController, FamilyState>(FamilyController.new);

/// Coordinates family membership, invites, removal, and sync for the UI.
class FamilyController extends Notifier<FamilyState> {
  FamilyService get _service => ref.read(familyServiceProvider);

  StreamSubscription<void>? _powerSyncSubscription;
  bool _reloadingFamily = false;
  bool _familyReloadQueued = false;

  @override
  FamilyState build() {
    final powerSync = ref.watch(powerSyncServiceProvider);
    _powerSyncSubscription?.cancel();
    if (powerSync != null) {
      _powerSyncSubscription = powerSync.watchFamilyDataChanges().listen((_) {
        unawaited(_reloadFamilyFromPowerSync(powerSync));
      });
      ref.onDispose(() {
        _powerSyncSubscription?.cancel();
      });
    }
    final userId = ref.watch(
      authControllerProvider.select((state) => state.user?.id),
    );
    return _loadForUser(userId);
  }

  Future<void> _reloadFamilyFromPowerSync(PowerSyncService powerSync) async {
    if (_reloadingFamily) {
      _familyReloadQueued = true;
      return;
    }
    _reloadingFamily = true;
    try {
      final changed = await powerSync.hydrateFamilyCacheFromPowerSync(
        ref.read(storageServiceProvider),
      );
      if (!ref.mounted || !changed) {
        return;
      }
      state = _loadForUser(_currentUserId);
    } finally {
      _reloadingFamily = false;
      if (_familyReloadQueued && ref.mounted) {
        _familyReloadQueued = false;
        unawaited(_reloadFamilyFromPowerSync(powerSync));
      }
    }
  }

  FamilyState _loadForUser(String? userId, {bool loading = false}) {
    if (userId == null) {
      return FamilyState(isLoading: loading, isInitialized: true);
    }
    final family = _service.familyForUser(userId);
    if (family == null) {
      return FamilyState(isLoading: loading, isInitialized: true);
    }
    final member = _service.memberFor(family.id, userId);
    return FamilyState(
      family: family,
      members: _service.memberViews(family.id),
      activeInvite: _service.activeInvite(family.id),
      isOwner: member?.isOwner ?? false,
      isLoading: loading,
      isInitialized: true,
    );
  }

  String? get _currentUserId =>
      ref.read(authControllerProvider).user?.id ??
      ref.read(storageServiceProvider).loadCurrentUserId();

  /// Reloads family, members, and active invite from storage.
  void refresh() {
    state = _loadForUser(_currentUserId);
    final userId = _currentUserId;
    final familyId = state.family?.id;
    if (userId != null && familyId != null) {
      // Restore the user's family link if needed after accepting an invite.
      final storage = ref.read(storageServiceProvider);
      final users = storage
          .loadAuthUsers()
          .map((user) {
            if (user.id == userId && user.familyId != familyId) {
              return user.copyWith(familyId: familyId);
            }
            return user;
          })
          .toList(growable: false);
      if (users.any((user) => user.id == userId && user.familyId == familyId)) {
        // Fire-and-forget lightweight persistence.
        storage.saveAuthUsers(users);
      }
    }
  }

  Future<FamilyInvite> createInvite() async {
    final userId = _currentUserId;
    final family = state.family;
    if (userId == null || family == null) {
      throw const FamilyException('Sign in to a family account first.');
    }
    state = state.copyWith(isLoading: true);
    try {
      final powerSync = ref.read(powerSyncServiceProvider);
      final FamilyInvite invite;
      if (powerSync != null) {
        invite = await powerSync.createInvite(
          family.id,
          createdBy: userId,
          now: ref.read(clockProvider)(),
        );
        await powerSync.hydrateFamilyCacheFromPowerSync(
          ref.read(storageServiceProvider),
        );
      } else {
        invite = await _service.createInvite(family.id, userId: userId);
      }
      state = _loadForUser(userId);
      return invite;
    } on Object {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> cancelInvite() async {
    final userId = _currentUserId;
    final family = state.family;
    if (userId == null || family == null) {
      return;
    }
    await _service.cancelInvite(family.id, userId: userId);
    state = _loadForUser(userId);
  }

  InvitePreview previewInvite(String code) => _service.previewInvite(code);

  Future<FamilyMember> acceptInvite(String code) async {
    final userId = _currentUserId;
    if (userId == null) {
      throw const FamilyException(
        'Sign in or create an account before accepting an invite.',
      );
    }
    state = state.copyWith(isLoading: true);
    try {
      final powerSync = ref.read(powerSyncServiceProvider);
      final FamilyMember member;
      if (powerSync != null) {
        member = await powerSync.acceptInvite(
          code,
          userId,
          now: ref.read(clockProvider)(),
        );
        final storage = ref.read(storageServiceProvider);
        // SQLite already cleared any dissolved placeholder and updated the
        // user's family link. Hydrate the in-memory cache before chart reload.
        await powerSync.hydrateAuthUsersFromPowerSync(storage);
        await powerSync.hydrateFamilyCacheFromPowerSync(storage);
        await powerSync.hydrateChartCacheFromPowerSync(storage);
      } else {
        member = await _service.acceptInvite(code, userId);
        final family = _service.findFamily(member.familyId);
        if (family != null) {
          final storage = ref.read(storageServiceProvider);
          await storage.saveAuthUsers(
            storage
                .loadAuthUsers()
                .map((user) {
                  if (user.id == userId) {
                    return user.copyWith(familyId: family.id);
                  }
                  return user;
                })
                .toList(growable: false),
          );
        }
      }
      await ref.read(chartControllerProvider.notifier).refreshAndCheckResets();
      state = _loadForUser(userId);
      return member;
    } on Object {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  Future<void> removeMember(String userId) async {
    final actorId = _currentUserId;
    final family = state.family;
    if (actorId == null || family == null) {
      return;
    }
    state = state.copyWith(isLoading: true);
    try {
      final powerSync = ref.read(powerSyncServiceProvider);
      if (powerSync != null) {
        await powerSync.removeMember(
          family.id,
          userId,
          requesterId: actorId,
          now: ref.read(clockProvider)(),
        );
        final storage = ref.read(storageServiceProvider);
        await powerSync.hydrateAuthUsersFromPowerSync(storage);
        await powerSync.hydrateFamilyCacheFromPowerSync(storage);
      } else {
        await _service.removeMember(family.id, userId, requesterId: actorId);
      }
      state = _loadForUser(actorId);
    } on Object {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  /// Pulls the latest cloud family snapshot into local storage and refreshes
  /// the chart UI.
  Future<bool> syncFromCloud() async {
    final family = state.family;
    if (family == null) {
      return false;
    }
    final powerSync = ref.read(powerSyncServiceProvider);
    if (powerSync != null) {
      final storage = ref.read(storageServiceProvider);
      final familyChanged = await powerSync.hydrateFamilyCacheFromPowerSync(
        storage,
      );
      final chartChanged = await powerSync.hydrateChartCacheFromPowerSync(
        storage,
        familyId: family.id,
      );
      final changed = familyChanged || chartChanged;
      if (changed) {
        await ref
            .read(chartControllerProvider.notifier)
            .refreshAndCheckResets();
        refresh();
      }
      return changed;
    }
    final synced = await _service.syncFamilyDataToLocal(family.id);
    if (synced) {
      await ref.read(chartControllerProvider.notifier).refreshAndCheckResets();
      refresh();
    }
    return synced;
  }

  Stream<Map<String, dynamic>?> watchFamilyData() {
    final family = state.family;
    if (family == null) {
      return const Stream.empty();
    }
    return _service.watchFamilyData(family.id);
  }
}

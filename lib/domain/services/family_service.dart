import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../data/services/storage_service.dart';
import '../models/family.dart';
import '../models/family_invite.dart';
import '../models/user_account.dart';

export '../models/family.dart';
export '../models/family_invite.dart';
export '../models/user_account.dart';

/// Thrown when a family/membership/invite operation is not allowed or fails.
class FamilyException implements Exception {
  const FamilyException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Preview details for an invite code before accepting it.
@immutable
class InvitePreview {
  const InvitePreview({this.invite, this.family, this.errorMessage});

  final FamilyInvite? invite;
  final Family? family;
  final String? errorMessage;

  bool get isValid => errorMessage == null && invite != null && family != null;
  String get familyName => family?.name ?? 'A family';
}

/// Manages family membership, invites, permissions, removal, and realtime
/// snapshot synchronization between family members.
class FamilyService {
  FamilyService({
    required StorageService storageService,
    DateTime Function()? clock,
  }) : _storage = storageService,
       _clock = clock ?? DateTime.now;

  static const String alreadyInFamilyMessage =
      "You're already in a family. Remove yourself first.";
  static const String inviteCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static final Random _random = Random.secure();

  final StorageService _storage;
  final DateTime Function() _clock;
  bool _offline = false;

  StorageService get storage => _storage;
  bool get isOffline => _offline;

  /// Simulates connectivity loss for offline queueing tests.
  void setOffline(bool offline) {
    _offline = offline;
  }

  // ---------------------------------------------------------------------------
  // Members & permissions
  // ---------------------------------------------------------------------------

  List<FamilyMember> membersOf(String familyId) {
    final members = _storage
        .loadFamilyMembers()
        .where((member) => member.familyId == familyId)
        .toList(growable: false);
    // Owners first, then by join date.
    final sorted = List<FamilyMember>.from(members)
      ..sort((a, b) {
        if (a.isOwner != b.isOwner) {
          return a.isOwner ? -1 : 1;
        }
        return a.joinedAt.compareTo(b.joinedAt);
      });
    return List<FamilyMember>.unmodifiable(sorted);
  }

  List<FamilyMember> getMembers(String familyId) => membersOf(familyId);

  FamilyMember? memberFor(String familyId, String userId) {
    for (final member in _storage.loadFamilyMembers()) {
      if (member.familyId == familyId && member.userId == userId) {
        return member;
      }
    }
    return null;
  }

  /// Returns the family the user currently belongs to, if any.
  Family? familyForUser(String userId) {
    for (final member in _storage.loadFamilyMembers()) {
      if (member.userId == userId) {
        for (final family in _storage.loadFamilies()) {
          if (family.id == member.familyId) {
            return family;
          }
        }
      }
    }
    return null;
  }

  Family? findFamily(String familyId) {
    for (final family in _storage.loadFamilies()) {
      if (family.id == familyId) {
        return family;
      }
    }
    return null;
  }

  UserAccount? findUser(String userId) {
    for (final user in _storage.loadAuthUsers()) {
      if (user.id == userId) {
        return user;
      }
    }
    return null;
  }

  /// Resolves dashboard-friendly member info (account + membership).
  List<FamilyMemberView> memberViews(String familyId) {
    final usersById = {
      for (final user in _storage.loadAuthUsers()) user.id: user,
    };
    return membersOf(familyId)
        .map(
          (member) =>
              FamilyMemberView(member: member, user: usersById[member.userId]),
        )
        .toList(growable: false);
  }

  bool isOwner(String familyId, String userId) =>
      memberFor(familyId, userId)?.isOwner ?? false;

  bool isMemberOf(String familyId, String userId) =>
      memberFor(familyId, userId) != null;

  bool canManageChildren(String familyId, String userId) =>
      isMemberOf(familyId, userId);

  bool canPlaceX(String familyId, String userId) =>
      isMemberOf(familyId, userId);

  bool canResetX(String familyId, String userId) =>
      isMemberOf(familyId, userId);

  bool canEditPrizes(String familyId, String userId) =>
      isMemberOf(familyId, userId);

  bool canInvite(String familyId, String userId) => isOwner(familyId, userId);

  bool canRemoveMembers(String familyId, String userId) =>
      isOwner(familyId, userId);

  // ---------------------------------------------------------------------------
  // Invites
  // ---------------------------------------------------------------------------

  /// Creates a unique 8-character invite for [familyId], valid 7 days.
  ///
  /// Only the family owner may create invites. Creating a new invite
  /// invalidates any previous active invite for the family.
  Future<FamilyInvite> createInvite(
    String familyId, {
    String? userId,
    String? requesterId,
  }) async {
    final actorId = _resolveActor(userId ?? requesterId);
    _requireFamily(familyId);
    if (actorId == null || !isOwner(familyId, actorId)) {
      throw const FamilyException('Only the family owner can invite members.');
    }

    final now = _clock().toUtc();
    final invites = List<FamilyInvite>.from(_storage.loadFamilyInvites());
    final updated = <FamilyInvite>[];
    for (final invite in invites) {
      if (invite.familyId == familyId && invite.isActive(now)) {
        updated.add(invite.copyWith(invalidatedAt: now));
      } else {
        updated.add(invite);
      }
    }

    final code = _generateUniqueCode(invites);
    final invite = FamilyInvite(
      code: code,
      familyId: familyId,
      createdByUserId: actorId,
      createdAt: now,
      expiresAt: now.add(FamilyInvite.validity),
    );
    updated.add(invite);
    await _storage.saveFamilyInvites(updated);

    // Make sure the family's current chart data is available for the invitee.
    if (_storage.loadCloudSnapshot(familyId) == null) {
      await pushCurrentLocalData(familyId, actorId, event: 'invite_created');
    }
    return invite;
  }

  /// Returns the active, non-expired invite for [familyId], if any.
  FamilyInvite? activeInvite(String familyId) {
    final now = _clock().toUtc();
    FamilyInvite? latest;
    for (final invite in _storage.loadFamilyInvites()) {
      if (invite.familyId != familyId || !invite.isActive(now)) {
        continue;
      }
      if (latest == null || invite.createdAt.isAfter(latest.createdAt)) {
        latest = invite;
      }
    }
    return latest;
  }

  FamilyInvite? pendingInvite(String familyId) => activeInvite(familyId);

  /// Cancels the currently active invite for [familyId]. Owner-only.
  Future<void> cancelInvite(
    String familyId, {
    String? userId,
    String? requesterId,
  }) async {
    final actorId = _resolveActor(userId ?? requesterId);
    _requireFamily(familyId);
    if (actorId == null || !isOwner(familyId, actorId)) {
      throw const FamilyException('Only the family owner can cancel invites.');
    }
    final now = _clock().toUtc();
    final invites = _storage
        .loadFamilyInvites()
        .map((invite) {
          if (invite.familyId == familyId && invite.isActive(now)) {
            return invite.copyWith(cancelledAt: now, invalidatedAt: now);
          }
          return invite;
        })
        .toList(growable: false);
    await _storage.saveFamilyInvites(invites);
  }

  /// Validates an invite code and returns preview context for UI.
  InvitePreview previewInvite(String code) {
    final normalized = _normalizeCode(code);
    final invite = _findInvite(normalized);
    if (invite == null) {
      return const InvitePreview(errorMessage: 'Invite code not found.');
    }
    final error = _validationError(invite);
    if (error != null) {
      return InvitePreview(invite: invite, errorMessage: error);
    }
    final family = findFamily(invite.familyId);
    if (family == null) {
      return InvitePreview(
        invite: invite,
        errorMessage: 'The family for this invite no longer exists.',
      );
    }
    return InvitePreview(invite: invite, family: family);
  }

  /// Accepts an invite code for [userId] and adds them as a family member.
  ///
  /// On success, family data is synced to the local device and the invite is
  /// marked as used so it cannot be accepted again.
  Future<FamilyMember> acceptInvite(String inviteCode, String userId) async {
    final now = _clock().toUtc();
    final code = _normalizeCode(inviteCode);
    final invites = List<FamilyInvite>.from(_storage.loadFamilyInvites());
    final inviteIndex = invites.indexWhere((invite) => invite.code == code);
    if (inviteIndex < 0) {
      throw const FamilyException('Invite code not found.');
    }
    final invite = invites[inviteIndex];
    final error = _validationError(invite);
    if (error != null) {
      throw FamilyException(error);
    }

    final users = List<UserAccount>.from(_storage.loadAuthUsers());
    final userIndex = users.indexWhere((user) => user.id == userId);
    if (userIndex < 0) {
      throw const FamilyException(
        'No account found. Sign up first, then accept the invite.',
      );
    }
    final user = users[userIndex];
    final family = findFamily(invite.familyId);
    if (family == null) {
      throw const FamilyException(
        'The family for this invite no longer exists.',
      );
    }

    var members = List<FamilyMember>.from(_storage.loadFamilyMembers());
    final existingTarget = members.where(
      (m) => m.familyId == family.id && m.userId == userId,
    );
    if (existingTarget.isNotEmpty) {
      // Mark invite used to satisfy single-use semantics.
      invites[inviteIndex] = invite.copyWith(usedAt: now, usedByUserId: userId);
      await _storage.saveFamilyInvites(invites);
      throw const FamilyException("You're already a member of this family.");
    }

    // The user can only belong to one family at a time. A brand-new parent
    // account gets a solo placeholder family on sign-up; allow replacing that
    // empty placeholder when joining someone else's family.
    final existingMemberships = members
        .where((member) => member.userId == userId)
        .toList(growable: false);
    final otherMemberships = existingMemberships
        .where((member) => member.familyId != family.id)
        .toList(growable: false);
    if (otherMemberships.isNotEmpty) {
      final currentFamilyId = otherMemberships.first.familyId;
      final currentFamilyMembers = members
          .where((member) => member.familyId == currentFamilyId)
          .toList(growable: false);
      final isSoloOwnerPlaceholder =
          otherMemberships.length == 1 &&
          otherMemberships.first.isOwner &&
          currentFamilyMembers.length <= 1 &&
          user.familyId == currentFamilyId &&
          (findFamily(currentFamilyId)?.ownerId == userId) &&
          _storage.isPlaceholderFamily(currentFamilyId);
      if (!isSoloOwnerPlaceholder) {
        throw const FamilyException(alreadyInFamilyMessage);
      }
      // Dissolve the auto-created placeholder family and its membership.
      final removedFamilyIds = {currentFamilyId};
      members = members
          .where((member) => !removedFamilyIds.contains(member.familyId))
          .toList();
      final families = _storage
          .loadFamilies()
          .where((f) => !removedFamilyIds.contains(f.id))
          .toList(growable: false);
      await _storage.saveFamilies(families);
      await _storage.unmarkPlaceholderFamily(currentFamilyId);
    }

    members.add(
      FamilyMember(
        familyId: family.id,
        userId: userId,
        role: FamilyRole.member,
        joinedAt: now,
      ),
    );
    await _storage.saveFamilyMembers(members);

    users[userIndex] = user.copyWith(familyId: family.id);
    await _storage.saveAuthUsers(users);

    invites[inviteIndex] = invite.copyWith(usedAt: now, usedByUserId: userId);
    await _storage.saveFamilyInvites(invites);

    // Download/sync all family data (children, charts, prizes, history).
    final snapshot = _storage.loadCloudSnapshot(family.id);
    if (snapshot != null) {
      await _storage.applyCloudSnapshotToLocal(snapshot);
    } else {
      await pushCurrentLocalData(family.id, userId, event: 'member_joined');
    }

    return memberFor(family.id, userId)!;
  }

  // ---------------------------------------------------------------------------
  // Removing members / ownership
  // ---------------------------------------------------------------------------

  /// Removes [userId] from [familyId]. Owner-only; owner cannot remove self.
  Future<List<FamilyMember>> removeMember(
    String familyId,
    String userId, {
    String? requesterId,
    String? actingUserId,
    String? actorId,
  }) async {
    final actor =
        _resolveActor(requesterId ?? actingUserId ?? actorId) ??
        _resolveActor(null);
    _requireFamily(familyId);
    if (actor == null || !isOwner(familyId, actor)) {
      throw const FamilyException('Only the family owner can remove members.');
    }
    final target = memberFor(familyId, userId);
    if (target == null) {
      throw const FamilyException(
        'That person is not a member of this family.',
      );
    }
    if (userId == actor) {
      throw const FamilyException(
        'You cannot remove yourself. Transfer ownership or delete the family.',
      );
    }
    if (target.isOwner) {
      throw const FamilyException('The family owner cannot be removed.');
    }

    final members = _storage
        .loadFamilyMembers()
        .where(
          (member) => !(member.familyId == familyId && member.userId == userId),
        )
        .toList(growable: false);
    await _storage.saveFamilyMembers(members);

    // Revoke family access for the removed member (their local chart data is
    // intentionally left untouched on their device).
    final users = _storage
        .loadAuthUsers()
        .map((user) {
          if (user.id == userId && user.familyId == familyId) {
            return user.copyWith(familyId: '');
          }
          return user;
        })
        .toList(growable: false);
    await _storage.saveAuthUsers(users);

    return membersOf(familyId);
  }

  /// Transfers ownership of [familyId] from the current owner to [newOwnerId].
  Future<void> transferOwnership(
    String familyId,
    String newOwnerId, {
    String? requesterId,
  }) async {
    final actor = _resolveActor(requesterId);
    _requireFamily(familyId);
    if (actor == null || !isOwner(familyId, actor)) {
      throw const FamilyException(
        'Only the family owner can transfer ownership.',
      );
    }
    final newOwner = memberFor(familyId, newOwnerId);
    if (newOwner == null) {
      throw const FamilyException('New owner must be a member of the family.');
    }
    final members = _storage
        .loadFamilyMembers()
        .map((member) {
          if (member.familyId != familyId) {
            return member;
          }
          if (member.userId == actor) {
            return member.copyWith(role: FamilyRole.member);
          }
          if (member.userId == newOwnerId) {
            return member.copyWith(role: FamilyRole.owner);
          }
          return member;
        })
        .toList(growable: false);
    await _storage.saveFamilyMembers(members);
    final families = _storage
        .loadFamilies()
        .map((family) {
          if (family.id == familyId) {
            return family.copyWith(ownerId: newOwnerId);
          }
          return family;
        })
        .toList(growable: false);
    await _storage.saveFamilies(families);
  }

  // ---------------------------------------------------------------------------
  // Realtime sync (MC-040)
  // ---------------------------------------------------------------------------

  Map<String, dynamic>? loadFamilySnapshot(String familyId) =>
      _storage.loadCloudSnapshot(familyId);

  /// Pushes the full local chart dataset as a family change event.
  Future<bool> pushCurrentLocalData(
    String familyId,
    String userId, {
    String event = 'family_data_updated',
    DateTime? updatedAt,
  }) {
    return pushFamilyData(
      familyId,
      _storage.exportLocalData(),
      userId: userId,
      event: event,
      updatedAt: updatedAt,
    );
  }

  /// Writes [data] to the family cloud snapshot with change metadata.
  ///
  /// Last-write-wins is resolved by timestamp: an older write does not
  /// overwrite a newer snapshot. When offline, the change is queued locally
  /// and synced later via [flushPendingChanges].
  Future<bool> pushFamilyData(
    String familyId,
    Map<String, dynamic> data, {
    required String userId,
    String event = 'family_data_updated',
    DateTime? updatedAt,
  }) async {
    if (!isMemberOf(familyId, userId)) {
      throw const FamilyException('You no longer have access to this family.');
    }
    final timestamp = (updatedAt ?? _clock()).toUtc();
    if (_offline) {
      await _enqueueChange(
        familyId: familyId,
        userId: userId,
        data: data,
        event: event,
        timestamp: timestamp,
      );
      return false;
    }

    final existing = _storage.loadCloudSnapshot(familyId);
    if (existing != null) {
      final existingTimestamp = _parseMetaTimestamp(existing);
      // Last-write-wins: ignore strictly older writes.
      if (existingTimestamp != null && timestamp.isBefore(existingTimestamp)) {
        return false;
      }
    }

    final existingMeta = _metaOf(existing);
    final existingEvents = (existing?['_events'] as List<dynamic>? ?? const [])
        .map((entry) => Map<String, dynamic>.from(entry as Map))
        .toList();
    final revision = ((existingMeta['revision'] as num?)?.toInt() ?? 0) + 1;
    final snapshot = <String, dynamic>{
      ...data,
      '_meta': {
        'updatedAt': timestamp.toIso8601String(),
        'updatedByUserId': userId,
        'revision': revision,
        'lastEvent': event,
      },
      '_events': [
        ...existingEvents,
        {
          'type': event,
          'familyId': familyId,
          'userId': userId,
          'timestamp': timestamp.toIso8601String(),
          'revision': revision,
        },
      ].take(100).toList(growable: false),
    };
    await _storage.saveCloudSnapshot(familyId, snapshot);
    // Once a family has real activity it is no longer an empty sign-up
    // placeholder that can be silently replaced by accepting an invite.
    await _storage.unmarkPlaceholderFamily(familyId);
    return true;
  }

  /// Queues a change made while offline.
  Future<void> _enqueueChange({
    required String familyId,
    required String userId,
    required Map<String, dynamic> data,
    required String event,
    required DateTime timestamp,
  }) async {
    final pending = List<Map<String, dynamic>>.from(
      _storage.loadPendingFamilyChanges(),
    );
    pending.add({
      'familyId': familyId,
      'userId': userId,
      'data': data,
      'event': event,
      'timestamp': timestamp.toIso8601String(),
    });
    await _storage.savePendingFamilyChanges(pending);
  }

  List<Map<String, dynamic>> pendingChanges() =>
      _storage.loadPendingFamilyChanges();

  /// Replays queued offline changes in timestamp order.
  Future<int> flushPendingChanges() async {
    final pending = List<Map<String, dynamic>>.from(
      _storage.loadPendingFamilyChanges(),
    );
    if (pending.isEmpty) {
      return 0;
    }
    pending.sort(
      (a, b) => (a['timestamp'] as String).compareTo(b['timestamp'] as String),
    );
    final remaining = <Map<String, dynamic>>[];
    var synced = 0;
    _offline = false;
    for (final change in pending) {
      try {
        final applied = await pushFamilyData(
          change['familyId'] as String,
          Map<String, dynamic>.from(change['data'] as Map),
          userId: change['userId'] as String,
          event: change['event'] as String? ?? 'offline_change',
          updatedAt: DateTime.parse(change['timestamp'] as String),
        );
        if (applied) {
          synced++;
        }
      } on Object {
        remaining.add(change);
      }
    }
    await _storage.savePendingFamilyChanges(remaining);
    return synced;
  }

  /// Loads the latest family snapshot into this device's local storage.
  Future<bool> syncFamilyDataToLocal(String familyId) async {
    final snapshot = _storage.loadCloudSnapshot(familyId);
    if (snapshot == null) {
      return false;
    }
    await _storage.applyCloudSnapshotToLocal(snapshot);
    return true;
  }

  /// Emits the family snapshot whenever it changes (polling realtime stream).
  Stream<Map<String, dynamic>?> watchFamilyData(
    String familyId, {
    Duration pollInterval = const Duration(seconds: 1),
  }) {
    late StreamController<Map<String, dynamic>?> controller;
    Timer? timer;
    String? lastSignature;

    String? signatureOf(Map<String, dynamic>? snapshot) {
      if (snapshot == null) {
        return null;
      }
      final meta = _metaOf(snapshot);
      return '${meta['revision']}:${meta['updatedAt']}';
    }

    Future<void> emit({bool force = false}) async {
      final snapshot = _storage.loadCloudSnapshot(familyId);
      final signature = signatureOf(snapshot);
      if (force || signature != lastSignature) {
        lastSignature = signature;
        if (!controller.isClosed) {
          controller.add(snapshot);
        }
      }
    }

    controller = StreamController<Map<String, dynamic>?>(
      onListen: () {
        emit(force: true);
        timer = Timer.periodic(pollInterval, (_) => emit());
      },
      onCancel: () {
        timer?.cancel();
      },
    );
    return controller.stream;
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  void _requireFamily(String familyId) {
    if (findFamily(familyId) == null) {
      throw const FamilyException('Family not found.');
    }
  }

  String? _resolveActor(String? explicit) {
    final candidate = explicit ?? _storage.loadCurrentUserId();
    if (candidate == null || candidate.isEmpty) {
      return null;
    }
    return candidate;
  }

  String _generateUniqueCode(List<FamilyInvite> existing) {
    final used = existing.map((invite) => invite.code).toSet();
    for (var attempt = 0; attempt < 100; attempt++) {
      final buffer = StringBuffer();
      for (var i = 0; i < FamilyInvite.codeLength; i++) {
        buffer.write(
          inviteCodeAlphabet[_random.nextInt(inviteCodeAlphabet.length)],
        );
      }
      final code = buffer.toString();
      if (!used.contains(code)) {
        return code;
      }
    }
    // Fallback deterministic suffix if entropy space somehow collided.
    final stamp = _clock().microsecondsSinceEpoch
        .toRadixString(36)
        .toUpperCase();
    return stamp.padLeft(FamilyInvite.codeLength, 'X').substring(0, 8);
  }

  String _normalizeCode(String code) => code.trim().toUpperCase();

  FamilyInvite? _findInvite(String normalizedCode) {
    for (final invite in _storage.loadFamilyInvites()) {
      if (invite.code == normalizedCode) {
        return invite;
      }
    }
    return null;
  }

  String? _validationError(FamilyInvite invite) {
    final now = _clock().toUtc();
    if (invite.isUsed) {
      return 'This invite has already been used.';
    }
    if (invite.isCancelled || (invite.isInvalidated && invite.isExpired(now))) {
      return 'This invite is no longer active.';
    }
    if (invite.isInvalidated) {
      return 'This invite was replaced by a newer invite.';
    }
    if (invite.isExpired(now)) {
      return 'This invite has expired.';
    }
    return null;
  }

  Map<String, dynamic> _metaOf(Map<String, dynamic>? snapshot) {
    final meta = snapshot?['_meta'];
    if (meta is Map<String, dynamic>) {
      return meta;
    }
    if (meta is Map) {
      return Map<String, dynamic>.from(meta);
    }
    return const {};
  }

  DateTime? _parseMetaTimestamp(Map<String, dynamic> snapshot) {
    final raw = _metaOf(snapshot)['updatedAt'];
    if (raw is String) {
      return DateTime.tryParse(raw)?.toUtc();
    }
    return null;
  }

  /// Parses an invite code from a `mercychart://invite/CODE` deep link.
  static String? codeFromDeepLink(String? link) =>
      FamilyInvite.parseCodeFromDeepLink(link);

  /// Builds a `mailto:` invite URL with the deep link prefilled.
  static String mailtoLink(FamilyInvite invite, {String? familyName}) {
    final family = familyName ?? 'my family';
    final subject = Uri.encodeComponent('Join $family on Mercy Chart');
    final body = Uri.encodeComponent(
      'Join our family on Mercy Chart using code ${invite.code}:\n${invite.deepLink}',
    );
    return 'mailto:?subject=$subject&body=$body';
  }

  /// Returns a JSON-encodable debug description of the family snapshot.
  String snapshotSignature(Map<String, dynamic>? snapshot) =>
      jsonEncode(_metaOf(snapshot));
}

/// A member joined with their user account for display in the UI.
@immutable
class FamilyMemberView {
  const FamilyMemberView({required this.member, this.user});

  final FamilyMember member;
  final UserAccount? user;

  String get userId => member.userId;
  String get displayName => user?.displayName ?? 'Family member';
  String get email => user?.email ?? '';
  String get roleLabel => member.role.label;
  bool get isOwner => member.isOwner;
  String get avatarInitial =>
      displayName.isEmpty ? '?' : displayName.characters.first.toUpperCase();
}

import 'package:material_ui/material_ui.dart';

/// Family workspace owned by a parent [UserAccount].
@immutable
class Family {
  Family({
    required this.id,
    String? name,
    String? ownerId,
    String? ownerUserId,
    required this.createdAt,
  }) : ownerId = ownerId ?? ownerUserId ?? '',
       name = (name == null || name.trim().isEmpty) ? 'My Family' : name.trim();

  final String id;
  final String name;
  final String ownerId;
  final DateTime createdAt;

  String get ownerUserId => ownerId;

  Family copyWith({
    String? id,
    String? name,
    String? ownerId,
    String? ownerUserId,
    DateTime? createdAt,
  }) {
    return Family(
      id: id ?? this.id,
      name: name ?? this.name,
      ownerId: ownerId ?? ownerUserId ?? this.ownerId,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'ownerId': ownerId,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory Family.fromJson(Map<String, dynamic> json) {
    final createdAtRaw = json['createdAt'] as String?;
    return Family(
      id: json['id'] as String,
      name: json['name'] as String?,
      ownerId: json['ownerId'] as String?,
      ownerUserId: json['ownerUserId'] as String?,
      createdAt: createdAtRaw != null
          ? DateTime.tryParse(createdAtRaw) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Family &&
            other.id == id &&
            other.ownerId == ownerId &&
            other.name == name &&
            other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(id, ownerId, name, createdAt);
}

/// Membership role within a family.
enum FamilyRole {
  owner,
  member;

  String get label => switch (this) {
    FamilyRole.owner => 'Owner',
    FamilyRole.member => 'Member',
  };

  static FamilyRole fromName(String? value) => switch (value) {
    'owner' => FamilyRole.owner,
    _ => FamilyRole.member,
  };
}

/// Links a [UserAccount] to a [Family] with role-based permissions.
@immutable
class FamilyMember {
  const FamilyMember({
    required this.familyId,
    required this.userId,
    required this.role,
    required this.joinedAt,
  });

  final String familyId;
  final String userId;
  final FamilyRole role;
  final DateTime joinedAt;

  bool get isOwner => role == FamilyRole.owner;
  bool get isMember => role == FamilyRole.member;
  String get roleName => role.name;

  /// Owners and members can both manage children, charts, X marks, and prizes.
  bool get canManageChildren => true;
  bool get canPlaceX => true;
  bool get canResetX => true;
  bool get canEditPrizes => true;

  /// Only owners can invite or remove family members.
  bool get canInviteMembers => isOwner;
  bool get canRemoveMembers => isOwner;
  bool get hasFullPermissions => isOwner;
  bool get hasOperationalPermissions => true;

  FamilyMember copyWith({
    String? familyId,
    String? userId,
    FamilyRole? role,
    DateTime? joinedAt,
  }) {
    return FamilyMember(
      familyId: familyId ?? this.familyId,
      userId: userId ?? this.userId,
      role: role ?? this.role,
      joinedAt: joinedAt ?? this.joinedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'familyId': familyId,
      'userId': userId,
      'role': role.name,
      'joinedAt': joinedAt.toIso8601String(),
    };
  }

  factory FamilyMember.fromJson(Map<String, dynamic> json) {
    final joinedRaw = json['joinedAt'] as String?;
    return FamilyMember(
      familyId: json['familyId'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      role: FamilyRole.fromName(json['role'] as String?),
      joinedAt: joinedRaw != null
          ? DateTime.tryParse(joinedRaw) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FamilyMember &&
            other.familyId == familyId &&
            other.userId == userId &&
            other.role == role &&
            other.joinedAt == joinedAt;
  }

  @override
  int get hashCode => Object.hash(familyId, userId, role, joinedAt);
}

typedef MemberRole = FamilyRole;

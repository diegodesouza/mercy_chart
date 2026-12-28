import 'package:material_ui/material_ui.dart';

/// A single-use family invite code with a 7-day expiry and deep link.
@immutable
class FamilyInvite {
  const FamilyInvite({
    required this.code,
    required this.familyId,
    required this.createdByUserId,
    required this.createdAt,
    required this.expiresAt,
    this.usedAt,
    this.usedByUserId,
    this.cancelledAt,
    this.invalidatedAt,
  });

  static const int codeLength = 8;
  static const Duration validity = Duration(days: 7);
  static const String deepLinkPrefix = 'mercychart://invite/';

  final String code;
  final String familyId;
  final String createdByUserId;
  final DateTime createdAt;
  final DateTime expiresAt;
  final DateTime? usedAt;
  final String? usedByUserId;
  final DateTime? cancelledAt;
  final DateTime? invalidatedAt;

  String get deepLink => '$deepLinkPrefix$code';
  String get link => deepLink;
  String get inviteCode => code;
  String get inviteLink => deepLink;
  bool get isUsed => usedAt != null;
  bool get isCancelled => cancelledAt != null;
  bool get isInvalidated => invalidatedAt != null;

  bool isExpired([DateTime? now]) {
    final reference = (now ?? DateTime.now()).toUtc();
    return !reference.isBefore(expiresAt.toUtc());
  }

  bool isActive([DateTime? now]) {
    return !isUsed && !isCancelled && !isInvalidated && !isExpired(now);
  }

  FamilyInvite copyWith({
    String? code,
    String? familyId,
    String? createdByUserId,
    DateTime? createdAt,
    DateTime? expiresAt,
    DateTime? usedAt,
    String? usedByUserId,
    DateTime? cancelledAt,
    DateTime? invalidatedAt,
  }) {
    return FamilyInvite(
      code: code ?? this.code,
      familyId: familyId ?? this.familyId,
      createdByUserId: createdByUserId ?? this.createdByUserId,
      createdAt: createdAt ?? this.createdAt,
      expiresAt: expiresAt ?? this.expiresAt,
      usedAt: usedAt ?? this.usedAt,
      usedByUserId: usedByUserId ?? this.usedByUserId,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      invalidatedAt: invalidatedAt ?? this.invalidatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'familyId': familyId,
      'createdByUserId': createdByUserId,
      'createdAt': createdAt.toIso8601String(),
      'expiresAt': expiresAt.toIso8601String(),
      if (usedAt != null) 'usedAt': usedAt!.toIso8601String(),
      if (usedByUserId != null) 'usedByUserId': usedByUserId,
      if (cancelledAt != null) 'cancelledAt': cancelledAt!.toIso8601String(),
      if (invalidatedAt != null)
        'invalidatedAt': invalidatedAt!.toIso8601String(),
    };
  }

  factory FamilyInvite.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(String key) {
      final raw = json[key] as String?;
      return raw == null ? null : DateTime.tryParse(raw);
    }

    final createdRaw = json['createdAt'] as String?;
    final expiresRaw = json['expiresAt'] as String?;
    final createdAt = createdRaw != null
        ? DateTime.tryParse(createdRaw) ?? DateTime.now()
        : DateTime.now();
    return FamilyInvite(
      code: json['code'] as String? ?? '',
      familyId: json['familyId'] as String? ?? '',
      createdByUserId: json['createdByUserId'] as String? ?? '',
      createdAt: createdAt,
      expiresAt: expiresRaw != null
          ? DateTime.tryParse(expiresRaw) ?? createdAt.add(validity)
          : createdAt.add(validity),
      usedAt: parseDate('usedAt'),
      usedByUserId: json['usedByUserId'] as String?,
      cancelledAt: parseDate('cancelledAt'),
      invalidatedAt: parseDate('invalidatedAt'),
    );
  }

  /// Extracts an invite code from a `mercychart://invite/CODE` deep link.
  static String? parseCodeFromDeepLink(String? link) {
    if (link == null) {
      return null;
    }
    final trimmed = link.trim();
    if (!trimmed.toLowerCase().startsWith(deepLinkPrefix)) {
      return null;
    }
    final raw = trimmed.substring(deepLinkPrefix.length);
    final code = raw.split(RegExp(r'[/?#]')).first.trim().toUpperCase();
    if (code.length != codeLength) {
      return null;
    }
    return code;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FamilyInvite &&
            other.code == code &&
            other.familyId == familyId &&
            other.createdByUserId == createdByUserId &&
            other.createdAt == createdAt &&
            other.expiresAt == expiresAt &&
            other.usedAt == usedAt &&
            other.usedByUserId == usedByUserId &&
            other.cancelledAt == cancelledAt &&
            other.invalidatedAt == invalidatedAt;
  }

  @override
  int get hashCode => Object.hash(
    code,
    familyId,
    createdByUserId,
    createdAt,
    expiresAt,
    usedAt,
    usedByUserId,
    cancelledAt,
    invalidatedAt,
  );
}

typedef Invite = FamilyInvite;

import 'package:material_ui/material_ui.dart';

/// Authentication method used to create a parent account.
enum AuthProvider {
  email,
  google,
  apple;

  String get label => switch (this) {
    AuthProvider.email => 'Email',
    AuthProvider.google => 'Google',
    AuthProvider.apple => 'Apple',
  };

  static AuthProvider fromName(String? value) => switch (value) {
    'google' => AuthProvider.google,
    'apple' => AuthProvider.apple,
    _ => AuthProvider.email,
  };
}

/// Persisted parent account record.
@immutable
class UserAccount {
  const UserAccount({
    required this.id,
    required this.email,
    required this.provider,
    required this.familyId,
    required this.createdAt,
    this.passwordHash,
  });

  final String id;
  final String email;
  final AuthProvider provider;
  final String familyId;
  final DateTime createdAt;

  /// Salted SHA-256 digest in `<salt>:<hash>` format for email accounts.
  ///
  /// Always `null` for OAuth-only accounts.
  final String? passwordHash;

  String get userId => id;
  String get providerName => provider.name;

  /// Friendly display name derived from the email local part.
  String get displayName {
    final localPart = email.split('@').first.trim();
    if (localPart.isEmpty) {
      return provider == AuthProvider.email ? 'Parent' : provider.label;
    }
    final words = localPart
        .split(RegExp(r'[._\-+]+'))
        .where((part) => part.isNotEmpty)
        .map(
          (part) => part.length == 1
              ? part.toUpperCase()
              : '${part[0].toUpperCase()}${part.substring(1)}',
        )
        .join(' ');
    return words.isEmpty ? localPart : words;
  }

  UserAccount copyWith({
    String? id,
    String? email,
    AuthProvider? provider,
    String? familyId,
    DateTime? createdAt,
    String? passwordHash,
  }) {
    return UserAccount(
      id: id ?? this.id,
      email: email ?? this.email,
      provider: provider ?? this.provider,
      familyId: familyId ?? this.familyId,
      createdAt: createdAt ?? this.createdAt,
      passwordHash: passwordHash ?? this.passwordHash,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'provider': provider.name,
      'familyId': familyId,
      'createdAt': createdAt.toIso8601String(),
      if (passwordHash != null) 'passwordHash': passwordHash,
    };
  }

  factory UserAccount.fromJson(Map<String, dynamic> json) {
    final createdAtRaw = json['createdAt'] as String?;
    return UserAccount(
      id: json['id'] as String,
      email: json['email'] as String? ?? '',
      provider: AuthProvider.fromName(json['provider'] as String?),
      familyId: json['familyId'] as String? ?? '',
      createdAt: createdAtRaw != null
          ? DateTime.tryParse(createdAtRaw) ?? DateTime.now()
          : DateTime.now(),
      passwordHash: json['passwordHash'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is UserAccount &&
            other.id == id &&
            other.email == email &&
            other.provider == provider &&
            other.familyId == familyId &&
            other.createdAt == createdAt &&
            other.passwordHash == passwordHash;
  }

  @override
  int get hashCode =>
      Object.hash(id, email, provider, familyId, createdAt, passwordHash);
}

typedef ParentUser = UserAccount;
typedef AppUser = UserAccount;
typedef User = UserAccount;

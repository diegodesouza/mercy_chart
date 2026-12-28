import 'package:material_ui/material_ui.dart';

import 'family.dart';
import 'user_account.dart';

/// Successful authentication result containing the account, owning family,
/// and signed 30-day JWT bearer token.
@immutable
class AuthSession {
  const AuthSession({
    required this.user,
    required this.family,
    required this.token,
    required this.expiresAt,
    this.isNewAccount = false,
    this.uploadedLocalData = false,
  });

  final UserAccount user;
  final Family family;
  final String token;
  final DateTime expiresAt;
  final bool isNewAccount;
  final bool uploadedLocalData;

  String get accessToken => token;
  String get authToken => token;
  String get jwt => token;
  String get jwtToken => token;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AuthSession &&
            other.user == user &&
            other.family == family &&
            other.token == token &&
            other.expiresAt == expiresAt &&
            other.isNewAccount == isNewAccount &&
            other.uploadedLocalData == uploadedLocalData;
  }

  @override
  int get hashCode => Object.hash(
    user,
    family,
    token,
    expiresAt,
    isNewAccount,
    uploadedLocalData,
  );
}

typedef AuthResult = AuthSession;

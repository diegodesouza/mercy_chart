import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import '../../domain/models/family.dart';
import '../../domain/models/user_account.dart';
import '../../domain/services/auth_service.dart'
    show AuthException, RemoteAuthGateway, RemoteAuthSession;

/// Production [RemoteAuthGateway] backed by `supabase_flutter` Auth.
class SupabaseAuthGateway implements RemoteAuthGateway {
  const SupabaseAuthGateway(this._client);

  final sb.SupabaseClient _client;

  @override
  RemoteAuthSession? get currentSession {
    final session = _client.auth.currentSession;
    final user = _client.auth.currentUser ?? session?.user;
    if (session == null ||
        user == null ||
        user.isAnonymous ||
        session.isExpired) {
      return null;
    }
    return _toRemoteSession(user, session);
  }

  @override
  Future<RemoteAuthSession> signUp({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _client.auth.signUp(
        email: email,
        password: password,
      );
      final user = response.user;
      final session = response.session;
      if (user == null || session == null) {
        throw const AuthException(
          'Check your email to confirm your account, then sign in.',
        );
      }
      return _toRemoteSession(user, session);
    } on sb.AuthException catch (error) {
      throw AuthException(error.message);
    }
  }

  @override
  Future<RemoteAuthSession> signInWithPassword({
    required String email,
    required String password,
  }) async {
    try {
      final response = await _client.auth.signInWithPassword(
        email: email,
        password: password,
      );
      final user = response.user;
      final session = response.session;
      if (user == null || session == null) {
        throw const AuthException('Unable to sign in. Try again.');
      }
      return _toRemoteSession(user, session);
    } on sb.AuthException catch (error) {
      throw AuthException(error.message);
    }
  }

  @override
  Future<RemoteAuthSession> signInWithIdToken({
    required AuthProvider provider,
    required String idToken,
  }) async {
    final oauthProvider = switch (provider) {
      AuthProvider.google => sb.OAuthProvider.google,
      AuthProvider.apple => sb.OAuthProvider.apple,
      AuthProvider.email => throw const AuthException(
        'Use email and password to sign in.',
      ),
    };
    try {
      final response = await _client.auth.signInWithIdToken(
        provider: oauthProvider,
        idToken: idToken,
      );
      final user = response.user;
      final session = response.session;
      if (user == null || session == null) {
        throw const AuthException('Unable to complete sign-in. Try again.');
      }
      return _toRemoteSession(user, session);
    } on sb.AuthException catch (error) {
      throw AuthException(error.message);
    }
  }

  @override
  Future<List<Family>> getOwnedFamilies(String userId) async {
    try {
      final rows = await _client
          .from('families')
          .select('id, name, owner_id, created_at')
          .eq('owner_id', userId)
          .limit(2);
      return rows
          .map((row) {
            final id = row['id'] as String?;
            final ownerId = row['owner_id'] as String?;
            final createdAtRaw = row['created_at'] as String?;
            final createdAt = createdAtRaw == null
                ? null
                : DateTime.tryParse(createdAtRaw);
            if (id == null || ownerId == null || createdAt == null) {
              throw const AuthException(
                'Supabase returned an incomplete family record.',
              );
            }
            return Family(
              id: id,
              name: row['name'] as String?,
              ownerId: ownerId,
              createdAt: createdAt,
            );
          })
          .toList(growable: false);
    } on sb.PostgrestException catch (error) {
      throw AuthException(
        'Could not load your Supabase family: ${error.message}',
      );
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _client.auth.signOut();
    } on Object {
      // Local sign-out should still succeed while offline.
    }
  }

  static RemoteAuthSession _toRemoteSession(sb.User user, sb.Session session) {
    final expiresAtSeconds = session.expiresAt;
    final expiresAt = expiresAtSeconds != null
        ? DateTime.fromMillisecondsSinceEpoch(
            expiresAtSeconds * 1000,
            isUtc: true,
          )
        : DateTime.now().toUtc().add(const Duration(hours: 1));
    return RemoteAuthSession(
      userId: user.id,
      email: user.email ?? '',
      accessToken: session.accessToken,
      expiresAt: expiresAt,
      isAnonymous: user.isAnonymous,
    );
  }
}

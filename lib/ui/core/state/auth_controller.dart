import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/powersync/powersync_providers.dart';
import '../../../data/powersync/supabase_auth_gateway.dart';
import '../../../domain/services/auth_service.dart';
import 'chart_controller.dart';

/// Immutable parent authentication state.
@immutable
class AuthState {
  const AuthState({
    this.user,
    this.family,
    this.token,
    this.expiresAt,
    this.isInitialized = false,
  });

  final UserAccount? user;
  final Family? family;
  final String? token;
  final DateTime? expiresAt;
  final bool isInitialized;

  bool get isSignedIn => user != null && token != null;
  bool get isAuthenticated => isSignedIn;
  UserAccount? get currentUser => user;
  Family? get currentFamily => family;
  String? get accessToken => token;
  String? get authToken => token;
  String? get jwt => token;
  String? get email => user?.email;
  String? get familyId => family?.id;

  AuthState copyWith({
    UserAccount? user,
    Family? family,
    String? token,
    DateTime? expiresAt,
    bool? isInitialized,
  }) {
    return AuthState(
      user: user ?? this.user,
      family: family ?? this.family,
      token: token ?? this.token,
      expiresAt: expiresAt ?? this.expiresAt,
      isInitialized: isInitialized ?? this.isInitialized,
    );
  }
}

final authServiceProvider = Provider<AuthService>((ref) {
  final client =
      ref.watch(supabaseClientProvider) ??
      ref.watch(powerSyncServiceProvider)?.supabaseClient;
  return AuthService(
    storageService: ref.watch(storageServiceProvider),
    clock: ref.watch(clockProvider),
    remoteAuth: client != null ? SupabaseAuthGateway(client) : null,
    requireRemoteAuth: ref.watch(appConfigProvider).hasSupabase,
  );
});

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

/// Coordinates parent authentication and exposes the current session.
class AuthController extends Notifier<AuthState> {
  AuthService get _service => ref.read(authServiceProvider);

  @override
  AuthState build() {
    final stored = _service.loadStoredSession();
    if (stored == null) {
      return const AuthState(isInitialized: true);
    }
    // Restored sessions reconnect PowerSync once the provider graph is ready.
    Future<void>.microtask(
      () => _notifyPowerSyncSignedIn(stored, repairOwnerMembership: true),
    );
    return _fromSession(stored);
  }

  Future<void> _notifyPowerSyncSignedIn(
    AuthSession session, {
    bool repairOwnerMembership = false,
  }) async {
    final powerSync = ref.read(powerSyncServiceProvider);
    if (powerSync == null) {
      return;
    }
    try {
      if (repairOwnerMembership) {
        try {
          final restoredSession = await _service.ensureOwnerMembership(session);
          if (restoredSession.family.id != session.family.id) {
            session = restoredSession;
            state = _fromSession(session);
          }
        } on Object catch (error, stackTrace) {
          // Offline startup must still connect PowerSync with the stored
          // session instead of skipping sync altogether.
          developer.log(
            'Could not repair owner membership from Supabase; continuing.',
            name: 'MercyChart.Auth',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      await powerSync.onSignedIn(
        userId: session.user.id,
        familyId: session.family.id,
        ownerFamilyId: session.family.ownerUserId == session.user.id
            ? session.family.id
            : null,
        email: session.user.email,
        accessToken: session.token,
      );
    } on Object catch (error, stackTrace) {
      // Cloud connect failures must never block local/offline auth. The sync
      // service surfaces the failure and retries in the background.
      developer.log(
        'PowerSync sign-in activation failed.',
        name: 'MercyChart.Auth',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<AuthSession> signUp(String email, String password) async {
    return _apply(await _service.signUp(email, password));
  }

  Future<AuthSession> signIn(String email, String password) async {
    return _apply(await _service.signIn(email, password));
  }

  Future<AuthSession> signInWithGoogle({String? email, String? idToken}) async {
    return _apply(
      await _service.signInWithGoogle(email: email, idToken: idToken),
    );
  }

  Future<AuthSession> signInWithApple({String? email, String? idToken}) async {
    return _apply(
      await _service.signInWithApple(email: email, idToken: idToken),
    );
  }

  Future<AuthSession> signInWithOAuth(
    AuthProvider provider, {
    String? email,
    String? idToken,
  }) async {
    return _apply(
      await _service.signInWithOAuth(provider, email: email, idToken: idToken),
    );
  }

  Future<void> signOut() async {
    final powerSync = ref.read(powerSyncServiceProvider);
    if (powerSync != null && await powerSync.pendingUploadCount() > 0) {
      throw const AuthException(
        'Sync your pending changes before signing out so they stay with this account.',
      );
    }
    if (powerSync != null) {
      try {
        await powerSync.onSignedOut();
      } on StateError catch (error) {
        throw AuthException(error.message);
      } on Exception catch (error) {
        throw AuthException(
          'Could not securely clear local account data: $error',
        );
      }
    }
    ref.read(storageServiceProvider).clearPowerSyncAccountCache();
    await ref.read(chartControllerProvider.notifier).refreshAndCheckResets();
    await _service.clearSession();
    state = const AuthState(isInitialized: true);
  }

  AuthSession _apply(AuthSession session) {
    state = _fromSession(session);
    // Connect PowerSync on auth; local SQLite stays available if cloud is not
    // configured or the network is unavailable.
    unawaited(_notifyPowerSyncSignedIn(session));
    return session;
  }

  static AuthState _fromSession(AuthSession session) {
    return AuthState(
      user: session.user,
      family: session.family,
      token: session.token,
      expiresAt: session.expiresAt,
      isInitialized: true,
    );
  }
}

// Requires powersync 2.6.0 or later.
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Use Supabase for authentication.
///
/// Gives the PowerSync SDK the signed-in user's Supabase access token.
/// Paired with `SupabaseMutationUploader` in `PowerSyncService` for
/// bidirectional sync.
class SupabaseAuthenticator implements Authenticator {
  Future<void>? _refreshFuture;
  String? _cachedToken;

  /// Returns the Supabase access token for sync, cached until the SDK calls
  /// [invalidateCredentials]. Expired sessions are refreshed before returning.
  @override
  Future<String> resolveCredentials(Future<void> abortSignal) async {
    if (_cachedToken case String token) {
      return token;
    }

    await _refreshFuture;

    final auth = Supabase.instance.client.auth;
    var session = auth.currentSession;
    if (session == null) {
      throw StateError('Not logged in');
    }
    if (session.user.isAnonymous) {
      throw StateError('A parent account is required to sync.');
    }
    if (session.isExpired) {
      session = (await auth.refreshSession()).session ?? session;
    }

    return _cachedToken = session.accessToken;
  }

  /// Clears the cached token after a session change.
  void clearCachedToken() {
    _cachedToken = null;
  }

  @override
  void invalidateCredentials() {
    _cachedToken = null;

    // Trigger an immediate refresh when PowerSync rejects a token (for example
    // after the device was offline). Timed out so resolveCredentials can retry.
    _refreshFuture = Supabase.instance.client.auth
        .refreshSession()
        .timeout(const Duration(seconds: 5))
        .then((_) => null, onError: (_) => null);
  }
}

// supabase_authenticator.dart
import 'package:powersync/powersync.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SupabaseAuthenticator implements Authenticator {
  Future<void>? _refreshFuture;
  String? _cachedToken;

  @override
  Future<String> resolveCredentials(Future<void> abortSignal) async {
    if (_cachedToken case String token) return token;
    await _refreshFuture;

    final auth = Supabase.instance.client.auth;
    var session = auth.currentSession;
    if (session == null) throw StateError('Not logged in');
    if (session.isExpired) {
      session = (await auth.refreshSession()).session ?? session;
    }
    return _cachedToken = session.accessToken;
  }

  void clearCachedToken() => _cachedToken = null;

  @override
  void invalidateCredentials() {
    _cachedToken = null;
    _refreshFuture = Supabase.instance.client.auth
        .refreshSession()
        .timeout(const Duration(seconds: 5))
        .then((_) => null, onError: (_) => null);
  }
}   
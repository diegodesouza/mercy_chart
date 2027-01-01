import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

import '../../data/services/storage_service.dart';
import '../models/auth_session.dart';
import '../models/family.dart';
import '../models/user_account.dart';
import 'jwt_service.dart';

export '../models/auth_session.dart';
export '../models/family.dart';
export '../models/user_account.dart';
export 'jwt_service.dart';

/// Thrown when an authentication request cannot be completed.
class AuthException implements Exception {
  const AuthException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Authenticated session returned by a remote auth provider (Supabase Auth).
class RemoteAuthSession {
  const RemoteAuthSession({
    required this.userId,
    required this.email,
    required this.accessToken,
    required this.expiresAt,
    this.isAnonymous = false,
  });

  final String userId;
  final String email;
  final String accessToken;
  final DateTime expiresAt;
  final bool isAnonymous;
}

/// Abstract remote authentication boundary so [AuthService] can delegate to
/// Supabase Auth in cloud builds while staying testable and offline-capable.
abstract interface class RemoteAuthGateway {
  RemoteAuthSession? get currentSession;

  Future<RemoteAuthSession> signUp({
    required String email,
    required String password,
  });

  Future<RemoteAuthSession> signInWithPassword({
    required String email,
    required String password,
  });

  Future<RemoteAuthSession> signInWithIdToken({
    required AuthProvider provider,
    required String idToken,
  });

  Future<List<Family>> getOwnedFamilies(String userId);

  Future<void> signOut();
}

/// Handles parent account registration, email/password and OAuth sign-in,
/// family creation, JWT issuing, and first-auth upload of offline local data.
class AuthService {
  AuthService({
    required StorageService storageService,
    DateTime Function()? clock,
    JwtService? jwtService,
    RemoteAuthGateway? remoteAuth,
    bool requireRemoteAuth = false,
  }) : _storage = storageService,
       _clock = clock ?? DateTime.now,
       _jwtService = jwtService ?? const JwtService(),
       // ignore: prefer_initializing_formals
       _remoteAuth = remoteAuth,
       // ignore: prefer_initializing_formals
       _requireRemoteAuth = requireRemoteAuth;

  static const Uuid _uuid = Uuid();
  static const int _minPasswordLength = 8;
  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+$');
  static final Random _random = Random.secure();

  final StorageService _storage;
  final DateTime Function() _clock;
  final JwtService _jwtService;
  final RemoteAuthGateway? _remoteAuth;
  final bool _requireRemoteAuth;

  JwtService get jwtService => _jwtService;
  bool get isRemoteAuthEnabled => _remoteAuth != null;

  /// Repairs the local owner membership before a restored session reconnects
  /// PowerSync.
  Future<AuthSession> ensureOwnerMembership(AuthSession session) async {
    if (session.family.ownerUserId != session.user.id) {
      return session;
    }

    final remoteFamily = await _remoteOwnerFamily(
      session.user.id,
      preferredFamilyId: session.family.id,
    );
    if (remoteFamily != null && remoteFamily.id != session.family.id) {
      final updatedUser = await _adoptRemoteOwnerFamily(
        remoteFamily,
        user: session.user,
      );
      if (updatedUser == null) {
        throw const AuthException(
          'Unable to update the local account family mapping.',
        );
      }
      session = AuthSession(
        user: updatedUser,
        family: remoteFamily,
        token: session.token,
        expiresAt: session.expiresAt,
        isNewAccount: session.isNewAccount,
        uploadedLocalData: session.uploadedLocalData,
      );
    }
    await _addOwnerMembership(
      session.user,
      session.family,
      _clock().toUtc(),
      forcePersist: true,
    );
    return session;
  }

  /// Creates a new parent account and a new [Family] owned by that account.
  ///
  /// Existing local offline data is uploaded to the cloud on success.
  Future<AuthSession> signUp(String email, String password) async {
    final normalizedEmail = _normalizeEmail(email);
    _validateEmail(normalizedEmail);
    _validatePassword(password);

    final remote = _remoteAuth;
    if (remote != null) {
      final remoteSession = await remote.signUp(
        email: normalizedEmail,
        password: password,
      );
      return _createSessionFromRemote(
        remoteSession,
        provider: AuthProvider.email,
        isNewAccount: true,
      );
    }

    _ensureRemoteAuthAvailable();
    final users = List<UserAccount>.from(_storage.loadAuthUsers());
    final families = List<Family>.from(_storage.loadFamilies());
    if (users.any((user) => user.email == normalizedEmail)) {
      throw const AuthException(
        'An account with this email already exists. Sign in instead.',
      );
    }

    final now = _clock().toUtc();
    final userId = _uuid.v4();
    final familyId = _uuid.v4();
    final salt = _generateSaltHex();
    final user = UserAccount(
      id: userId,
      email: normalizedEmail,
      provider: AuthProvider.email,
      familyId: familyId,
      createdAt: now,
      passwordHash: _hashPassword(password, salt),
    );
    final family = Family(
      id: familyId,
      ownerUserId: userId,
      name: _familyNameFor(normalizedEmail),
      createdAt: now,
    );

    users.add(user);
    families.add(family);
    await _storage.saveAuthUsers(users);
    await _storage.saveFamilies(families);
    await _addOwnerMembership(user, family, now);
    await _storage.markPlaceholderFamily(familyId);

    return _createSession(
      user: user,
      family: family,
      issuedAt: now,
      isNewAccount: true,
    );
  }

  /// Signs in an existing email/password parent account and returns a JWT
  /// valid for 30 days.
  Future<AuthSession> signIn(String email, String password) async {
    final normalizedEmail = _normalizeEmail(email);
    _validateEmail(normalizedEmail);
    if (password.isEmpty) {
      throw const AuthException('Enter your password.');
    }

    final remote = _remoteAuth;
    if (remote != null) {
      final remoteSession = await remote.signInWithPassword(
        email: normalizedEmail,
        password: password,
      );
      return _createSessionFromRemote(
        remoteSession,
        provider: AuthProvider.email,
        isNewAccount: false,
      );
    }

    _ensureRemoteAuthAvailable();
    final users = _storage.loadAuthUsers();
    UserAccount? user;
    for (final candidate in users) {
      if (candidate.email == normalizedEmail) {
        user = candidate;
        break;
      }
    }
    if (user == null ||
        user.provider != AuthProvider.email ||
        !_verifyPassword(password, user.passwordHash)) {
      throw const AuthException('Incorrect email or password.');
    }

    var family = _findFamilyFor(user);
    if (family == null) {
      // A member removed from a family keeps their account and local data;
      // on next sign-in they get a fresh personal family workspace.
      final now = _clock().toUtc();
      final familyId = _uuid.v4();
      family = Family(
        id: familyId,
        ownerUserId: user.id,
        name: _familyNameFor(user.email),
        createdAt: now,
      );
      final families = List<Family>.from(_storage.loadFamilies())..add(family);
      await _storage.saveFamilies(families);
      final users = _storage
          .loadAuthUsers()
          .map((candidate) {
            return candidate.id == user!.id
                ? candidate.copyWith(familyId: familyId)
                : candidate;
          })
          .toList(growable: false);
      await _storage.saveAuthUsers(users);
      await _addOwnerMembership(user, family, now);
      await _storage.markPlaceholderFamily(familyId);
      user = user.copyWith(familyId: familyId);
    }

    return _createSession(
      user: user,
      family: family,
      issuedAt: _clock().toUtc(),
      isNewAccount: false,
    );
  }

  /// Signs in with Google. On first login this creates the user record and a
  /// new [Family] owned by that user.
  Future<AuthSession> signInWithGoogle({String? email, String? idToken}) {
    return signInWithOAuth(AuthProvider.google, email: email, idToken: idToken);
  }

  /// Signs in with Apple. On first login this creates the user record and a
  /// new [Family] owned by that user.
  Future<AuthSession> signInWithApple({String? email, String? idToken}) {
    return signInWithOAuth(AuthProvider.apple, email: email, idToken: idToken);
  }

  /// Shared OAuth sign-in flow for supported providers.
  Future<AuthSession> signInWithOAuth(
    AuthProvider provider, {
    String? email,
    String? idToken,
  }) async {
    if (provider == AuthProvider.email) {
      throw const AuthException('Use email and password to sign in.');
    }

    final remote = _remoteAuth;
    if (remote != null) {
      if (idToken == null || idToken.trim().isEmpty) {
        throw const AuthException(
          'OAuth sign-in requires a provider ID token in cloud mode.',
        );
      }
      final remoteSession = await remote.signInWithIdToken(
        provider: provider,
        idToken: idToken,
      );
      return _createSessionFromRemote(
        remoteSession,
        provider: provider,
        isNewAccount: false,
      );
    }

    _ensureRemoteAuthAvailable();
    final resolvedEmail = _resolveOAuthEmail(provider, email, idToken);
    _validateEmail(resolvedEmail);

    final users = List<UserAccount>.from(_storage.loadAuthUsers());
    var families = List<Family>.from(_storage.loadFamilies());
    for (final candidate in users) {
      if (candidate.email == resolvedEmail && candidate.provider == provider) {
        final family = _findFamilyFor(candidate, families: families);
        if (family != null) {
          return _createSession(
            user: candidate,
            family: family,
            issuedAt: _clock().toUtc(),
            isNewAccount: false,
          );
        }
      }
    }

    final now = _clock().toUtc();
    final userId = _uuid.v4();
    final familyId = _uuid.v4();
    final user = UserAccount(
      id: userId,
      email: resolvedEmail,
      provider: provider,
      familyId: familyId,
      createdAt: now,
    );
    final family = Family(
      id: familyId,
      ownerUserId: userId,
      name: _familyNameFor(resolvedEmail),
      createdAt: now,
    );
    users.add(user);
    families.add(family);
    await _storage.saveAuthUsers(users);
    await _storage.saveFamilies(families);
    await _addOwnerMembership(user, family, now);
    await _storage.markPlaceholderFamily(familyId);

    return _createSession(
      user: user,
      family: family,
      issuedAt: now,
      isNewAccount: true,
    );
  }

  Future<void> _addOwnerMembership(
    UserAccount user,
    Family family,
    DateTime joinedAt, {
    bool forcePersist = false,
  }) async {
    final members = List<FamilyMember>.from(_storage.loadFamilyMembers());
    final alreadyExists = members.any(
      (member) => member.familyId == family.id && member.userId == user.id,
    );
    if (alreadyExists && !forcePersist) {
      return;
    }
    if (!alreadyExists) {
      members.add(
        FamilyMember(
          familyId: family.id,
          userId: user.id,
          role: FamilyRole.owner,
          joinedAt: joinedAt,
        ),
      );
    }
    await _storage.saveFamilyMembers(members);
  }

  /// Restores a persisted session when its JWT is still valid.
  AuthSession? loadStoredSession() {
    final remote = _remoteAuth;
    if (remote != null) {
      final remoteSession = remote.currentSession;
      if (remoteSession == null) {
        return null;
      }
      final user = _findUserById(remoteSession.userId);
      if (user == null) {
        return null;
      }
      final family = _findFamilyFor(user);
      if (family == null) {
        return null;
      }
      return AuthSession(
        user: user,
        family: family,
        token: remoteSession.accessToken,
        expiresAt: remoteSession.expiresAt,
        isNewAccount: false,
        uploadedLocalData: false,
      );
    }

    final token = _storage.loadAuthToken();
    final userId = _storage.loadCurrentUserId();
    if (token == null || userId == null) {
      return null;
    }
    final payload = _jwtService.verifyToken(token, now: _clock());
    if (payload == null || payload['sub'] != userId) {
      return null;
    }
    final user = _findUserById(userId);
    if (user == null) {
      return null;
    }
    final family = _findFamilyFor(user);
    if (family == null) {
      return null;
    }
    final expiresAt =
        _jwtService.expiresAtOf(token) ??
        _clock().toUtc().add(JwtService.tokenLifetime);
    return AuthSession(
      user: user,
      family: family,
      token: token,
      expiresAt: expiresAt,
      isNewAccount: false,
      uploadedLocalData: false,
    );
  }

  /// Clears the persisted auth token on sign-out.
  Future<void> clearSession() async {
    await _remoteAuth?.signOut();
    await _storage.saveAuthToken(null);
    await _storage.saveCurrentUserId(null);
  }

  /// Alias for [clearSession].
  Future<void> signOut() => clearSession();

  /// Currently stored JWT, if any.
  String? loadToken() => _storage.loadAuthToken();

  /// Currently signed-in session restored from storage, if still valid.
  AuthSession? get currentSession => loadStoredSession();

  /// Verifies a JWT with this service's clock and secret.
  Map<String, dynamic>? verifyToken(String token) =>
      _jwtService.verifyToken(token, now: _clock());

  void _ensureRemoteAuthAvailable() {
    if (_requireRemoteAuth) {
      throw const AuthException(
        'Cloud authentication is unavailable. Check your connection and try again.',
      );
    }
  }

  /// Alias for [signUp].
  Future<AuthSession> register(String email, String password) =>
      signUp(email, password);

  /// Alias for [signIn].
  Future<AuthSession> login(String email, String password) =>
      signIn(email, password);

  Future<AuthSession> _createSession({
    required UserAccount user,
    required Family family,
    required DateTime issuedAt,
    required bool isNewAccount,
  }) async {
    final token = _jwtService.issueToken(
      userId: user.id,
      email: user.email,
      familyId: family.id,
      issuedAt: issuedAt,
    );
    final expiresAt =
        _jwtService.expiresAtOf(token) ??
        issuedAt.add(JwtService.tokenLifetime);
    await _storage.saveAuthToken(token);
    await _storage.saveCurrentUserId(user.id);

    final uploadedLocalData = await _uploadLocalDataOnAuth(family.id);

    return AuthSession(
      user: user,
      family: family,
      token: token,
      expiresAt: expiresAt,
      isNewAccount: isNewAccount,
      uploadedLocalData: uploadedLocalData,
    );
  }

  Future<bool> _uploadLocalDataOnAuth(String familyId) async {
    if (_storage.isPowerSyncSourceOfTruth) {
      // PowerSync owns the durable local rows and uploads them through its
      // mutation queue after authentication; legacy snapshot uploads are not
      // needed in the app's production storage mode.
      return false;
    }
    final existing = _storage.loadCloudSnapshot(familyId);
    if (existing != null) {
      // Returning users and members should pull the authoritative family data
      // rather than overwrite it with device-local state.
      final payload = Map<String, dynamic>.from(existing);
      if (payload.containsKey('profiles') ||
          payload.containsKey('xMarkHistory')) {
        await _storage.applyCloudSnapshotToLocal(payload);
      }
      return false;
    }
    final hasLocalData = _storage.hasLocalData();
    await _storage.saveCloudSnapshot(familyId, _storage.exportLocalData());
    return hasLocalData;
  }

  Future<AuthSession> _createSessionFromRemote(
    RemoteAuthSession remoteSession, {
    required AuthProvider provider,
    required bool isNewAccount,
  }) async {
    if (remoteSession.isAnonymous) {
      throw const AuthException(
        'Create or sign in to a parent account to use Mercy Chart.',
      );
    }
    final now = _clock().toUtc();
    final email = _normalizeEmail(remoteSession.email);
    final users = List<UserAccount>.from(_storage.loadAuthUsers());
    var families = List<Family>.from(_storage.loadFamilies());

    UserAccount? user;
    for (var i = 0; i < users.length; i++) {
      if (users[i].id == remoteSession.userId) {
        user = users[i];
        break;
      }
    }

    Family? family = user != null
        ? _findFamilyFor(user, families: families)
        : null;
    final remoteFamily = await _remoteOwnerFamily(
      remoteSession.userId,
      preferredFamilyId: family?.id ?? user?.familyId,
    );
    if (remoteFamily != null &&
        (family == null || family.ownerUserId == remoteSession.userId)) {
      final adoptedUser = await _adoptRemoteOwnerFamily(
        remoteFamily,
        user: user,
      );
      if (user != null && adoptedUser == null) {
        throw const AuthException(
          'Unable to update the local account family mapping.',
        );
      }
      user = adoptedUser;
      if (user != null) {
        final userIndex = users.indexWhere(
          (existing) => existing.id == user!.id,
        );
        if (userIndex >= 0) {
          users[userIndex] = user;
        }
      }
      families = List<Family>.from(_storage.loadFamilies());
      family = remoteFamily;
    }
    var createdAccount = isNewAccount;
    if (user == null || family == null) {
      createdAccount = true;
      final familyId = family?.id ?? _uuid.v4();
      family ??= Family(
        id: familyId,
        ownerUserId: remoteSession.userId,
        name: _familyNameFor(email),
        createdAt: now,
      );
      if (!families.any((existing) => existing.id == family!.id)) {
        families.add(family);
        await _storage.saveFamilies(families);
      }
      user = UserAccount(
        id: remoteSession.userId,
        email: email,
        provider: provider,
        familyId: family.id,
        createdAt: now,
      );
      // Persist owner membership BEFORE auth users so PowerSync mirrors
      // families -> family_members ahead of migrating offline children rows.
      await _addOwnerMembership(user, family, now);
      users.removeWhere((existing) => existing.id == remoteSession.userId);
      users.add(user);
      await _storage.saveAuthUsers(users);
      if (remoteFamily == null) {
        await _storage.markPlaceholderFamily(family.id);
      } else {
        await _storage.unmarkPlaceholderFamily(family.id);
      }
    } else if (family.ownerUserId == remoteSession.userId) {
      await _addOwnerMembership(user, family, now, forcePersist: true);
    }

    await _storage.saveAuthToken(remoteSession.accessToken);
    await _storage.saveCurrentUserId(user.id);
    final uploadedLocalData = await _uploadLocalDataOnAuth(family.id);

    return AuthSession(
      user: user,
      family: family,
      token: remoteSession.accessToken,
      expiresAt: remoteSession.expiresAt,
      isNewAccount: createdAccount,
      uploadedLocalData: uploadedLocalData,
    );
  }

  Future<Family?> _remoteOwnerFamily(
    String userId, {
    String? preferredFamilyId,
  }) async {
    final remote = _remoteAuth;
    if (remote == null) {
      return null;
    }

    final ownedFamilies = await remote.getOwnedFamilies(userId);
    if (ownedFamilies.any((family) => family.ownerUserId != userId)) {
      throw const AuthException(
        'Supabase returned a family with a different owner.',
      );
    }
    if (ownedFamilies.length <= 1) {
      return ownedFamilies.isEmpty ? null : ownedFamilies.single;
    }

    for (final family in ownedFamilies) {
      if (family.id == preferredFamilyId) {
        return family;
      }
    }
    throw const AuthException(
      'This account owns multiple Supabase families and needs manual selection.',
    );
  }

  Future<UserAccount?> _adoptRemoteOwnerFamily(
    Family remoteFamily, {
    required UserAccount? user,
  }) async {
    final ownerId = remoteFamily.ownerUserId;
    if (user != null && user.id != ownerId) {
      throw const AuthException(
        'Cannot reconcile a family owned by a different account.',
      );
    }

    final localFamilies = _storage.loadFamilies();
    final oldFamilyIds = localFamilies
        .where(
          (family) =>
              family.ownerUserId == ownerId && family.id != remoteFamily.id,
        )
        .map((family) => family.id)
        .toSet();
    if (user != null && user.familyId != remoteFamily.id) {
      final accountFamily = localFamilies
          .where((family) => family.id == user.familyId)
          .firstOrNull;
      if (accountFamily?.ownerUserId == ownerId) {
        oldFamilyIds.add(user.familyId);
      }
    }

    final families =
        localFamilies
            .where(
              (family) =>
                  !oldFamilyIds.contains(family.id) &&
                  family.id != remoteFamily.id,
            )
            .toList()
          ..add(remoteFamily);
    await _storage.saveFamilies(families);

    final membersByKey = <String, FamilyMember>{};
    for (final member in _storage.loadFamilyMembers()) {
      final remapped = oldFamilyIds.contains(member.familyId)
          ? member.copyWith(familyId: remoteFamily.id)
          : member;
      final key = '${remapped.familyId}|${remapped.userId}';
      final existing = membersByKey[key];
      if (existing == null || (remapped.isOwner && !existing.isOwner)) {
        membersByKey[key] = remapped;
      }
    }
    await _storage.saveFamilyMembers(membersByKey.values.toList());

    final invites = _storage
        .loadFamilyInvites()
        .map(
          (invite) => oldFamilyIds.contains(invite.familyId)
              ? invite.copyWith(familyId: remoteFamily.id)
              : invite,
        )
        .toList(growable: false);
    await _storage.saveFamilyInvites(invites);

    final pendingChanges = _storage
        .loadPendingFamilyChanges()
        .map((change) {
          final familyId = change['familyId'];
          return familyId is String && oldFamilyIds.contains(familyId)
              ? {...change, 'familyId': remoteFamily.id}
              : change;
        })
        .toList(growable: false);
    await _storage.savePendingFamilyChanges(pendingChanges);

    final placeholderIds = Set<String>.from(_storage.loadPlaceholderFamilyIds())
      ..removeAll(oldFamilyIds);
    placeholderIds.remove(remoteFamily.id);
    await _storage.savePlaceholderFamilyIds(placeholderIds);

    if (user == null || user.familyId == remoteFamily.id) {
      return user;
    }

    final updatedUser = user.copyWith(familyId: remoteFamily.id);
    final users = _storage
        .loadAuthUsers()
        .map((candidate) => candidate.id == user.id ? updatedUser : candidate)
        .toList(growable: false);
    await _storage.saveAuthUsers(users);
    return updatedUser;
  }

  UserAccount? _findUserById(String userId) {
    for (final candidate in _storage.loadAuthUsers()) {
      if (candidate.id == userId) {
        return candidate;
      }
    }
    return null;
  }

  Family? _findFamilyFor(UserAccount user, {List<Family>? families}) {
    final source = families ?? _storage.loadFamilies();
    for (final family in source) {
      if (family.id == user.familyId || family.ownerUserId == user.id) {
        return family;
      }
    }
    return null;
  }

  static String _normalizeEmail(String email) => email.trim().toLowerCase();

  static void _validateEmail(String email) {
    if (!_emailPattern.hasMatch(email)) {
      throw const AuthException('Enter a valid email address.');
    }
  }

  static void _validatePassword(String password) {
    if (password.length < _minPasswordLength) {
      throw const AuthException(
        'Password must be at least $_minPasswordLength characters.',
      );
    }
  }

  static String _familyNameFor(String email) {
    final localPart = email.split('@').first;
    final display = localPart.isEmpty
        ? 'My Family'
        : '${localPart[0].toUpperCase()}${localPart.substring(1)}\'s Family';
    return display;
  }

  static String _resolveOAuthEmail(
    AuthProvider provider,
    String? email,
    String? idToken,
  ) {
    if (email != null && email.trim().isNotEmpty) {
      return _normalizeEmail(email);
    }
    if (idToken != null && idToken.trim().isNotEmpty) {
      final parts = idToken.split('.');
      if (parts.length == 3) {
        try {
          final decoded = jsonDecode(
            utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
          );
          if (decoded is Map<String, dynamic>) {
            final tokenEmail = decoded['email'];
            if (tokenEmail is String && tokenEmail.trim().isNotEmpty) {
              return _normalizeEmail(tokenEmail);
            }
          }
        } on Object {
          // Fall through to provider default email.
        }
      }
    }
    return '${provider.name}.parent@mercychart.local';
  }

  static String _generateSaltHex() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _hashPassword(String password, String salt) {
    final digest = sha256.convert(utf8.encode('$salt:$password')).toString();
    return '$salt:$digest';
  }

  static bool _verifyPassword(String password, String? storedHash) {
    if (storedHash == null || storedHash.isEmpty) {
      return false;
    }
    final separator = storedHash.indexOf(':');
    if (separator <= 0) {
      return false;
    }
    final salt = storedHash.substring(0, separator);
    final expected = storedHash.substring(separator + 1);
    final actual = _hashPassword(password, salt).substring(separator + 1);
    if (actual.length != expected.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }
}

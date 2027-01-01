import 'package:flutter_test/flutter_test.dart';
import 'package:mercy_chart/data/powersync/powersync_service.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/presets.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

final RegExp _uuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

class _FakeRemoteAuth implements RemoteAuthGateway {
  RemoteAuthSession? activeSession;
  List<Family> ownedFamilies = [];
  bool signOutCalled = false;
  bool anonymousSession = false;

  @override
  RemoteAuthSession? get currentSession => activeSession;

  @override
  Future<RemoteAuthSession> signUp({
    required String email,
    required String password,
  }) async {
    activeSession = RemoteAuthSession(
      userId: '11111111-1111-4111-8111-111111111111',
      email: email,
      accessToken: 'sb-signup-token',
      expiresAt: DateTime.utc(2027, 1, 1),
      isAnonymous: anonymousSession,
    );
    return activeSession!;
  }

  @override
  Future<RemoteAuthSession> signInWithPassword({
    required String email,
    required String password,
  }) async {
    activeSession = RemoteAuthSession(
      userId: '11111111-1111-4111-8111-111111111111',
      email: email,
      accessToken: 'sb-signin-token',
      expiresAt: DateTime.utc(2027, 1, 2),
    );
    return activeSession!;
  }

  @override
  Future<RemoteAuthSession> signInWithIdToken({
    required AuthProvider provider,
    required String idToken,
  }) async {
    activeSession = RemoteAuthSession(
      userId: '22222222-2222-4222-8222-222222222222',
      email: '${provider.name}@example.com',
      accessToken: 'sb-oauth-token',
      expiresAt: DateTime.utc(2027, 1, 3),
    );
    return activeSession!;
  }

  @override
  Future<List<Family>> getOwnedFamilies(String userId) async => ownedFamilies;

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    activeSession = null;
  }
}

void main() {
  group('Postgres UUID compatibility', () {
    test('seed and legacy fallback IDs are valid RFC-4122 UUIDs', () {
      expect(_uuidPattern.hasMatch(localOfflineFamilyId), isTrue);
      expect(_uuidPattern.hasMatch(ChildProfile.defaultPrize.id), isTrue);
      for (final preset in MercyPresets.quickPrizeIdeas) {
        expect(
          _uuidPattern.hasMatch(preset.id),
          isTrue,
          reason: '${preset.name} id (${preset.id}) must be a valid UUID',
        );
      }
      final migrated = PrizeConfig.fromJson(const {
        'name': 'Legacy Ice Cream',
        'emoji': '🍦',
        'category': 'treat',
        'colorValue': 0xFFE09132,
        'period': 'daily',
      });
      expect(_uuidPattern.hasMatch(migrated.id), isTrue);
    });
  });

  group('AuthService Supabase Auth delegation', () {
    test(
      'delegates signUp, signIn, restore, and signOut to remote auth',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final remote = _FakeRemoteAuth();
        final auth = AuthService(
          storageService: storage,
          clock: () => DateTime.utc(2026, 12, 28, 12),
          remoteAuth: remote,
        );

        expect(auth.isRemoteAuthEnabled, isTrue);
        expect(auth.loadStoredSession(), isNull);

        final signedUp = await auth.signUp('parent@example.com', 'password123');
        expect(signedUp.user.id, '11111111-1111-4111-8111-111111111111');
        expect(signedUp.token, 'sb-signup-token');
        expect(signedUp.family.ownerUserId, signedUp.user.id);

        final restored = auth.loadStoredSession();
        expect(restored?.user.id, signedUp.user.id);
        expect(restored?.token, 'sb-signup-token');

        final signedIn = await auth.signIn('parent@example.com', 'password123');
        expect(signedIn.user.id, signedUp.user.id);
        expect(signedIn.family.id, signedUp.family.id);
        expect(signedIn.token, 'sb-signin-token');

        await auth.signOut();
        expect(remote.signOutCalled, isTrue);
        expect(auth.loadStoredSession(), isNull);
      },
    );

    test('rejects anonymous remote sessions', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final remote = _FakeRemoteAuth()..anonymousSession = true;
      final auth = AuthService(storageService: storage, remoteAuth: remote);

      await expectLater(
        auth.signUp('parent@example.com', 'password123'),
        throwsA(
          isA<AuthException>().having(
            (error) => error.message,
            'message',
            contains('parent account'),
          ),
        ),
      );
      expect(storage.loadAuthUsers(), isEmpty);
      expect(storage.loadFamilies(), isEmpty);
    });

    test(
      'restores a missing owner membership on a returning sign-in',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final remote = _FakeRemoteAuth();
        final auth = AuthService(
          storageService: storage,
          clock: () => DateTime.utc(2026, 12, 28, 12),
          remoteAuth: remote,
        );

        final firstSession = await auth.signUp(
          'parent@example.com',
          'password123',
        );
        await storage.saveFamilyMembers([]);

        final returnedSession = await auth.signIn(
          'parent@example.com',
          'password123',
        );

        expect(returnedSession.family.id, firstSession.family.id);
        final members = storage.loadFamilyMembers();
        expect(members, hasLength(1));
        expect(members.single.familyId, firstSession.family.id);
        expect(members.single.userId, firstSession.user.id);
        expect(members.single.isOwner, isTrue);
      },
    );

    test('adopts the Supabase owner family ID when local IDs differ', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final remote = _FakeRemoteAuth();
      final auth = AuthService(
        storageService: storage,
        clock: () => DateTime.utc(2026, 12, 28, 12),
        remoteAuth: remote,
      );

      final localSession = await auth.signUp(
        'parent@example.com',
        'password123',
      );
      final remoteFamily = Family(
        id: '33333333-3333-4333-8333-333333333333',
        ownerUserId: localSession.user.id,
        name: 'Cloud Family',
        createdAt: DateTime.utc(2026, 12, 28),
      );
      remote.ownedFamilies = [remoteFamily];

      final returnedSession = await auth.signIn(
        'parent@example.com',
        'password123',
      );

      expect(returnedSession.family.id, remoteFamily.id);
      expect(returnedSession.user.familyId, remoteFamily.id);
      expect(
        storage.loadFamilies().where((family) => family.id == remoteFamily.id),
        hasLength(1),
      );
      expect(
        storage.loadFamilies().any(
          (family) => family.id == localSession.family.id,
        ),
        isFalse,
      );
      expect(storage.loadFamilyMembers(), hasLength(1));
      expect(storage.loadFamilyMembers().single.familyId, remoteFamily.id);
      expect(
        storage.loadPlaceholderFamilyIds(),
        isNot(contains(remoteFamily.id)),
      );
    });

    test(
      'reconciles a restored session to the Supabase owner family ID',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final remote = _FakeRemoteAuth();
        final auth = AuthService(
          storageService: storage,
          clock: () => DateTime.utc(2026, 12, 28, 12),
          remoteAuth: remote,
        );

        final localSession = await auth.signUp(
          'parent@example.com',
          'password123',
        );
        final remoteFamily = Family(
          id: '44444444-4444-4444-8444-444444444444',
          ownerUserId: localSession.user.id,
          name: 'Cloud Family',
          createdAt: DateTime.utc(2026, 12, 28),
        );
        remote.ownedFamilies = [remoteFamily];

        final restoredSession = await auth.ensureOwnerMembership(localSession);

        expect(restoredSession.family.id, remoteFamily.id);
        expect(restoredSession.user.familyId, remoteFamily.id);
        expect(storage.loadFamilyMembers().single.familyId, remoteFamily.id);
        expect(storage.loadAuthUsers().single.familyId, remoteFamily.id);
      },
    );
  });
}

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _decodeJwtPayload(String token) {
  final parts = token.split('.');
  expect(parts, hasLength(3));
  final normalized = base64Url.normalize(parts[1]);
  return jsonDecode(utf8.decode(base64Url.decode(normalized)))
      as Map<String, dynamic>;
}

void main() {
  final now = DateTime.utc(2026, 12, 27, 12);

  group('MC-031 Parent account authentication', () {
    test('signUp creates user, owned family, and hashes password', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final auth = AuthService(storageService: storage, clock: () => now);

      final session = await auth.signUp('Parent@Example.com', 'password123');

      expect(session.user.email, 'parent@example.com');
      expect(session.family.ownerUserId, session.user.id);
      expect(session.family.ownerId, session.user.id);
      expect(session.user.familyId, session.family.id);
      expect(session.isNewAccount, isTrue);

      final users = storage.loadAuthUsers();
      final families = storage.loadFamilies();
      expect(users, hasLength(1));
      expect(families, hasLength(1));
      expect(users.single.passwordHash, isNotNull);
      expect(users.single.passwordHash, isNot(contains('password123')));
      expect(users.single.passwordHash!.split(':').last, hasLength(64));
      expect(families.single, session.family);

      expect(
        () => auth.signUp('parent@example.com', 'password123'),
        throwsA(isA<AuthException>()),
      );
    });

    test('cloud mode does not silently create a local-only account', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final auth = AuthService(
        storageService: storage,
        clock: () => now,
        requireRemoteAuth: true,
      );

      await expectLater(
        auth.signUp('parent@example.com', 'password123'),
        throwsA(
          isA<AuthException>().having(
            (error) => error.message,
            'message',
            contains('Cloud authentication is unavailable'),
          ),
        ),
      );

      expect(storage.loadAuthUsers(), isEmpty);
      expect(storage.loadFamilies(), isEmpty);
    });

    test(
      'signIn returns JWT valid for 30 days and rejects wrong password',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        var clock = now;
        final auth = AuthService(storageService: storage, clock: () => clock);
        await auth.signUp('parent@example.com', 'password123');

        clock = now.add(const Duration(days: 2));
        final session = await auth.signIn('parent@example.com', 'password123');
        expect(session.isNewAccount, isFalse);
        expect(session.token.split('.'), hasLength(3));

        final payload = _decodeJwtPayload(session.token);
        expect(payload['sub'], session.user.id);
        expect(payload['email'], 'parent@example.com');
        expect(payload['familyId'], session.family.id);
        expect(payload['exp'] - payload['iat'], 30 * 24 * 60 * 60);
        expect(
          auth.jwtService.verifyToken(session.token, now: clock),
          isNotNull,
        );
        expect(
          auth.jwtService.verifyToken(
            session.token,
            now: clock.add(const Duration(days: 31)),
          ),
          isNull,
        );
        expect(session.expiresAt, DateTime.utc(2027, 1, 28, 12));

        expect(
          () => auth.signIn('parent@example.com', 'wrong-password'),
          throwsA(isA<AuthException>()),
        );
      },
    );

    test('Google and Apple OAuth create family on first login only', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final auth = AuthService(storageService: storage, clock: () => now);

      for (final provider in [AuthProvider.google, AuthProvider.apple]) {
        final email = '${provider.name}.parent@example.com';
        final first = provider == AuthProvider.google
            ? await auth.signInWithGoogle(email: email)
            : await auth.signInWithApple(email: email);
        expect(first.isNewAccount, isTrue);
        expect(first.user.provider, provider);
        expect(first.family.ownerUserId, first.user.id);

        final second = provider == AuthProvider.google
            ? await auth.signInWithGoogle(email: email)
            : await auth.signInWithApple(email: email);
        expect(second.isNewAccount, isFalse);
        expect(second.user.id, first.user.id);
        expect(second.family.id, first.family.id);
      }

      expect(storage.loadAuthUsers(), hasLength(2));
      expect(storage.loadFamilies(), hasLength(2));
    });

    test(
      'uploads existing offline local data on first successful auth',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final lastResetAt = now;
        final localProfile = ChildProfile(
          id: 'child-1',
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: const [
            PrizeConfig(
              id: 'p1',
              name: 'Ice cream treat',
              emoji: '🍦',
              category: PrizeCategory.treat,
              colorValue: 0xFFE09132,
            ),
          ],
          resetFrequency: ResetFrequency.daily,
          lastResetAt: lastResetAt,
        );
        await storage.saveProfiles([localProfile]);
        await storage.saveActiveChildId('child-1');

        final auth = AuthService(storageService: storage, clock: () => now);
        final session = await auth.signUp('parent@example.com', 'password123');
        expect(session.uploadedLocalData, isTrue);

        final cloud = storage.loadCloudSnapshot(session.family.id);
        expect(cloud, isNotNull);
        final profiles = cloud!['profiles'] as List<dynamic>;
        expect(profiles, hasLength(1));
        expect((profiles.single as Map<String, dynamic>)['name'], 'Maya');
        expect(cloud['activeChildId'], 'child-1');
      },
    );

    testWidgets('sign-up lands on chart and stays there after refresh', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
          child: const MercyChartApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Parent Account'), findsOneWidget);
      expect(find.text('Use offline mode'), findsNothing);
      expect(find.text('Place X'), findsNothing);

      await tester.enterText(
        find.byKey(const ValueKey('auth_email_field')),
        'parent@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('auth_password_field')),
        'password123',
      );
      await tester.enterText(
        find.byKey(const ValueKey('auth_confirm_password_field')),
        'password123',
      );
      await tester.tap(find.text('Create Account'));
      await tester.pumpAndSettle();

      expect(find.text('Welcome to Mercy Chart'), findsOneWidget);
      expect(find.text('New Mercy Chart'), findsNothing);
      expect(find.byTooltip('Add child profile'), findsOneWidget);
      expect(storage.loadAuthUsers(), hasLength(1));
      expect(storage.loadFamilies(), hasLength(1));
      expect(storage.loadAuthToken(), isNotNull);
      expect(storage.loadCurrentUserId(), storage.loadAuthUsers().single.id);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
          child: const MercyChartApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome to Mercy Chart'), findsOneWidget);
      expect(find.text('New Mercy Chart'), findsNothing);
      expect(find.byTooltip('Add child profile'), findsOneWidget);
    });
  });
}

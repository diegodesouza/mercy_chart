import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:mercy_chart/domain/services/family_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:mercy_chart/ui/features/settings/views/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<StorageService> _memoryStorage() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return StorageService(prefs);
}

ChildProfile _maya() {
  return ChildProfile(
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
    lastResetAt: DateTime.utc(2026, 12, 27),
  );
}

void main() {
  final now = DateTime.utc(2026, 12, 27, 12);

  group('MC-032 family entity and membership', () {
    test('signUp creates owner membership with full permissions', () async {
      final storage = await _memoryStorage();
      final auth = AuthService(storageService: storage, clock: () => now);
      final session = await auth.signUp('owner@example.com', 'password123');
      final families = FamilyService(storageService: storage, clock: () => now);

      final members = families.membersOf(session.family.id);
      expect(members, hasLength(1));
      final owner = members.single;
      expect(owner.role, FamilyRole.owner);
      expect(owner.userId, session.user.id);
      expect(owner.canInviteMembers, isTrue);
      expect(owner.canRemoveMembers, isTrue);
      expect(owner.canManageChildren, isTrue);
      expect(owner.canPlaceX, isTrue);
      expect(owner.canResetX, isTrue);
      expect(owner.canEditPrizes, isTrue);
      expect(session.family.ownerId, session.user.id);
    });

    test('member permissions allow charts but not inviting/removing', () async {
      final joinedAt = DateTime.utc(2026, 1, 1);
      final owner = FamilyMember(
        familyId: 'f1',
        userId: 'u1',
        role: FamilyRole.owner,
        joinedAt: joinedAt,
      );
      final member = FamilyMember(
        familyId: 'f1',
        userId: 'u2',
        role: FamilyRole.member,
        joinedAt: joinedAt,
      );

      expect(owner.canManageChildren, isTrue);
      expect(member.canManageChildren, isTrue);
      expect(member.canPlaceX, isTrue);
      expect(member.canResetX, isTrue);
      expect(member.canEditPrizes, isTrue);
      expect(member.canInviteMembers, isFalse);
      expect(member.canRemoveMembers, isFalse);
      expect(member.hasFullPermissions, isFalse);
      expect(member.hasOperationalPermissions, isTrue);
    });
  });

  group('MC-033/034 invites and acceptance', () {
    test(
      'createInvite generates 8-char code, 7-day expiry, one active',
      () async {
        final storage = await _memoryStorage();
        var clock = now;
        final auth = AuthService(storageService: storage, clock: () => clock);
        final families = FamilyService(
          storageService: storage,
          clock: () => clock,
        );
        final owner = await auth.signUp('owner@example.com', 'password123');

        final first = await families.createInvite(owner.family.id);
        expect(first.code, hasLength(8));
        expect(first.code, matches(RegExp(r'^[A-Z0-9]{8}$')));
        expect(first.deepLink, 'mercychart://invite/${first.code}');
        expect(first.expiresAt, now.add(const Duration(days: 7)));
        expect(families.activeInvite(owner.family.id)?.code, first.code);

        clock = now.add(const Duration(hours: 1));
        final second = await families.createInvite(
          owner.family.id,
          userId: owner.user.id,
        );
        expect(second.code, isNot(first.code));
        expect(families.activeInvite(owner.family.id)?.code, second.code);

        final oldPreview = families.previewInvite(first.code);
        expect(oldPreview.isValid, isFalse);

        clock = now.add(const Duration(days: 8));
        final expired = families.previewInvite(second.code);
        expect(expired.isValid, isFalse);
        expect(expired.errorMessage, contains('expired'));
        expect(
          () => families.acceptInvite(second.code, owner.user.id),
          throwsA(isA<FamilyException>()),
        );
      },
    );

    test(
      'only owner can create invite; member accepts and syncs family data',
      () async {
        final storage = await _memoryStorage();
        final auth = AuthService(storageService: storage, clock: () => now);
        final families = FamilyService(
          storageService: storage,
          clock: () => now,
        );
        final owner = await auth.signUp('owner@example.com', 'password123');
        final spouse = await auth.signUp('spouse@example.com', 'password123');

        // Owner data exists locally and is pushed to the cloud.
        await storage.saveProfiles([_maya()]);
        await storage.saveActiveChildId('child-1');
        await families.pushCurrentLocalData(
          owner.family.id,
          owner.user.id,
          event: 'child_added',
        );

        final invite = await families.createInvite(
          owner.family.id,
          userId: owner.user.id,
        );

        // Spouse placeholder family exists from sign-up.
        expect(families.familyForUser(spouse.user.id), isNotNull);
        expect(
          () => families.createInvite(owner.family.id, userId: spouse.user.id),
          throwsA(isA<FamilyException>()),
        );

        final member = await families.acceptInvite(invite.code, spouse.user.id);
        expect(member.role, FamilyRole.member);
        expect(member.familyId, owner.family.id);
        expect(
          families.membersOf(owner.family.id).map((m) => m.userId),
          containsAll([owner.user.id, spouse.user.id]),
        );
        expect(families.familyForUser(spouse.user.id)?.id, owner.family.id);
        expect(families.findUser(spouse.user.id)?.familyId, owner.family.id);

        // Spouse's local device now has the family's children data.
        expect(storage.loadProfiles().single.name, 'Maya');
        expect(storage.loadActiveChildId(), 'child-1');

        // Invite is single-use.
        final used = families.previewInvite(invite.code);
        expect(used.isValid, isFalse);
        expect(used.errorMessage, contains('already been used'));
        await expectLater(
          families.acceptInvite(invite.code, spouse.user.id),
          throwsA(isA<FamilyException>()),
        );
      },
    );

    test('acceptInvite rejects a user already in another family with exact error', () async {
      final storage = await _memoryStorage();
      final auth = AuthService(storageService: storage, clock: () => now);
      final families = FamilyService(storageService: storage, clock: () => now);
      final ownerA = await auth.signUp('a@example.com', 'password123');
      await storage.saveProfiles([_maya()]);
      await families.pushCurrentLocalData(
        ownerA.family.id,
        ownerA.user.id,
        event: 'child_added',
      );
      final ownerB = await auth.signUp('b@example.com', 'password123');
      final inviteB = await families.createInvite(
        ownerB.family.id,
        userId: ownerB.user.id,
      );

      // Owner A already has an active family; attempting to join B is rejected.
      await expectLater(
        families.acceptInvite(inviteB.code, ownerA.user.id),
        throwsA(
          isA<FamilyException>().having(
            (error) => error.message,
            'message',
            "You're already in a family. Remove yourself first.",
          ),
        ),
      );
    });
  });

  group('MC-035 remove family member', () {
    test(
      'owner removes member, revokes access, preserves local data',
      () async {
        final storage = await _memoryStorage();
        final auth = AuthService(storageService: storage, clock: () => now);
        final families = FamilyService(
          storageService: storage,
          clock: () => now,
        );
        final owner = await auth.signUp('owner@example.com', 'password123');
        final spouse = await auth.signUp('spouse@example.com', 'password123');
        await storage.saveProfiles([_maya()]);
        await families.pushCurrentLocalData(owner.family.id, owner.user.id);
        final invite = await families.createInvite(
          owner.family.id,
          userId: owner.user.id,
        );
        await families.acceptInvite(invite.code, spouse.user.id);

        // Owner cannot remove themselves.
        await expectLater(
          families.removeMember(
            owner.family.id,
            owner.user.id,
            requesterId: owner.user.id,
          ),
          throwsA(isA<FamilyException>()),
        );
        // Member cannot remove anyone.
        await expectLater(
          families.removeMember(
            owner.family.id,
            owner.user.id,
            requesterId: spouse.user.id,
          ),
          throwsA(isA<FamilyException>()),
        );

        final remaining = await families.removeMember(
          owner.family.id,
          spouse.user.id,
          requesterId: owner.user.id,
        );
        expect(remaining.map((m) => m.userId), [owner.user.id]);
        expect(families.isMemberOf(owner.family.id, spouse.user.id), isFalse);
        expect(families.findUser(spouse.user.id)?.familyId, isEmpty);
        // Local data is not deleted.
        expect(storage.loadProfiles().single.name, 'Maya');

        // Revoked member can no longer push updates.
        await expectLater(
          families.pushCurrentLocalData(owner.family.id, spouse.user.id),
          throwsA(isA<FamilyException>()),
        );
      },
    );
  });

  group('MC-040 family data sync', () {
    test('last-write-wins by timestamp and offline queue flush', () async {
      final storage = await _memoryStorage();
      var clock = now;
      final auth = AuthService(storageService: storage, clock: () => clock);
      final families = FamilyService(
        storageService: storage,
        clock: () => clock,
      );
      final owner = await auth.signUp('owner@example.com', 'password123');
      final spouse = await auth.signUp('spouse@example.com', 'password123');
      final invite = await families.createInvite(
        owner.family.id,
        userId: owner.user.id,
      );
      await families.acceptInvite(invite.code, spouse.user.id);

      clock = now.add(const Duration(minutes: 5));
      final firstApplied = await families.pushFamilyData(
        owner.family.id,
        {...storage.exportLocalData(), 'activeChildId': 'first'},
        userId: owner.user.id,
        event: 'x_placed',
        updatedAt: now.add(const Duration(minutes: 5)),
      );
      expect(firstApplied, isTrue);

      // Older write from spouse is ignored (last-write-wins).
      final staleApplied = await families.pushFamilyData(
        owner.family.id,
        {...storage.exportLocalData(), 'activeChildId': 'stale'},
        userId: spouse.user.id,
        event: 'x_placed',
        updatedAt: now.add(const Duration(minutes: 1)),
      );
      expect(staleApplied, isFalse);
      expect(
        families.loadFamilySnapshot(owner.family.id)!['activeChildId'],
        'first',
      );

      // Offline change queues, then flushes on reconnect.
      families.setOffline(true);
      clock = now.add(const Duration(minutes: 10));
      final offlineApplied = await families.pushFamilyData(
        owner.family.id,
        {...storage.exportLocalData(), 'activeChildId': 'offline'},
        userId: spouse.user.id,
        event: 'x_placed',
        updatedAt: clock,
      );
      expect(offlineApplied, isFalse);
      expect(families.pendingChanges(), hasLength(1));

      final synced = await families.flushPendingChanges();
      expect(synced, 1);
      expect(families.pendingChanges(), isEmpty);
      expect(
        families.loadFamilySnapshot(owner.family.id)!['activeChildId'],
        'offline',
      );

      final snapshot = families.loadFamilySnapshot(owner.family.id)!;
      expect(snapshot['_meta']['lastEvent'], 'x_placed');
      expect(snapshot['_events'], isNotEmpty);
    });
  });

  group('MC-036/037/038 UI', () {
    testWidgets(
      'auth screen validates password and does not offer unauthenticated access',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1000, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final storage = await _memoryStorage();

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

        expect(find.text('Sign In'), findsOneWidget);
        expect(find.text('Sign Up'), findsOneWidget);
        expect(find.text('Welcome to Mercy Chart'), findsOneWidget);
        expect(
          find.text('A calm, positive way to encourage good choices.'),
          findsOneWidget,
        );
        expect(find.text('Continue with Google'), findsOneWidget);
        expect(find.text('Continue with Apple'), findsOneWidget);
        expect(find.text('Use offline mode'), findsNothing);

        await tester.enterText(
          find.byKey(const ValueKey('auth_email_field')),
          'parent@example.com',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_password_field')),
          'short',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_confirm_password_field')),
          'short',
        );
        await tester.tap(find.text('Create Account'));
        await tester.pumpAndSettle();
        expect(
          find.text('Password must be at least 8 characters'),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('auth_password_field')),
          'password123',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_confirm_password_field')),
          'password456',
        );
        await tester.tap(find.text('Create Account'));
        await tester.pumpAndSettle();
        expect(find.text('Passwords do not match'), findsOneWidget);

        expect(find.text('Welcome to Mercy Chart'), findsOneWidget);
        expect(storage.loadAuthUsers(), isEmpty);
      },
    );

    testWidgets('Settings Family section invites, shows pending, copy link', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final storage = await _memoryStorage();
      final auth = AuthService(storageService: storage, clock: () => now);
      await auth.signUp('owner@example.com', 'password123');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Your Family'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Your Family'), findsOneWidget);
      expect(
        find.text(
          'No one else has access yet. Invite your partner to share the charts.',
        ),
        findsOneWidget,
      );
      expect(find.text('Owner'), findsWidgets);

      final inviteButton = find.text('Invite Partner');
      await tester.ensureVisible(inviteButton);
      await tester.pumpAndSettle();
      await tester.tap(inviteButton);
      await tester.pumpAndSettle();

      expect(find.text('Share Invite'), findsOneWidget);
      expect(find.text('Copy Link'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('Messages'), findsOneWidget);
      expect(
        find.text(
          'This invite expires in 7 days. Only one active invite at a time.',
        ),
        findsOneWidget,
      );

      final code = find.byKey(const ValueKey('invite_share_code'));
      expect(code, findsOneWidget);
      final link = find.byKey(const ValueKey('invite_share_link'));
      expect(link, findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('share_copy_link_button')));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('Invite link copied.'), findsOneWidget);
      expect(find.text('Invite Partner'), findsNothing);
      expect(
        find.byKey(const ValueKey('pending_invite_message')),
        findsOneWidget,
      );
    });

    testWidgets('owner sees member list and removal confirmation dialog', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final storage = await _memoryStorage();
      final auth = AuthService(storageService: storage, clock: () => now);
      final families = FamilyService(storageService: storage, clock: () => now);
      final owner = await auth.signUp('owner@example.com', 'password123');
      final spouse = await auth.signUp('spouse@example.com', 'password123');
      final invite = await families.createInvite(
        owner.family.id,
        userId: owner.user.id,
      );
      await families.acceptInvite(invite.code, spouse.user.id);
      await auth.signIn('owner@example.com', 'password123');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Your Family'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Spouse'), findsOneWidget);
      expect(find.text('Owner'), findsWidgets);
      expect(find.text('Member'), findsOneWidget);
      expect(find.text('Invite Partner'), findsNothing);

      final removeKey = find.byKey(ValueKey('remove_member_${spouse.user.id}'));
      await tester.ensureVisible(removeKey);
      await tester.pumpAndSettle();
      await tester.tap(removeKey);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Remove Spouse from your family? They will lose access to all children and charts.',
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_remove_member_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Spouse removed from family'), findsOneWidget);
      expect(removeKey, findsNothing);
      expect(
        FamilyService(storageService: storage).membersOf(owner.family.id),
        hasLength(1),
      );
    });

    testWidgets('deep link prefills code, spouse joins with confetti success', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final storage = await _memoryStorage();
      final auth = AuthService(storageService: storage, clock: () => now);
      final families = FamilyService(storageService: storage, clock: () => now);
      final owner = await auth.signUp('owner@example.com', 'password123');
      await storage.saveProfiles([_maya()]);
      final invite = await families.createInvite(
        owner.family.id,
        userId: owner.user.id,
      );
      final spouse = await auth.signUp('spouse@example.com', 'password123');
      expect(spouse.user.email, 'spouse@example.com');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
          child: MercyChartApp(initialLink: invite.deepLink),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Join Family'), findsOneWidget);
      final codeField = tester.widget<TextField>(
        find.byKey(const ValueKey('invite_code_field')),
      );
      expect(codeField.controller!.text, invite.code);
      expect(find.text('Join ${owner.family.name}'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('invite_join_button')));
      await tester.pumpAndSettle();

      expect(find.text("You've joined ${owner.family.name}!"), findsOneWidget);
      expect(find.byKey(const ValueKey('invite_confetti')), findsOneWidget);

      await tester.tap(find.text('Go to Chart'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome to Mercy Chart'), findsOneWidget);
    });
  });
}

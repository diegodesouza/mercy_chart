import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:mercy_chart/domain/services/chart_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const service = ChartService();
  final now = DateTime(2026, 12, 27, 17, 15);

  const dailyPrize = PrizeConfig(
    id: 'daily_1',
    name: 'Ice cream treat',
    emoji: '🍦',
    category: PrizeCategory.treat,
    colorValue: 0xFFE09132,
    period: PrizePeriod.daily,
    isActive: true,
  );
  const weeklyPrize = PrizeConfig(
    id: 'weekly_1',
    name: 'Family movie night',
    emoji: '🎬',
    category: PrizeCategory.outing,
    colorValue: 0xFF7A68A6,
    period: PrizePeriod.weekly,
    isActive: true,
  );
  const pausedWeeklyPrize = PrizeConfig(
    id: 'weekly_2',
    name: 'Zoo trip',
    emoji: '🦁',
    category: PrizeCategory.outing,
    colorValue: 0xFF5C8D5E,
    period: PrizePeriod.weekly,
    isActive: false,
  );

  group('MC-015 Multiple prizes per child', () {
    test('ChildProfile holds List<PrizeConfig> with period and simultaneous active prizes', () {
      final profile = ChildProfile(
        id: 'c1',
        name: 'Maya',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: const [dailyPrize, weeklyPrize, pausedWeeklyPrize],
        resetFrequency: ResetFrequency.daily,
        lastResetAt: now,
      );

      expect(profile.prizes, hasLength(3));
      expect(profile.activePrizes, hasLength(2));
      expect(
        profile.activePrizes.map((p) => p.period),
        containsAll([PrizePeriod.daily, PrizePeriod.weekly]),
      );

      final decoded = ChildProfile.fromJson(profile.toJson());
      expect(decoded, equals(profile));
    });

    test('migrates legacy single-prize JSON cleanly to prizes list', () {
      final legacyJson = {
        'id': 'legacy-1',
        'name': 'Noah',
        'avatarEmoji': '🐻',
        'avatarColorValue': 0xFF2D7D6F,
        'prize': {
          'name': 'Extra story time',
          'emoji': '📚',
          'category': 'activity',
          'colorValue': 0xFF3D7EA6,
        },
        'currentXCount': 1,
        'resetFrequency': 'weekly',
        'lastResetAt': now.toIso8601String(),
      };

      final profile = ChildProfile.fromJson(legacyJson);
      expect(profile.prizes, hasLength(1));
      expect(profile.prizes.single.name, 'Extra story time');
      expect(profile.prizes.single.period, PrizePeriod.daily);
      expect(profile.prizes.single.isActive, isTrue);
    });

    test('ChartService selects active prize based on current period', () {
      final profile = ChildProfile(
        id: 'c1',
        name: 'Maya',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: const [dailyPrize, weeklyPrize, pausedWeeklyPrize],
        resetFrequency: ResetFrequency.daily,
        lastResetAt: now,
      );

      expect(service.selectActivePrize(profile), dailyPrize);
      expect(
        service.selectActivePrize(profile, period: PrizePeriod.weekly),
        weeklyPrize,
      );
      expect(service.activePeriods(profile), {
        PrizePeriod.daily,
        PrizePeriod.weekly,
      });
      expect(service.otherActivePrizes(profile, dailyPrize), [weeklyPrize]);

      // Falls back to active prize from another period when requested period has none.
      final weeklyOnly = profile.copyWith(prizes: const [weeklyPrize]);
      expect(
        service.selectActivePrize(weeklyOnly, period: PrizePeriod.daily),
        weeklyPrize,
      );
    });

    test('controller persists adding, toggling, and removing prizes', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);

      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          clockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(chartControllerProvider.notifier);
      final child = await controller.addChild(
        name: 'Leo',
        avatarEmoji: '🦁',
        avatarColorValue: 0xFF3D7EA6,
        prizes: const [dailyPrize],
        resetFrequency: ResetFrequency.daily,
      );

      await controller.addPrize(child.id, weeklyPrize);
      final withTwo = container.read(chartControllerProvider).activeChild!;
      expect(withTwo.activePrizes, hasLength(2));

      await controller.togglePrizeActive(child.id, weeklyPrize.id);
      final paused = container.read(chartControllerProvider).activeChild!;
      expect(paused.activePrizes, hasLength(1));

      await controller.togglePrizeActive(child.id, weeklyPrize.id);
      final reactivated = container.read(chartControllerProvider).activeChild!;
      expect(reactivated.activePrizes, hasLength(2));

      await controller.removePrize(child.id, weeklyPrize.id);
      final afterRemove = container.read(chartControllerProvider).activeChild!;
      expect(afterRemove.prizes, hasLength(1));
      expect(storage.loadProfiles().single.prizes, hasLength(1));
    });

    testWidgets('ChartScreen switches between active Daily and Weekly prizes', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await AuthService(storageService: storage)
          .signUp('parent@example.com', 'password123');
      final child = ChildProfile(
        id: 'sample-child',
        name: 'Maya',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: const [dailyPrize, weeklyPrize, pausedWeeklyPrize],
        resetFrequency: ResetFrequency.daily,
        lastResetAt: now,
      );
      await storage.saveProfiles([child]);
      await storage.saveActiveChildId(child.id);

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

      expect(find.text('Ice cream treat'), findsOneWidget);
      expect(find.text('Daily prize'), findsOneWidget);
      expect(find.text('Weekly prize'), findsOneWidget);
      expect(
        find.text('Also active: 🎬 Family movie night (Weekly)'),
        findsOneWidget,
      );

      await tester.tap(find.text('Weekly prize'));
      await tester.pumpAndSettle();

      expect(find.text('Family movie night'), findsOneWidget);
      expect(
        find.text('Also active: 🍦 Ice cream treat (Daily)'),
        findsOneWidget,
      );
    });
  });
}

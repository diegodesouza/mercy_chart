import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/models/x_mark.dart';
import 'package:mercy_chart/domain/services/chart_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChildProfile _makeChild(String id, String name, String emoji, DateTime now) {
  return ChildProfile(
    id: id,
    name: name,
    avatarEmoji: emoji,
    avatarColorValue: 0xFF2D7D6F,
    prizes: const [
      PrizeConfig(
        id: 'p1',
        name: 'Ice cream treat',
        emoji: '🍦',
        category: PrizeCategory.treat,
        colorValue: 0xFFE09132,
        period: PrizePeriod.daily,
      ),
    ],
    resetFrequency: ResetFrequency.daily,
    lastResetAt: now,
  );
}

void main() {
  const service = ChartService();
  final now = DateTime(2026, 12, 27, 17, 30);

  group('MC-021 History screen', () {
    test(
      'filterHistory filters by child and last 7 / 30 days newest-first',
      () {
        final history = [
          XMark(
            timestamp: now.subtract(const Duration(days: 40)),
            note: 'Too old',
            childId: 'c1',
          ),
          XMark(
            timestamp: now.subtract(const Duration(days: 15)),
            note: 'Skipped chores',
            childId: 'c1',
          ),
          XMark(
            timestamp: now.subtract(const Duration(days: 2)),
            note: 'Interrupted sibling',
            childId: 'c2',
          ),
          XMark(
            timestamp: now.subtract(const Duration(hours: 3)),
            note: "Didn't listen at dinner",
            childId: 'c1',
          ),
        ];

        final last30All = service.filterHistory(
          history,
          dateRange: HistoryDateRange.last30Days,
          now: now,
        );
        expect(last30All.map((m) => m.note), [
          "Didn't listen at dinner",
          'Interrupted sibling',
          'Skipped chores',
        ]);

        final last7All = service.filterHistory(
          history,
          dateRange: HistoryDateRange.last7Days,
          now: now,
        );
        expect(last7All.map((m) => m.note), [
          "Didn't listen at dinner",
          'Interrupted sibling',
        ]);

        final last30Child1 = service.filterHistory(
          history,
          childId: 'c1',
          dateRange: HistoryDateRange.last30Days,
          now: now,
        );
        expect(last30Child1.map((m) => m.note), [
          "Didn't listen at dinner",
          'Skipped chores',
        ]);
      },
    );

    test('history survives chart resets and removes undone marks', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      var fakeClock = now;

      final container = ProviderContainer(
        overrides: [
          storageServiceProvider.overrideWithValue(storage),
          clockProvider.overrideWithValue(() => fakeClock),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(chartControllerProvider.notifier);
      final child = await controller.addChild(
        name: 'Maya',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: _makeChild('x', 'Maya', '🌟', now).prizes,
        resetFrequency: ResetFrequency.daily,
      );

      await controller.placeX(child.id, 'First incident');
      await controller.updateXMarkNote(
        child.id,
        markIndex: 0,
        note: 'Updated incident note',
      );
      fakeClock = now.add(const Duration(minutes: 5));
      await controller.placeX(child.id, 'Accidental tap');
      await controller.undoX(child.id);
      await controller.resetChart(child.id);

      final persisted = storage.loadXMarkHistory();
      expect(persisted, hasLength(1));
      expect(persisted.single.note, 'Updated incident note');
    });

    testWidgets('shows empty state when no incidents exist', (
      WidgetTester tester,
    ) async {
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

      await tester.tap(find.byTooltip('History'));
      await tester.pumpAndSettle();

      expect(find.text('No incidents recorded yet.'), findsOneWidget);
    });

    testWidgets(
      'displays scrollable history with child and date range filters',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);

        await storage.saveProfiles([
          _makeChild('c1', 'Maya', '🌟', now),
          _makeChild('c2', 'Noah', '🐻', now),
        ]);
        await storage.saveXMarkHistory([
          XMark(
            timestamp: DateTime(2026, 12, 27, 15, 5),
            note: "Didn't listen at dinner",
            childId: 'c1',
          ),
          XMark(
            timestamp: DateTime(2026, 12, 12, 9, 30),
            note: 'Refused clean-up',
            childId: 'c2',
          ),
          XMark(timestamp: DateTime(2026, 12, 25, 19, 0), childId: 'c2'),
        ]);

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

        await tester.tap(find.byTooltip('History'));
        await tester.pumpAndSettle();

        expect(find.text('3 incidents in the last 30 days'), findsOneWidget);
        expect(find.text('Dec 27, 2026 · 3:05 PM'), findsOneWidget);
        expect(find.text("Didn't listen at dinner"), findsOneWidget);
        expect(find.text('Dec 12, 2026 · 9:30 AM'), findsOneWidget);
        expect(find.text('Refused clean-up'), findsOneWidget);
        expect(find.text('Dec 25, 2026 · 7:00 PM'), findsOneWidget);

        // Filter to Last 7 days hides Dec 12 entry.
        await tester.tap(find.text('Last 7 days'));
        await tester.pumpAndSettle();
        expect(find.text('2 incidents in the last 7 days'), findsOneWidget);
        expect(find.text('Refused clean-up'), findsNothing);

        // Filter to Maya shows only Maya's entry.
        await tester.tap(find.text('Maya'));
        await tester.pumpAndSettle();
        expect(find.text('1 incident in the last 7 days'), findsOneWidget);
        expect(find.text("Didn't listen at dinner"), findsOneWidget);
        expect(find.text('Dec 25, 2026 · 7:00 PM'), findsNothing);
      },
    );
  });
}

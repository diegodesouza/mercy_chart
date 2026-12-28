import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/models/x_mark.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChildProfile _child({
  required String id,
  required String name,
  required String prizeName,
  required DateTime now,
}) {
  return ChildProfile(
    id: id,
    name: name,
    avatarEmoji: '🌟',
    avatarColorValue: 0xFF2D7D6F,
    prizes: [
      PrizeConfig(
        id: 'prize_$id',
        name: prizeName,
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
  final now = DateTime(2026, 12, 27, 18);

  group('History table', () {
    test(
      'records the active prize and marks awarded history on claim',
      () async {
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
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: [
            _child(
              id: 'x',
              name: 'Maya',
              prizeName: 'Ice cream treat',
              now: now,
            ).prizes.single,
          ],
          resetFrequency: ResetFrequency.daily,
        );

        await controller.placeX(child.id, 'Shared nicely');
        expect(storage.loadXMarkHistory().single.prizeName, 'Ice cream treat');
        expect(storage.loadXMarkHistory().single.prizeAwarded, isFalse);

        await controller.claimPrize(child.id);
        expect(storage.loadXMarkHistory().single.prizeAwarded, isTrue);
      },
    );

    testWidgets(
      'shows date, prize, X count, notes, and prize status per child',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1400, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);

        await storage.saveProfiles([
          _child(
            id: 'c1',
            name: 'Maya',
            prizeName: 'Ice cream treat',
            now: now,
          ),
          _child(id: 'c2', name: 'Noah', prizeName: 'Movie night', now: now),
        ]);
        await storage.saveXMarkHistory([
          XMark(
            timestamp: DateTime(2026, 12, 27, 10),
            note: 'First note',
            childId: 'c1',
            prizeId: 'prize_c1',
            prizeName: 'Ice cream treat',
            prizeEmoji: '🍦',
            prizeAwarded: false,
          ),
          XMark(
            timestamp: DateTime(2026, 12, 27, 11),
            note: 'Second note',
            childId: 'c1',
            prizeId: 'prize_c1',
            prizeName: 'Ice cream treat',
            prizeEmoji: '🍦',
            prizeAwarded: false,
          ),
          XMark(
            timestamp: DateTime(2026, 12, 26, 9),
            note: 'Great listening',
            childId: 'c2',
            prizeId: 'prize_c2',
            prizeName: 'Movie night',
            prizeEmoji: '🎬',
            prizeAwarded: true,
          ),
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

        expect(find.byType(DataTable), findsNWidgets(2));
        expect(find.text('Date'), findsNWidgets(2));
        expect(find.text('Prize'), findsNWidgets(2));
        expect(find.text('Number of Xs'), findsNWidgets(2));
        expect(find.text('Comments (Notes)'), findsNWidgets(2));
        expect(find.text('Prize Received'), findsNWidgets(2));

        expect(find.text('2'), findsOneWidget);
        expect(find.text('First note'), findsOneWidget);
        expect(find.text('Second note'), findsOneWidget);
        expect(find.text('Great listening'), findsOneWidget);
        expect(find.text('Movie night'), findsOneWidget);
        expect(find.text('No'), findsOneWidget);
        expect(find.text('Yes'), findsOneWidget);

        // Selecting a child shows only that child's table.
        await tester.tap(find.text('Maya'));
        await tester.pumpAndSettle();
        expect(find.byType(DataTable), findsOneWidget);
        expect(find.text('Ice cream treat'), findsOneWidget);
        expect(find.text('Movie night'), findsNothing);
        expect(find.text('2'), findsOneWidget);
        expect(find.text('No'), findsOneWidget);
      },
    );
  });
}

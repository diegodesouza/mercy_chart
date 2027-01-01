import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/x_mark.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:mercy_chart/domain/services/chart_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const service = ChartService();
  final now = DateTime(2026, 12, 27, 18, 0);

  ChildProfile makeChild() => ChildProfile(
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
        period: PrizePeriod.daily,
      ),
    ],
    lastResetAt: now,
  );

  group('MC-020 Notes per X mark', () {
    test('XMark enforces optional trimmed note capped at 200 characters', () {
      final empty = XMark(timestamp: now, note: '   ', childId: 'child-1');
      expect(empty.note, isNull);

      final normal = XMark(
        timestamp: now,
        note: "  Didn't listen at dinner  ",
        childId: 'child-1',
      );
      expect(normal.note, "Didn't listen at dinner");

      final tooLong = 'a' * 250;
      final capped = XMark(timestamp: now, note: tooLong, childId: 'child-1');
      expect(capped.note, hasLength(XMark.maxNoteLength));

      expect(XMark.fromJson(normal.toJson()), equals(normal));
    });

    test(
      'ChartService.placeX stores note, undo removes last, reset clears',
      () {
        final initial = makeChild();
        final afterFirst = service.placeX(
          initial,
          note: "Didn't listen at dinner",
          timestamp: now,
        );
        expect(afterFirst.currentXCount, 1);
        expect(afterFirst.xMarks, hasLength(1));
        expect(afterFirst.xMarks.single.childId, 'child-1');
        expect(afterFirst.xMarks.single.timestamp, now);
        expect(afterFirst.xMarks.single.note, "Didn't listen at dinner");

        final afterSecond = service.placeX(
          afterFirst,
          timestamp: now.add(const Duration(minutes: 10)),
        );
        expect(afterSecond.currentXCount, 2);
        expect(afterSecond.xMarks.last.note, isNull);

        final afterUndo = service.undoX(afterSecond);
        expect(afterUndo.currentXCount, 1);
        expect(afterUndo.xMarks, hasLength(1));
        expect(afterUndo.xMarks.single.note, "Didn't listen at dinner");

        final afterReset = service.resetChart(afterUndo, timestamp: now);
        expect(afterReset.currentXCount, 0);
        expect(afterReset.xMarks, isEmpty);
      },
    );

    test(
      'notes persist through StorageService across controller restart',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);

        final session1 = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(session1.dispose);

        final controller = session1.read(chartControllerProvider.notifier);
        final child = await controller.addChild(
          name: 'Noah',
          avatarEmoji: '🐻',
          avatarColorValue: 0xFF2D7D6F,
          prizes: makeChild().prizes,
          resetFrequency: makeChild().resetFrequency,
        );

        await controller.placeX(child.id, "Didn't listen at dinner");
        await controller.updateXMarkNote(
          child.id,
          markIndex: 0,
          note: 'Talked back at bedtime',
        );

        final session2 = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(session2.dispose);

        final restored = session2.read(chartControllerProvider).activeChild!;
        expect(restored.xMarks, hasLength(1));
        expect(restored.xMarks.single.note, 'Talked back at bedtime');
        expect(restored.xMarks.single.childId, child.id);
      },
    );

    testWidgets('adds and displays a note for an X mark on ChartScreen', (
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      await AuthService(
        storageService: storage,
        clock: () => now,
      ).signUp('parent@example.com', 'password123');
      await storage.saveProfiles([makeChild()]);
      await storage.saveActiveChildId('child-1');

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

      await tester.tap(find.text('Place X'));
      await tester.pumpAndSettle();

      expect(find.text('Notes'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Add note for X1'));
      await tester.tap(find.byTooltip('Add note for X1'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), "Didn't listen at dinner");
      await tester.tap(find.text('Save Note'));
      await tester.pumpAndSettle();

      expect(find.text("Didn't listen at dinner"), findsOneWidget);
      expect(
        storage.loadProfiles().single.xMarks.single.note,
        "Didn't listen at dinner",
      );
    });
  });
}

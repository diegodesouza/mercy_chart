import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/repositories/chart_repository.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChildProfile _makeProfile({
  required String id,
  required String name,
  int currentXCount = 0,
  ResetFrequency resetFrequency = ResetFrequency.daily,
  required DateTime lastResetAt,
}) {
  return ChildProfile(
    id: id,
    name: name,
    avatarEmoji: '🌟',
    avatarColorValue: 0xFF2D7D6F,
    prizes: const [
      PrizeConfig(
        id: 'p_park',
        name: 'Park adventure',
        emoji: '🛝',
        category: PrizeCategory.outing,
        colorValue: 0xFF5C8D5E,
        period: PrizePeriod.weekly,
      ),
    ],
    currentXCount: currentXCount,
    resetFrequency: resetFrequency,
    lastResetAt: lastResetAt,
  );
}

void main() {
  group('MC-010 Offline-first local storage', () {
    testWidgets(
      'renders saved chart on the very first frame with no loading spinner',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final now = DateTime(2026, 12, 27, 17, 15);

        await storage.saveProfiles([
          _makeProfile(
            id: 'child-1',
            name: 'Elena',
            currentXCount: 1,
            lastResetAt: now,
          ),
        ]);
        await storage.saveActiveChildId('child-1');

        final stopwatch = Stopwatch()..start();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              storageServiceProvider.overrideWithValue(storage),
              clockProvider.overrideWithValue(() => now),
            ],
            child: const MercyChartApp(),
          ),
        );
        stopwatch.stop();

        // Rendered synchronously on frame 0 without calling pumpAndSettle().
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Elena'), findsOneWidget);
        expect(find.text('Park adventure'), findsOneWidget);
        expect(find.text('1 / 3 Xs'), findsOneWidget);
        expect(stopwatch.elapsedMilliseconds, lessThan(1000));
      },
    );

    test(
      'persists all chart mutations through StorageService across restarts',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final now = DateTime(2026, 12, 27, 10, 0);

        final firstSession = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(firstSession.dispose);

        final controller = firstSession.read(chartControllerProvider.notifier);
        final created = await controller.addChild(
          name: 'Sam',
          avatarEmoji: '🦕',
          avatarColorValue: 0xFF3D7EA6,
          prizes: const [
            PrizeConfig(
              id: 'p_movie',
              name: 'Movie night',
              emoji: '🎬',
              category: PrizeCategory.outing,
              colorValue: 0xFF7A68A6,
              period: PrizePeriod.weekly,
            ),
          ],
          resetFrequency: ResetFrequency.weekly,
        );
        await controller.placeX(created.id);
        await controller.placeX(created.id);
        await controller.undoX(created.id);
        await controller.updateThemeMode(ThemeMode.dark);
        await controller.claimPrize(created.id);

        // Simulate full app restart with a brand-new container using same disk.
        final secondSession = ProviderContainer(
          overrides: [
            storageServiceProvider.overrideWithValue(storage),
            clockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(secondSession.dispose);

        final restored = secondSession.read(chartControllerProvider);
        expect(restored.isInitialized, isTrue);
        expect(restored.themeMode, ThemeMode.dark);
        expect(restored.activeChildId, created.id);
        expect(restored.profiles.single.name, 'Sam');
        expect(restored.profiles.single.currentXCount, 1);
        expect(restored.profiles.single.totalXsPlaced, 1);
        expect(restored.profiles.single.prizesEarned, 1);
        expect(restored.profiles.single.prizeClaimedThisCycle, isTrue);
      },
    );

    test(
      'skips corrupted profile entry while keeping valid local profiles',
      () async {
        final now = DateTime(2026, 12, 27, 12);
        final valid = _makeProfile(
          id: 'valid-1',
          name: 'Maya',
          lastResetAt: now,
        );
        final rawWithCorruption = jsonEncode([
          {'notAValidProfile': true},
          'garbage-string',
          valid.toJson(),
        ]);

        SharedPreferences.setMockInitialValues({
          'mercy_chart_profiles_v1': rawWithCorruption,
          'mercy_chart_active_child_id_v1': 12345,
          'mercy_chart_theme_mode_v1': true,
        });
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);

        expect(storage.loadProfiles(), [valid]);
        expect(storage.loadActiveChildId(), isNull);
        expect(storage.loadThemeMode(), ThemeMode.system);
      },
    );

    testWidgets(
      'applies auto-reset after frame 0 and notifies user without blocking',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final yesterday = DateTime(2026, 12, 26, 18);
        final today = DateTime(2026, 12, 27, 8);

        await storage.saveProfiles([
          _makeProfile(
            id: 'child-1',
            name: 'Leo',
            currentXCount: 2,
            lastResetAt: yesterday,
          ),
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              storageServiceProvider.overrideWithValue(storage),
              clockProvider.overrideWithValue(() => today),
            ],
            child: const MercyChartApp(),
          ),
        );

        // Immediately shows the reset chart on frame 0 (no spinner).
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('0 / 3 Xs'), findsOneWidget);

        // Microtask persists reset to disk and triggers snackbar notice.
        await tester.pumpAndSettle();
        expect(find.text('Fresh chart started for Leo!'), findsOneWidget);
        expect(storage.loadProfiles().single.currentXCount, 0);
        expect(storage.loadProfiles().single.lastResetAt, today);
      },
    );

    test(
      'loads 20 local profiles and computes resets well under 1 second',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        final now = DateTime(2026, 12, 27, 17);

        final profiles = List.generate(
          20,
          (index) => _makeProfile(
            id: 'child-$index',
            name: 'Child $index',
            currentXCount: index % 4,
            lastResetAt: now.subtract(Duration(days: index.isEven ? 1 : 0)),
          ),
        );
        final saved = await storage.saveProfiles(profiles);
        expect(saved, isTrue);

        final repository = ChartRepository(
          storageService: storage,
          clock: () => now,
        );
        final stopwatch = Stopwatch()..start();
        final snapshot = repository.loadSnapshot();
        stopwatch.stop();

        expect(snapshot.profiles, hasLength(20));
        expect(snapshot.profilesChanged, isTrue);
        expect(stopwatch.elapsedMilliseconds, lessThan(200));
      },
    );
  });
}

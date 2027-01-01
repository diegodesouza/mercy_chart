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

Future<StorageService> _createMemoryStorage({
  bool signedIn = false,
  ChildProfile? child,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final storage = StorageService(prefs);
  if (signedIn) {
    await AuthService(storageService: storage)
        .signUp('parent@example.com', 'password123');
  }
  if (child != null) {
    await storage.saveProfiles([child]);
    await storage.saveActiveChildId(child.id);
  }
  return storage;
}

ChildProfile _sampleChild() => ChildProfile(
  id: 'sample-child',
  name: 'Maya',
  avatarEmoji: '🌟',
  avatarColorValue: 0xFF2D7D6F,
  prizes: const [
    PrizeConfig(
      id: 'daily-sample-prize',
      name: 'Ice cream treat',
      emoji: '🍦',
      category: PrizeCategory.treat,
      colorValue: 0xFFE09132,
      period: PrizePeriod.daily,
      isActive: true,
    ),
    PrizeConfig(
      id: 'weekly-sample-prize',
      name: 'Family movie night',
      emoji: '🎬',
      category: PrizeCategory.outing,
      colorValue: 0xFF7A68A6,
      period: PrizePeriod.weekly,
      isActive: true,
    ),
  ],
  resetFrequency: ResetFrequency.daily,
  lastResetAt: DateTime.utc(2026, 12, 27),
);

void main() {
  testWidgets('requires a parent account before showing the chart', (
    WidgetTester tester,
  ) async {
    final storage = await _createMemoryStorage();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const MercyChartApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Parent Account'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Sign Up'), findsOneWidget);
    expect(find.text('Set Up Your First Chart'), findsNothing);
    expect(find.text('Start With Sample Chart'), findsNothing);
    expect(find.text('Place X'), findsNothing);
  });

  testWidgets(
    'empty signed-in chart retains header actions without auth prompts',
    (WidgetTester tester) async {
      final storage = await _createMemoryStorage(signedIn: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
          child: const MercyChartApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Welcome to Mercy Chart'), findsOneWidget);
      expect(find.text('Set Up Your First Chart'), findsNothing);
      expect(find.text('Start With Sample Chart'), findsNothing);
      expect(find.text('Sign In / Create Account'), findsNothing);
      expect(find.byTooltip('Add child profile'), findsOneWidget);
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(find.text('Add your first child'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('empty_chart_add_child_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('New Mercy Chart'), findsOneWidget);
    },
  );

  testWidgets(
    'tracks Xs through reset without an unauthenticated sample flow',
    (WidgetTester tester) async {
      final storage = await _createMemoryStorage(
        signedIn: true,
        child: _sampleChild(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
          child: const MercyChartApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Maya'), findsOneWidget);
      expect(find.text('Set Up Your First Chart'), findsNothing);
      expect(find.text('Start With Sample Chart'), findsNothing);
      expect(find.text('0 / 3 Xs'), findsOneWidget);
      expect(find.text('All 3 chances open'), findsOneWidget);

      await tester.tap(find.text('Place X'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 3 Xs'), findsOneWidget);

      await tester.ensureVisible(find.text('Place X'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Place X'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3 Xs'), findsOneWidget);

      await tester.ensureVisible(find.text('Place X'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Place X'));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3 Xs'), findsOneWidget);
      expect(find.text('Fresh start next time'), findsOneWidget);

      final placeXButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Place X'),
      );
      expect(placeXButton.onPressed, isNull);

      await tester.ensureVisible(find.text('Undo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 3 Xs'), findsOneWidget);

      await tester.ensureVisible(find.text('Earn Prize'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Earn Prize'));
      await tester.pumpAndSettle();
      expect(find.text('Maya earned the prize!'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Start Fresh'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('0 / 3 Xs'), findsOneWidget);
      expect(find.text('1 prize earned'), findsOneWidget);
    },
  );

  testWidgets('creates a custom child chart via SetupScreen', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = await _createMemoryStorage(signedIn: true);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const MercyChartApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add child profile'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextFormField, "Child's name"),
      'Noah',
    );
    final parkChip = find.text('Park adventure');
    await tester.scrollUntilVisible(
      parkChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(parkChip);
    await tester.pumpAndSettle();
    await tester.tap(parkChip);
    await tester.pumpAndSettle();

    final submitButton = find.text('Create Chart');
    await tester.scrollUntilVisible(
      submitButton,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(submitButton);
    await tester.pumpAndSettle();
    await tester.tap(submitButton);
    await tester.pumpAndSettle();

    expect(find.text('Noah'), findsOneWidget);
    expect(find.text('Park adventure'), findsOneWidget);
    expect(find.text('0 / 3 Xs'), findsOneWidget);
  });

  testWidgets('renders wide responsive layout and opens Settings', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final storage = await _createMemoryStorage(
      signedIn: true,
      child: _sampleChild(),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [storageServiceProvider.overrideWithValue(storage)],
        child: const MercyChartApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Ice cream treat'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Core Principles'), findsOneWidget);
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(storage.loadThemeMode(), ThemeMode.dark);
  });
}

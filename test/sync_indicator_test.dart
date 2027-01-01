import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/powersync/powersync_providers.dart';
import 'package:mercy_chart/data/powersync/sync_indicator_state.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:mercy_chart/ui/features/chart/widgets/sync_status_indicator.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<StorageService> _memoryStorage({bool signedIn = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final storage = StorageService(prefs);
  if (signedIn) {
    final auth = AuthService(storageService: storage);
    await auth.signUp('parent@example.com', 'password123');
  }
  return storage;
}

Widget _indicatorHost({
  required StorageService storage,
  Stream<SyncIndicatorState>? indicatorStream,
}) {
  return ProviderScope(
    overrides: [
      storageServiceProvider.overrideWithValue(storage),
      if (indicatorStream != null)
        syncIndicatorStreamProvider.overrideWith((ref) => indicatorStream),
    ],
    child: const MaterialApp(
      home: Scaffold(
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(kToolbarHeight),
          child: _IndicatorAppBar(),
        ),
      ),
    ),
  );
}

/// A minimal app bar hosting only the sync indicator (MC-049).
class _IndicatorAppBar extends StatelessWidget {
  const _IndicatorAppBar();

  @override
  Widget build(BuildContext context) {
    return AppBar(actions: const [SyncStatusIndicator()]);
  }
}

void main() {
  group('MC-049 sync indicator widget', () {
    testWidgets('signed out shows gray circle and Not signed in tooltip', (
      WidgetTester tester,
    ) async {
      final storage = await _memoryStorage();

      await tester.pumpWidget(_indicatorHost(storage: storage));
      await tester.pump();

      final dot = find.byKey(const ValueKey('sync-status-offline'));
      expect(dot, findsOneWidget);
      final icon = tester.widget<Icon>(dot);
      expect(icon.icon, Icons.circle);
      expect(icon.color, SyncStatusIndicator.offlineColor);
      expect(find.byTooltip('Not signed in'), findsOneWidget);

      await tester.tap(dot);
      await tester.pump();
      expect(find.text('Not signed in'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets(
      'signed in reacts to sync stream with clock/check and pending copy',
      (WidgetTester tester) async {
        final storage = await _memoryStorage(signedIn: true);
        final controller = StreamController<SyncIndicatorState>.broadcast();
        addTearDown(controller.close);

        await tester.pumpWidget(
          _indicatorHost(storage: storage, indicatorStream: controller.stream),
        );
        await tester.pump();

        // Start with pending writes queued while offline/syncing.
        controller.add(const SyncIndicatorState.pending(2));
        await tester.pump();
        await tester.pump();

        var icon = tester.widget<Icon>(
          find.byKey(const ValueKey('sync-status-pending')),
        );
        expect(icon.icon, Icons.access_time);
        expect(icon.color, SyncStatusIndicator.pendingColor);
        expect(find.byTooltip('2 changes pending'), findsOneWidget);

        // A single pending change uses singular copy.
        controller.add(const SyncIndicatorState.pending(1));
        await tester.pump();
        await tester.pump();
        expect(find.byTooltip('1 change pending'), findsOneWidget);

        // Reaching connected with an empty queue turns the check green.
        controller.add(const SyncIndicatorState.synced());
        await tester.pump();
        await tester.pump();

        icon = tester.widget<Icon>(
          find.byKey(const ValueKey('sync-status-synced')),
        );
        expect(icon.icon, Icons.check_circle);
        expect(icon.color, SyncStatusIndicator.syncedColor);
        expect(find.byTooltip('All changes synced'), findsOneWidget);

        // Tapping reveals the tooltip copy.
        await tester.tap(find.byKey(const ValueKey('sync-status-synced')));
        await tester.pump();
        expect(find.text('All changes synced'), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));

        // Going offline again switches back to the pending clock.
        controller.add(const SyncIndicatorState.pending(3));
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('sync-status-pending')),
          findsOneWidget,
        );
        expect(find.byTooltip('3 changes pending'), findsOneWidget);
      },
    );

    testWidgets('signed in without a sync service shows unavailable', (
      WidgetTester tester,
    ) async {
      final storage = await _memoryStorage(signedIn: true);

      await tester.pumpWidget(_indicatorHost(storage: storage));
      await tester.pump();

      final iconFinder = find.byKey(const ValueKey('sync-status-unavailable'));
      expect(iconFinder, findsOneWidget);
      expect(tester.widget<Icon>(iconFinder).icon, Icons.cloud_off);
      expect(
        tester.widget<Icon>(iconFinder).color,
        SyncStatusIndicator.unavailableColor,
      );
      expect(find.byTooltip('Sync unavailable'), findsOneWidget);
    });

    testWidgets('ChartScreen app bar renders the indicator top-right', (
      WidgetTester tester,
    ) async {
      final storage = await _memoryStorage(signedIn: true);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
          child: const MercyChartApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byKey(const ValueKey('sync-status-unavailable')),
        ),
        findsOneWidget,
      );
    });
  });
}

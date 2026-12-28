import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/app.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/services/pin_service.dart';
import 'package:mercy_chart/ui/core/state/chart_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _enterPinDigits(WidgetTester tester, String digits) async {
  for (var i = 0; i < digits.length; i++) {
    await tester.tap(find.text(digits[i]).last);
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

void main() {
  const pinService = PinService();

  group('MC-018 PIN protection for settings', () {
    test('PinService hashes with salted SHA-256 and validates 4 digits', () {
      expect(pinService.isValidPin('1234'), isTrue);
      expect(pinService.isValidPin('123'), isFalse);
      expect(pinService.isValidPin('12345'), isFalse);
      expect(pinService.isValidPin('12a4'), isFalse);

      final hash = pinService.hashPin('2468');
      expect(hash, isNot(contains('2468')));
      final parts = hash.split(':');
      expect(parts, hasLength(2));
      expect(parts[1], hasLength(64)); // SHA-256 hex digest length

      expect(pinService.verifyPin('2468', hash), isTrue);
      expect(pinService.verifyPin('0000', hash), isFalse);
    });

    test(
      'StorageService and controller store, change, and remove hashed PIN',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);

        final container = ProviderContainer(
          overrides: [storageServiceProvider.overrideWithValue(storage)],
        );
        addTearDown(container.dispose);

        final controller = container.read(chartControllerProvider.notifier);
        expect(container.read(chartControllerProvider).hasPin, isFalse);

        expect(await controller.setPin('12'), isFalse);
        expect(await controller.setPin('1234'), isTrue);

        final storedHash = storage.loadPinHash();
        expect(storedHash, isNotNull);
        expect(storedHash, isNot('1234'));
        expect(storedHash!.split(':')[1], hasLength(64));
        expect(container.read(chartControllerProvider).hasPin, isTrue);

        // Wrong current PIN cannot change or remove.
        expect(
          await controller.changePin(currentPin: '9999', newPin: '5678'),
          isFalse,
        );
        expect(await controller.removePin('9999'), isFalse);
        expect(controller.verifyPin('1234'), isTrue);

        // Valid current PIN updates to new PIN.
        expect(
          await controller.changePin(currentPin: '1234', newPin: '5678'),
          isTrue,
        );
        expect(controller.verifyPin('1234'), isFalse);
        expect(controller.verifyPin('5678'), isTrue);

        // Valid current PIN removes PIN protection.
        expect(await controller.removePin('5678'), isTrue);
        expect(storage.loadPinHash(), isNull);
        expect(container.read(chartControllerProvider).hasPin, isFalse);
      },
    );

    testWidgets(
      'Settings screen requires PIN, shows single "Try again" on wrong PIN, and unlocks',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        await storage.savePinHash(pinService.hashPin('4321'));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [storageServiceProvider.overrideWithValue(storage)],
            child: const MercyChartApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();

        // Locked state hides settings controls.
        expect(find.text('Parent PIN'), findsOneWidget);
        expect(find.text('Appearance'), findsNothing);

        // Wrong PIN twice keeps a single calm "Try again" message (no snackbars).
        await _enterPinDigits(tester, '1111');
        expect(find.text('Try again'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        expect(find.text('Appearance'), findsNothing);

        await _enterPinDigits(tester, '2222');
        expect(find.text('Try again'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        // Correct PIN unlocks settings.
        await _enterPinDigits(tester, '4321');
        expect(find.text('Appearance'), findsOneWidget);
        expect(find.text('Parental PIN'), findsOneWidget);
        expect(find.text('Change PIN'), findsOneWidget);
        expect(find.text('Remove PIN'), findsOneWidget);
      },
    );

    testWidgets(
      'parent can change and remove PIN from unlocked Settings screen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        await storage.savePinHash(pinService.hashPin('1234'));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [storageServiceProvider.overrideWithValue(storage)],
            child: const MercyChartApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();
        await _enterPinDigits(tester, '1234');

        // Change PIN: 1234 -> 9876
        await tester.tap(find.text('Change PIN'));
        await tester.pumpAndSettle();
        await _enterPinDigits(tester, '1234');
        await _enterPinDigits(tester, '9876');
        await _enterPinDigits(tester, '9876');
        expect(pinService.verifyPin('9876', storage.loadPinHash()), isTrue);

        // Remove PIN using the updated PIN 9876
        await tester.tap(find.text('Remove PIN'));
        await tester.pumpAndSettle();
        await _enterPinDigits(tester, '9876');
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Remove PIN'),
          ),
        );
        await tester.pumpAndSettle();

        expect(storage.loadPinHash(), isNull);
        expect(find.text('Set 4-Digit PIN'), findsOneWidget);
      },
    );

    testWidgets(
      'MC-019 auto-advances digits, shakes and clears on wrong PIN, and Forgot PIN resets to 1234',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = StorageService(prefs);
        await storage.savePinHash(pinService.hashPin('7788'));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [storageServiceProvider.overrideWithValue(storage)],
            child: const MercyChartApp(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Settings'));
        await tester.pumpAndSettle();

        // Auto-advances through each digit slot before submitting on digit 4.
        Finder digitStatus(String label) => find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == label,
        );

        expect(digitStatus('0 of 4 digits entered'), findsOneWidget);
        await tester.tap(find.text('1').last);
        await tester.pump();
        expect(digitStatus('1 of 4 digits entered'), findsOneWidget);
        await tester.tap(find.text('2').last);
        await tester.pump();
        expect(digitStatus('2 of 4 digits entered'), findsOneWidget);
        await tester.tap(find.text('3').last);
        await tester.pump();
        expect(digitStatus('3 of 4 digits entered'), findsOneWidget);

        // 4th wrong digit triggers shake animation and clears back to 0 of 4.
        await tester.tap(find.text('4').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final shakeTransform = tester.widget<Transform>(
          find.byKey(const ValueKey('pin_dots_shake')),
        );
        expect(shakeTransform.transform.getTranslation().x, isNot(0.0));
        expect(digitStatus('0 of 4 digits entered'), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
        await tester.pumpAndSettle();

        // Forgot PIN -> Cancel keeps existing PIN (7788).
        await tester.ensureVisible(find.text('Forgot PIN?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Forgot PIN?'));
        await tester.pumpAndSettle();
        expect(find.text('Reset PIN to default?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(pinService.verifyPin('7788', storage.loadPinHash()), isTrue);

        // Forgot PIN -> Confirm resets PIN to default 1234.
        await tester.ensureVisible(find.text('Forgot PIN?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Forgot PIN?'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Reset to 1234'));
        await tester.pumpAndSettle();
        expect(pinService.verifyPin('1234', storage.loadPinHash()), isTrue);
        expect(find.text('PIN reset to default (1234).'), findsOneWidget);

        // Scroll keypad back into view and enter 1234 to unlock Settings.
        await tester.ensureVisible(find.text('1').last);
        await tester.pumpAndSettle();
        await _enterPinDigits(tester, '1234');
        expect(find.text('Appearance'), findsOneWidget);
      },
    );
  });
}

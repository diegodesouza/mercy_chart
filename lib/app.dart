import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'domain/models/family_invite.dart';
import 'ui/core/state/auth_controller.dart';
import 'ui/core/state/chart_controller.dart';
import 'ui/core/theme/app_theme.dart';
import 'ui/features/auth/views/auth_screen.dart';
import 'ui/features/chart/views/chart_screen.dart';
import 'ui/features/family/views/invite_accept_screen.dart';

/// Root widget for the Mercy Chart application.
class MercyChartApp extends ConsumerWidget {
  const MercyChartApp({super.key, this.initialLink, this.initialDeepLink});

  /// Optional launch deep link, e.g. `mercychart://invite/ABCD1234`.
  final String? initialLink;
  final String? initialDeepLink;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(
      chartControllerProvider.select((state) => state.themeMode),
    );
    final inviteCode = FamilyInvite.parseCodeFromDeepLink(
      initialLink ?? initialDeepLink,
    );

    return MaterialApp(
      title: 'Mercy Chart',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: _AuthGate(pendingInviteCode: inviteCode),
    );
  }
}

class _AuthGate extends ConsumerWidget {
  const _AuthGate({this.pendingInviteCode});

  final String? pendingInviteCode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authControllerProvider);
    if (!authState.isInitialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!authState.isSignedIn) {
      return AuthScreen(pendingInviteCode: pendingInviteCode);
    }
    if (pendingInviteCode case final code?) {
      return InviteAcceptScreen(initialCode: code);
    }
    return const ChartScreen();
  }
}

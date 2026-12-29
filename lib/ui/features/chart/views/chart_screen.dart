import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/child_profile.dart';
import '../../../../domain/models/prize_config.dart';
import '../../../../domain/models/reset_frequency.dart';
import '../../../../domain/models/x_mark.dart';
import '../../../core/state/chart_controller.dart';
import '../../auth/views/auth_screen.dart';
import '../../history/views/history_screen.dart';
import '../../settings/views/settings_screen.dart';
import '../../settings/widgets/pin_widgets.dart';
import '../../setup/views/setup_screen.dart';
import '../widgets/child_switcher_bar.dart';
import '../widgets/mercy_chart_widget.dart';
import '../widgets/prize_display.dart';
import '../widgets/sync_status_indicator.dart';

/// Main Mercy Chart screen featuring the Prize Earning Area and 3-box board.
class ChartScreen extends ConsumerWidget {
  const ChartScreen({super.key});

  static const double _wideLayoutBreakpoint = 760.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<List<String>>(
      chartControllerProvider.select((state) => state.autoResetNoticeNames),
      (previous, next) {
        if (next.isNotEmpty) {
          final names = next.join(', ');
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Fresh chart started for $names!')),
          );
          ref.read(chartControllerProvider.notifier).clearAutoResetNotice();
        }
      },
    );

    final state = ref.watch(chartControllerProvider);
    final chartService = ref.watch(chartServiceProvider);
    final activeChild = state.activeChild;
    final activePeriod = activeChild == null
        ? null
        : (state.selectedPeriod ??
              chartService.defaultPeriodFor(activeChild.resetFrequency));
    final activePrize = activeChild == null
        ? null
        : chartService.selectActivePrize(activeChild, period: activePeriod);
    final availablePeriods = activeChild == null
        ? const <PrizePeriod>{}
        : chartService.activePeriods(activeChild);
    final otherActivePrizes = (activeChild == null || activePrize == null)
        ? const <PrizeConfig>[]
        : chartService.otherActivePrizes(activeChild, activePrize);

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Text('🎯', style: TextStyle(fontSize: 18)),
            ),
            const SizedBox(width: 10),
            const Text(
              'Mercy Chart',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () => _openAccount(context),
            tooltip: 'Account',
            icon: const Icon(Icons.account_circle_outlined),
          ),
          IconButton(
            onPressed: () => _openHistory(context),
            tooltip: 'History',
            icon: const Icon(Icons.history_rounded),
          ),
          IconButton(
            onPressed: () => _openSetup(context, ref),
            tooltip: 'Add child profile',
            icon: const Icon(Icons.person_add_outlined),
          ),
          IconButton(
            onPressed: () => _openSettings(context),
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
          ),
          const SyncStatusIndicator(),
          const SizedBox(width: 2),
        ],
      ),
      body: SafeArea(
        child: !state.isInitialized
            ? const Center(child: CircularProgressIndicator())
            : activeChild == null
            ? _EmptyWelcomeView(
                onCreateProfile: () => _openSetup(context, ref),
                onCreateSample: () => _createSampleChart(ref),
                onOpenAccount: () => _openAccount(context),
              )
            : _ActiveChartBody(
                profiles: state.profiles,
                activeChild: activeChild,
                activePrize: activePrize!,
                activePeriod: activePeriod!,
                availablePeriods: availablePeriods,
                otherActivePrizes: otherActivePrizes,
                onPeriodChanged: (period) => ref
                    .read(chartControllerProvider.notifier)
                    .selectPeriod(period),
                onSelectChild: (id) =>
                    ref.read(chartControllerProvider.notifier).selectChild(id),
                onAddChild: () => _openSetup(context, ref),
                onEditChild: () =>
                    _openSetup(context, ref, existing: activeChild),
                onPlaceX: () => _handlePlaceX(context, ref, activeChild),
                onEditNote: (index) =>
                    _handleEditNote(context, ref, activeChild, index),
                onUndoX: () {
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  ref
                      .read(chartControllerProvider.notifier)
                      .undoX(activeChild.id);
                },
                onClaimPrize: () {
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  _handleClaimPrize(context, ref, activeChild, activePrize);
                },
                onResetChart: () {
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                  _confirmReset(context, ref, activeChild);
                },
              ),
      ),
    );
  }

  Future<void> _openSetup(
    BuildContext context,
    WidgetRef ref, {
    ChildProfile? existing,
  }) async {
    final allowed = await _ensureAuthorized(
      context,
      ref,
      title: existing == null ? 'Add Child' : 'Edit Prize & Profile',
    );
    if (!allowed || !context.mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SetupScreen(existingProfile: existing),
      ),
    );
  }

  Future<bool> _ensureAuthorized(
    BuildContext context,
    WidgetRef ref, {
    required String title,
  }) async {
    final hasPin = ref.read(chartControllerProvider).hasPin;
    if (!hasPin) {
      return true;
    }
    final pin = await showPinUnlockDialog(
      context,
      verifyPin: ref.read(chartControllerProvider.notifier).verifyPin,
      title: title,
    );
    return pin != null;
  }

  Future<void> _openAccount(BuildContext context) {
    return Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AuthScreen()));
  }

  Future<void> _openHistory(BuildContext context) {
    return Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const HistoryScreen()));
  }

  Future<void> _openSettings(BuildContext context) {
    return Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
  }

  Future<void> _createSampleChart(WidgetRef ref) async {
    await ref
        .read(chartControllerProvider.notifier)
        .addChild(
          name: 'Maya',
          avatarEmoji: '🌟',
          avatarColorValue: 0xFF2D7D6F,
          prizes: const [
            PrizeConfig(
              id: '00000000-0000-4000-8000-000000000201',
              name: 'Ice cream treat',
              emoji: '🍦',
              category: PrizeCategory.treat,
              colorValue: 0xFFE09132,
              period: PrizePeriod.daily,
              isActive: true,
            ),
            PrizeConfig(
              id: '00000000-0000-4000-8000-000000000202',
              name: 'Family movie night',
              emoji: '🎬',
              category: PrizeCategory.outing,
              colorValue: 0xFF7A68A6,
              period: PrizePeriod.weekly,
              isActive: true,
            ),
          ],
          resetFrequency: ResetFrequency.daily,
        );
  }

  Future<void> _handlePlaceX(
    BuildContext context,
    WidgetRef ref,
    ChildProfile child,
  ) async {
    final placed = await ref
        .read(chartControllerProvider.notifier)
        .placeX(child.id);
    if (!placed || !context.mounted) {
      return;
    }

    if (child.currentXCount + 1 >= ChildProfile.maxXs) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '3 Xs reached for ${child.name}. Stay calm and reset for a fresh start when ready.',
          ),
          action: SnackBarAction(
            label: 'Reset',
            onPressed: () async {
              if (!context.mounted) {
                return;
              }
              final allowed = await _ensureAuthorized(
                context,
                ref,
                title: 'Reset Chart',
              );
              if (!allowed || !context.mounted) {
                return;
              }
              await ref
                  .read(chartControllerProvider.notifier)
                  .resetChart(child.id);
            },
          ),
        ),
      );
    }
  }

  Future<void> _handleClaimPrize(
    BuildContext context,
    WidgetRef ref,
    ChildProfile child,
    PrizeConfig activePrize,
  ) async {
    final claimed = await ref
        .read(chartControllerProvider.notifier)
        .claimPrize(child.id);
    if (!claimed || !context.mounted) {
      return;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Text(activePrize.emoji, style: const TextStyle(fontSize: 48)),
        title: Text('${child.name} earned the prize!'),
        content: Text(
          'Wonderful listening and great choices earned "${activePrize.name}" '
          'with ${child.chancesRemaining} open '
          '${child.chancesRemaining == 1 ? 'box' : 'boxes'}.',
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Keep Celebrating'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              if (!context.mounted) {
                return;
              }
              final allowed = await _ensureAuthorized(
                context,
                ref,
                title: 'Reset Chart',
              );
              if (!allowed || !context.mounted) {
                return;
              }
              await ref
                  .read(chartControllerProvider.notifier)
                  .resetChart(child.id);
            },
            child: const Text('Start Fresh'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmReset(
    BuildContext context,
    WidgetRef ref,
    ChildProfile child,
  ) async {
    if (child.currentXCount == 0 && !child.prizeClaimedThisCycle) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("${child.name}'s chart is already clear.")),
      );
      return;
    }

    final shouldReset = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Start a fresh chart?'),
        content: Text(
          "This will clear ${child.name}'s X marks back to 0 so everyone can start fresh.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset Chart'),
          ),
        ],
      ),
    );

    if (shouldReset == true && context.mounted) {
      final allowed = await _ensureAuthorized(
        context,
        ref,
        title: 'Reset Chart',
      );
      if (!allowed || !context.mounted) {
        return;
      }
      await ref.read(chartControllerProvider.notifier).resetChart(child.id);
    }
  }

  Future<void> _handleEditNote(
    BuildContext context,
    WidgetRef ref,
    ChildProfile child,
    int markIndex,
  ) async {
    if (markIndex < 0 || markIndex >= child.xMarks.length) {
      return;
    }
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _EditXMarkNoteDialog(
        markNumber: markIndex + 1,
        initialNote: child.xMarks[markIndex].note ?? '',
      ),
    );

    if (result != null && context.mounted) {
      await ref
          .read(chartControllerProvider.notifier)
          .updateXMarkNote(child.id, markIndex: markIndex, note: result);
    }
  }
}

class _EditXMarkNoteDialog extends StatefulWidget {
  const _EditXMarkNoteDialog({
    required this.markNumber,
    required this.initialNote,
  });

  final int markNumber;
  final String initialNote;

  @override
  State<_EditXMarkNoteDialog> createState() => _EditXMarkNoteDialogState();
}

class _EditXMarkNoteDialogState extends State<_EditXMarkNoteDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialNote);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Note for X${widget.markNumber}'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: XMark.maxNoteLength,
        maxLines: 3,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(
          hintText: "e.g. Didn't listen at dinner",
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Save Note'),
        ),
      ],
    );
  }
}

class _ActiveChartBody extends StatelessWidget {
  const _ActiveChartBody({
    required this.profiles,
    required this.activeChild,
    required this.activePrize,
    required this.activePeriod,
    required this.availablePeriods,
    required this.otherActivePrizes,
    required this.onPeriodChanged,
    required this.onSelectChild,
    required this.onAddChild,
    required this.onEditChild,
    required this.onPlaceX,
    required this.onEditNote,
    required this.onUndoX,
    required this.onClaimPrize,
    required this.onResetChart,
  });

  final List<ChildProfile> profiles;
  final ChildProfile activeChild;
  final PrizeConfig activePrize;
  final PrizePeriod activePeriod;
  final Set<PrizePeriod> availablePeriods;
  final List<PrizeConfig> otherActivePrizes;
  final ValueChanged<PrizePeriod> onPeriodChanged;
  final ValueChanged<String> onSelectChild;
  final VoidCallback onAddChild;
  final VoidCallback onEditChild;
  final VoidCallback onPlaceX;
  final ValueChanged<int> onEditNote;
  final VoidCallback onUndoX;
  final VoidCallback onClaimPrize;
  final VoidCallback onResetChart;

  @override
  Widget build(BuildContext context) {
    final prizeWidget = PrizeDisplay(
      prize: activePrize,
      statusHeadline: activeChild.statusHeadline,
      statusMessage: activeChild.statusMessage,
      isLost: activeChild.hasReachedLimit,
      isClaimed: activeChild.prizeClaimedThisCycle,
      chancesRemaining: activeChild.chancesRemaining,
      resetLabel: activeChild.resetFrequency.label,
      prizesEarned: activeChild.prizesEarned,
      activePeriod: activePeriod,
      availablePeriods: availablePeriods,
      otherActivePrizes: otherActivePrizes,
      onPeriodChanged: onPeriodChanged,
      onEditPrize: onEditChild,
    );

    final chartWidget = MercyChartWidget(
      currentXCount: activeChild.currentXCount,
      xMarks: activeChild.xMarks,
      isClaimed: activeChild.prizeClaimedThisCycle,
      onTapNextEmpty:
          activeChild.hasReachedLimit || activeChild.prizeClaimedThisCycle
          ? null
          : onPlaceX,
      onTapLastFilled:
          activeChild.currentXCount > 0 && !activeChild.prizeClaimedThisCycle
          ? onUndoX
          : null,
      onEditNote: activeChild.prizeClaimedThisCycle ? null : onEditNote,
    );

    final actionsWidget = _ActionPanel(
      child: activeChild,
      onPlaceX: onPlaceX,
      onUndoX: onUndoX,
      onClaimPrize: onClaimPrize,
      onResetChart: onResetChart,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide =
            constraints.maxWidth >= ChartScreen._wideLayoutBreakpoint;

        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: isWide ? 1080 : 620),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ChildSwitcherBar(
                    profiles: profiles,
                    activeChildId: activeChild.id,
                    onSelectChild: onSelectChild,
                    onAddChild: onAddChild,
                  ),
                  const SizedBox(height: 18),
                  if (isWide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              prizeWidget,
                              const SizedBox(height: 14),
                              _CalmReminderStrip(
                                totalXsPlaced: activeChild.totalXsPlaced,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 22),
                        Expanded(
                          flex: 6,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              chartWidget,
                              const SizedBox(height: 16),
                              actionsWidget,
                            ],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    prizeWidget,
                    const SizedBox(height: 16),
                    chartWidget,
                    const SizedBox(height: 16),
                    actionsWidget,
                    const SizedBox(height: 14),
                    _CalmReminderStrip(
                      totalXsPlaced: activeChild.totalXsPlaced,
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ActionPanel extends StatelessWidget {
  const _ActionPanel({
    required this.child,
    required this.onPlaceX,
    required this.onUndoX,
    required this.onClaimPrize,
    required this.onResetChart,
  });

  final ChildProfile child;
  final VoidCallback onPlaceX;
  final VoidCallback onUndoX;
  final VoidCallback onClaimPrize;
  final VoidCallback onResetChart;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final canPlaceX = !child.hasReachedLimit && !child.prizeClaimedThisCycle;
    final canUndo = child.currentXCount > 0 && !child.prizeClaimedThisCycle;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 3,
              child: FilledButton.icon(
                onPressed: canPlaceX ? onPlaceX : null,
                icon: const Icon(Icons.close_rounded),
                label: const Text('Place X'),
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.error,
                  foregroundColor: colorScheme.onError,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: OutlinedButton.icon(
                onPressed: canUndo ? onUndoX : null,
                icon: const Icon(Icons.undo_rounded),
                label: const Text('Undo'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (child.canEarnPrize)
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  onPressed: onClaimPrize,
                  icon: const Icon(Icons.celebration_rounded),
                  label: const Text('Earn Prize'),
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                  ),
                ),
              )
            else
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  onPressed: onResetChart,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Start Fresh'),
                ),
              ),
            if (child.canEarnPrize) ...[
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: onResetChart,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Reset'),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _CalmReminderStrip extends StatelessWidget {
  const _CalmReminderStrip({required this.totalXsPlaced});

  final int totalXsPlaced;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Icon(Icons.spa_outlined, size: 20, color: colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Calm reminder: place an X gently and matter-of-factly — focus on choices, not anger.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '$totalXsPlaced total',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyWelcomeView extends StatelessWidget {
  const _EmptyWelcomeView({
    required this.onCreateProfile,
    required this.onCreateSample,
    required this.onOpenAccount,
  });

  final VoidCallback onCreateProfile;
  final VoidCallback onCreateSample;
  final VoidCallback onOpenAccount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: const Text('🎯', style: TextStyle(fontSize: 42)),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    'Welcome to Mercy Chart',
                    style: theme.textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'A calm, positive way to encourage listening and good choices. '
                    'Three boxes give clear boundaries: avoid 3 Xs to earn the prize.',
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: onCreateProfile,
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Set Up Your First Chart'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: onCreateSample,
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('Start With Sample Chart'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: onOpenAccount,
                    icon: const Icon(Icons.account_circle_outlined),
                    label: const Text('Sign In / Create Account'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/services/auth_service.dart';

import '../../../../domain/presets.dart';
import '../../../../domain/services/family_service.dart';
import '../../../../domain/services/pin_service.dart';
import '../../../core/state/auth_controller.dart';
import '../../../core/state/chart_controller.dart';
import '../../../core/state/family_controller.dart';
import '../../auth/views/auth_screen.dart';
import '../../family/views/invite_accept_screen.dart';
import '../../setup/views/setup_screen.dart';
import '../widgets/pin_widgets.dart';

/// App settings screen for managing child profiles, appearance, parental PIN,
/// resets, and reviewing the calm parenting principles behind Mercy Chart.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _unlocked = false;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chartControllerProvider);
    final authState = ref.watch(authControllerProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final requiresPin = state.hasPin && !_unlocked;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (state.hasPin && _unlocked)
            IconButton(
              onPressed: () => setState(() => _unlocked = false),
              tooltip: 'Lock settings',
              icon: const Icon(Icons.lock_outline_rounded),
            ),
        ],
      ),
      body: SafeArea(
        child: requiresPin
            ? Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: PinEntryWidget(
                          title: 'Parent PIN',
                          subtitle: 'Enter your 4-digit PIN to open settings.',
                          onForgotPin: _handleForgotPin,
                          onComplete: (pin) {
                            final valid = ref
                                .read(chartControllerProvider.notifier)
                                .verifyPin(pin);
                            if (valid) {
                              setState(() => _unlocked = true);
                            }
                            return valid;
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    children: [
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Text(
                                    'Children',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  const Spacer(),
                                  TextButton.icon(
                                    onPressed: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => const SetupScreen(),
                                        ),
                                      );
                                    },
                                    icon: const Icon(Icons.add_rounded),
                                    label: const Text('Add'),
                                  ),
                                ],
                              ),
                              if (state.profiles.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Text(
                                    'No child profiles yet. Tap Add to create your first chart.',
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                )
                              else
                                for (final profile in state.profiles) ...[
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: CircleAvatar(
                                      backgroundColor: profile.avatarColor
                                          .withValues(alpha: 0.18),
                                      child: Text(
                                        profile.avatarEmoji,
                                        style: const TextStyle(fontSize: 20),
                                      ),
                                    ),
                                    title: Text(
                                      profile.name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      profile.activePrizes.length > 1
                                          ? '${profile.prize.emoji} ${profile.prize.name} '
                                                '(+${profile.activePrizes.length - 1} more) · '
                                                '${profile.currentXCount}/3 Xs · '
                                                '${profile.prizesEarned} earned'
                                          : '${profile.prize.emoji} ${profile.prize.name} · '
                                                '${profile.currentXCount}/3 Xs · '
                                                '${profile.prizesEarned} earned',
                                    ),
                                    trailing: const Icon(
                                      Icons.chevron_right_rounded,
                                    ),
                                    onTap: () {
                                      Navigator.of(context).push(
                                        MaterialPageRoute<void>(
                                          builder: (_) => SetupScreen(
                                            existingProfile: profile,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              if (state.profiles.isNotEmpty) ...[
                                const Divider(height: 24),
                                OutlinedButton.icon(
                                  onPressed: () => _confirmResetAll(context),
                                  icon: const Icon(Icons.restart_alt_rounded),
                                  label: const Text('Reset All Charts'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    state.hasPin
                                        ? Icons.lock_rounded
                                        : Icons.lock_open_rounded,
                                    color: state.hasPin
                                        ? colorScheme.primary
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Parental PIN',
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                state.hasPin
                                    ? 'Settings, chart edits, and resets require your 4-digit PIN.'
                                    : 'Add a 4-digit PIN so children cannot reset the chart or change prizes.',
                                style: theme.textTheme.bodyMedium,
                              ),
                              const SizedBox(height: 14),
                              if (!state.hasPin)
                                FilledButton.icon(
                                  onPressed: _handleSetPin,
                                  icon: const Icon(Icons.pin_outlined),
                                  label: const Text('Set 4-Digit PIN'),
                                )
                              else
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    FilledButton.icon(
                                      onPressed: _handleChangePin,
                                      icon: const Icon(Icons.edit_outlined),
                                      label: const Text('Change PIN'),
                                    ),
                                    OutlinedButton.icon(
                                      onPressed: _handleRemovePin,
                                      icon: const Icon(Icons.lock_open_rounded),
                                      label: const Text('Remove PIN'),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Appearance',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 14),
                              SegmentedButton<ThemeMode>(
                                segments: const [
                                  ButtonSegment(
                                    value: ThemeMode.system,
                                    icon: Icon(Icons.brightness_auto_rounded),
                                    label: Text('System'),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.light,
                                    icon: Icon(Icons.light_mode_rounded),
                                    label: Text('Light'),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.dark,
                                    icon: Icon(Icons.dark_mode_rounded),
                                    label: Text('Dark'),
                                  ),
                                ],
                                selected: {state.themeMode},
                                onSelectionChanged: (selection) {
                                  ref
                                      .read(chartControllerProvider.notifier)
                                      .updateThemeMode(selection.first);
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Core Principles',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 14),
                              for (final principle
                                  in MercyPresets.corePrinciples)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 14),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: colorScheme.primaryContainer,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Icon(
                                          principle.icon,
                                          size: 20,
                                          color: colorScheme.primary,
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              principle.title,
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              principle.body,
                                              style: theme.textTheme.bodyMedium,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    authState.isSignedIn
                                        ? Icons.verified_user_rounded
                                        : Icons.account_circle_outlined,
                                    color: authState.isSignedIn
                                        ? colorScheme.primary
                                        : colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      'Parent Account',
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              if (authState.isSignedIn) ...[
                                Text(
                                  authState.user?.email ?? '',
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Family: ${authState.family?.name ?? 'My Family'} · '
                                  '${authState.user?.provider.label ?? 'Email'} sign-in',
                                  style: theme.textTheme.bodyMedium,
                                ),
                                const SizedBox(height: 14),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    try {
                                      await ref
                                          .read(authControllerProvider.notifier)
                                          .signOut();
                                      if (context.mounted) {
                                        Navigator.of(context)
                                            .popUntil((route) => route.isFirst);
                                      }
                                    } on AuthException catch (error) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                              SnackBar(
                                                content: Text(error.message),
                                              ),
                                            );
                                      }
                                    }
                                  },
                                  icon: const Icon(Icons.logout_rounded),
                                  label: const Text('Sign Out'),
                                ),
                              ] else ...[
                                Text(
                                  'Create a parent account to back up your family chart and sync across devices.',
                                  style: theme.textTheme.bodyMedium,
                                ),
                                const SizedBox(height: 14),
                                FilledButton.icon(
                                  onPressed: () {
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => const AuthScreen(),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.login_rounded),
                                  label: const Text('Sign In / Create Account'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      const _FamilySection(),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          'Mercy Chart · Positive parenting through calm, consistent boundaries. All data is stored privately on this device.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Future<void> _handleForgotPin() async {
    final confirmed = await confirmForgotPinResetDialog(context);
    if (!confirmed || !mounted) {
      return;
    }
    final reset = await ref
        .read(chartControllerProvider.notifier)
        .resetPinToDefault();
    if (reset && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('PIN reset to default (${PinService.defaultPin}).'),
        ),
      );
    }
  }

  Future<void> _handleSetPin() async {
    final newPin = await showPinSetupDialog(context);
    if (newPin == null || !mounted) {
      return;
    }
    final saved = await ref
        .read(chartControllerProvider.notifier)
        .setPin(newPin);
    if (!mounted) {
      return;
    }
    if (saved) {
      setState(() => _unlocked = true);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Parental PIN enabled.')));
    }
  }

  Future<void> _handleChangePin() async {
    final controller = ref.read(chartControllerProvider.notifier);
    final currentPin = await showPinUnlockDialog(
      context,
      verifyPin: controller.verifyPin,
      title: 'Current PIN',
      subtitle: 'Enter your current 4-digit PIN first.',
    );
    if (currentPin == null || !mounted) {
      return;
    }
    final newPin = await showPinSetupDialog(context, title: 'New PIN');
    if (newPin == null || !mounted) {
      return;
    }
    final saved = await controller.changePin(
      currentPin: currentPin,
      newPin: newPin,
    );
    if (saved && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Parental PIN updated.')));
    }
  }

  Future<void> _handleRemovePin() async {
    final controller = ref.read(chartControllerProvider.notifier);
    final currentPin = await showPinUnlockDialog(
      context,
      verifyPin: controller.verifyPin,
      title: 'Remove PIN',
      subtitle: 'Enter your current 4-digit PIN to remove protection.',
    );
    if (currentPin == null || !mounted) {
      return;
    }
    final shouldRemove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove PIN protection?'),
        content: const Text(
          'Anyone using this device will be able to open settings, change prizes, or reset charts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove PIN'),
          ),
        ],
      ),
    );
    if (shouldRemove != true || !mounted) {
      return;
    }
    final removed = await controller.removePin(currentPin);
    if (removed && mounted) {
      setState(() => _unlocked = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Parental PIN removed.')));
    }
  }

  Future<void> _confirmResetAll(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reset all charts?'),
        content: const Text(
          'This clears X marks back to 0 for every child while keeping all profiles and earned prize counts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset All'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      await ref.read(chartControllerProvider.notifier).resetAllCharts();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('All charts reset to 0 Xs.')),
        );
      }
    }
  }
}

class _FamilySection extends ConsumerStatefulWidget {
  const _FamilySection();

  @override
  ConsumerState<_FamilySection> createState() => _FamilySectionState();
}

class _FamilySectionState extends ConsumerState<_FamilySection> {
  bool _busy = false;

  static const _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${_monthNames[local.month - 1]} ${local.day}, ${local.year}';
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final familyState = ref.watch(familyControllerProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final family = familyState.family;

    return Card(
      key: const ValueKey('family_section'),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.home_work_rounded, color: colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Your Family',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (family != null)
                        Text(
                          family.name,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                if (family != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      familyState.isOwner ? 'Owner' : 'Member',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (!authState.isSignedIn) ...[
              Text(
                'Sign in to create a family, invite your partner, and keep charts synced.',
                style: theme.textTheme.bodyMedium,
              ),
            ] else if (family == null) ...[
              Text(
                'No family is linked to this account yet.',
                style: theme.textTheme.bodyMedium,
              ),
            ] else ...[
              AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final member in familyState.members)
                      _buildMemberRow(member, familyState.isOwner, theme),
                  ],
                ),
              ),
              if (familyState.isOwner && !familyState.hasOtherMembers) ...[
                const SizedBox(height: 8),
                Text(
                  'No one else has access yet. Invite your partner to share the charts.',
                  key: const ValueKey('family_empty_members_message'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (familyState.isOwner && !familyState.hasOtherMembers) ...[
                const SizedBox(height: 14),
                if (familyState.activeInvite == null)
                  FilledButton.icon(
                    key: const ValueKey('invite_partner_button'),
                    onPressed: _busy ? null : _createInvite,
                    icon: const Icon(Icons.person_add_alt_1_rounded),
                    label: const Text('Invite Partner'),
                  )
                else
                  _buildPendingInvite(
                    familyState.activeInvite!,
                    family.name,
                    theme,
                    colorScheme,
                  ),
              ],
              const SizedBox(height: 14),
              OutlinedButton.icon(
                key: const ValueKey('join_family_code_button'),
                onPressed: _openAcceptInvite,
                icon: const Icon(Icons.group_add_outlined),
                label: const Text('Join a Family with Code'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMemberRow(
    FamilyMemberView member,
    bool viewerIsOwner,
    ThemeData theme,
  ) {
    final colorScheme = theme.colorScheme;
    return Padding(
      key: ValueKey('family_member_${member.userId}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: colorScheme.primaryContainer,
            child: Text(
              member.avatarInitial,
              style: TextStyle(
                color: colorScheme.onPrimaryContainer,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member.displayName,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (member.email.isNotEmpty)
                  Text(
                    member.email,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: member.isOwner
                  ? colorScheme.primaryContainer
                  : colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              member.roleLabel,
              style: theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: member.isOwner
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSecondaryContainer,
              ),
            ),
          ),
          if (viewerIsOwner && !member.isOwner)
            TextButton(
              key: ValueKey('remove_member_${member.userId}'),
              onPressed: _busy ? null : () => _confirmRemoveMember(member),
              style: TextButton.styleFrom(foregroundColor: colorScheme.error),
              child: const Text('Remove'),
            ),
        ],
      ),
    );
  }

  Widget _buildPendingInvite(
    FamilyInvite invite,
    String familyName,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Invite pending since ${_formatDate(invite.createdAt)}. Resend or cancel.',
            key: const ValueKey('pending_invite_message'),
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          SelectableText(
            invite.code,
            key: const ValueKey('active_invite_code'),
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(height: 2),
          SelectableText(
            invite.deepLink,
            key: const ValueKey('active_invite_link'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.primary,
            ),
          ),
          const SizedBox(height: 6),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('resend_invite_button'),
                onPressed: _busy
                    ? null
                    : () => _showShareSheet(invite, familyName),
                icon: const Icon(Icons.share_rounded, size: 18),
                label: const Text('Resend'),
              ),
              TextButton(
                key: const ValueKey('cancel_invite_button'),
                onPressed: _busy ? null : _cancelInvite,
                child: const Text('Cancel Invite'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _createInvite() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      final invite = await ref
          .read(familyControllerProvider.notifier)
          .createInvite();
      if (!mounted) {
        return;
      }
      setState(() => _busy = false);
      await _showShareSheet(
        invite,
        ref.read(familyControllerProvider).family?.name ?? 'My Family',
      );
    } on FamilyException catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        _showSnack(error.message);
      }
    } on Object {
      if (mounted) {
        setState(() => _busy = false);
        _showSnack('Could not create an invite. Try again.');
      }
    }
  }

  Future<void> _cancelInvite() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(familyControllerProvider.notifier).cancelInvite();
      if (mounted) {
        setState(() => _busy = false);
        _showSnack('Invite cancelled.');
      }
    } on Object {
      if (mounted) {
        setState(() => _busy = false);
        _showSnack('Could not cancel the invite. Try again.');
      }
    }
  }

  Future<void> _showShareSheet(FamilyInvite invite, String familyName) async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Share Invite',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 6),
                Text(
                  'Invite your partner to $familyName on Mercy Chart.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    children: [
                      SelectableText(
                        invite.code,
                        key: const ValueKey('invite_share_code'),
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        invite.deepLink,
                        key: const ValueKey('invite_share_link'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'This invite expires in 7 days. Only one active invite at a time.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('share_copy_link_button'),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        _copyLink(invite);
                      },
                      icon: const Icon(Icons.link_rounded, size: 18),
                      label: const Text('Copy Link'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('share_email_button'),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        _shareViaEmail(invite, familyName);
                      },
                      icon: const Icon(Icons.email_outlined, size: 18),
                      label: const Text('Email'),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('share_messages_button'),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        _shareViaMessages(invite, familyName);
                      },
                      icon: const Icon(Icons.sms_outlined, size: 18),
                      label: const Text('Messages'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _copyLink(FamilyInvite invite) {
    Clipboard.setData(ClipboardData(text: invite.deepLink));
    if (mounted) {
      _showSnack('Invite link copied.');
    }
  }

  void _shareViaEmail(FamilyInvite invite, String familyName) {
    final mailto = FamilyService.mailtoLink(invite, familyName: familyName);
    Clipboard.setData(ClipboardData(text: mailto));
    if (mounted) {
      _showSnack('Email invite ready: $mailto');
    }
  }

  void _shareViaMessages(FamilyInvite invite, String familyName) {
    final message =
        'Join $familyName on Mercy Chart! Use code ${invite.code} or open ${invite.deepLink}';
    Clipboard.setData(ClipboardData(text: message));
    if (mounted) {
      _showSnack('Invite message copied.');
    }
  }

  Future<void> _confirmRemoveMember(FamilyMemberView member) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${member.displayName}?'),
        content: Text(
          'Remove ${member.displayName} from your family? They will lose access to all children and charts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('confirm_remove_member_button'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(familyControllerProvider.notifier)
          .removeMember(member.userId);
      if (mounted) {
        setState(() => _busy = false);
        _showSnack('${member.displayName} removed from family');
      }
    } on FamilyException catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        _showSnack(error.message);
      }
    } on Object {
      if (mounted) {
        setState(() => _busy = false);
        _showSnack('Could not remove member. Try again.');
      }
    }
  }

  void _openAcceptInvite() {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const InviteAcceptScreen()));
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/services/family_service.dart';
import '../../../core/state/auth_controller.dart';
import '../../../core/state/family_controller.dart';
import '../../auth/views/auth_screen.dart';
import '../../chart/views/chart_screen.dart';

/// Screen for accepting a family invite by code or `mercychart://invite/CODE`
/// deep link.
class InviteAcceptScreen extends ConsumerStatefulWidget {
  const InviteAcceptScreen({super.key, this.initialCode});

  /// Pre-filled invite code (or full deep link).
  final String? initialCode;

  /// Parses a `mercychart://invite/CODE` link into its invite code.
  static String? codeFromDeepLink(String? link) =>
      FamilyInvite.parseCodeFromDeepLink(link);

  @override
  ConsumerState<InviteAcceptScreen> createState() => _InviteAcceptScreenState();
}

class _InviteAcceptScreenState extends ConsumerState<InviteAcceptScreen>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _codeController;
  late final AnimationController _confettiController;

  bool _busy = false;
  bool _joined = false;
  String? _errorMessage;
  String? _joinedFamilyName;

  @override
  void initState() {
    super.initState();
    final raw = widget.initialCode ?? '';
    final parsed =
        InviteAcceptScreen.codeFromDeepLink(raw) ??
        (raw.trim().length == FamilyInvite.codeLength ? raw.trim() : raw);
    _codeController = TextEditingController(text: parsed.toUpperCase());
    _confettiController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _codeController.addListener(_onCodeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _refreshPreview();
      }
    });
  }

  @override
  void dispose() {
    _codeController.removeListener(_onCodeChanged);
    _codeController.dispose();
    _confettiController.dispose();
    super.dispose();
  }

  void _onCodeChanged() {
    if (_errorMessage != null && !_busy) {
      setState(() => _errorMessage = null);
    }
  }

  InvitePreview get _preview =>
      ref.read(familyServiceProvider).previewInvite(_codeController.text);

  void _refreshPreview() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_joined) {
      return _buildSuccess(theme, colorScheme);
    }

    final preview = _preview;
    final familyLabel = preview.isValid ? preview.familyName : 'A family';

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Family Invite',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(
                          Icons.family_restroom_rounded,
                          color: colorScheme.primary,
                          size: 28,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Join $familyLabel',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Enter your invite code to access the family charts.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      if (!authState.isSignedIn) ...[
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Sign in or create an account first, then accept the invite.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 12),
                              FilledButton.icon(
                                key: const ValueKey('invite_sign_in_button'),
                                onPressed: _openAuth,
                                icon: const Icon(Icons.login_rounded),
                                label: const Text('Sign In / Create Account'),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      TextField(
                        key: const ValueKey('invite_code_field'),
                        controller: _codeController,
                        enabled: !_busy,
                        textCapitalization: TextCapitalization.characters,
                        maxLength: FamilyInvite.codeLength,
                        decoration: const InputDecoration(
                          labelText: 'Invite code',
                          prefixIcon: Icon(Icons.confirmation_number_outlined),
                          counterText: '',
                        ),
                        onSubmitted: (_) => _accept(),
                      ),
                      if (preview.errorMessage != null &&
                          _codeController.text.trim().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          preview.errorMessage!,
                          key: const ValueKey('invite_error_message'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      if (_errorMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _errorMessage!,
                          key: const ValueKey('invite_error_message'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        key: const ValueKey('invite_join_button'),
                        onPressed: _busy || !authState.isSignedIn
                            ? null
                            : _accept,
                        icon: _busy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.group_add_rounded),
                        label: const Text('Join Family'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuccess(ThemeData theme, ColorScheme colorScheme) {
    return Scaffold(
      body: SafeArea(
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedBuilder(
              animation: _confettiController,
              builder: (context, _) {
                return IgnorePointer(
                  child: CustomPaint(
                    key: const ValueKey('invite_confetti'),
                    painter: _ConfettiPainter(
                      progress: _confettiController.value,
                    ),
                    size: Size.infinite,
                  ),
                );
              },
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 88,
                      height: 88,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.celebration_rounded,
                        size: 44,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      "You've joined ${_joinedFamilyName ?? 'the family'}!",
                      key: const ValueKey('invite_joined_message'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'You can now manage the children and charts together.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      key: const ValueKey('invite_continue_button'),
                      onPressed: _goToChart,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: const Text('Go to Chart'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openAuth() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AuthScreen(
          pendingInviteCode: _codeController.text.trim().toUpperCase(),
        ),
      ),
    );
  }

  Future<void> _accept() async {
    if (_busy) {
      return;
    }
    final authState = ref.read(authControllerProvider);
    if (!authState.isSignedIn) {
      _openAuth();
      return;
    }
    final code = _codeController.text.trim().toUpperCase();
    if (code.length != FamilyInvite.codeLength) {
      setState(() => _errorMessage = 'Enter the 8-character invite code.');
      return;
    }
    setState(() {
      _busy = true;
      _errorMessage = null;
    });
    try {
      final member = await ref
          .read(familyControllerProvider.notifier)
          .acceptInvite(code);
      final family = ref
          .read(familyServiceProvider)
          .findFamily(member.familyId);
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _joined = true;
        _joinedFamilyName = family?.name ?? 'the family';
      });
      _confettiController.forward(from: 0);
    } on FamilyException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _errorMessage = error.message;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _errorMessage = 'Something went wrong. Try again.';
        });
      }
    }
  }

  void _goToChart() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const ChartScreen()),
      (route) => false,
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  const _ConfettiPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) {
      return;
    }
    final random = math.Random(42);
    final colors = <Color>[
      const Color(0xFFE09132),
      const Color(0xFF2D7D6F),
      const Color(0xFFD45B7A),
      const Color(0xFF5B7FD4),
      const Color(0xFFB58B2A),
    ];
    for (var i = 0; i < 48; i++) {
      final startX = random.nextDouble() * size.width;
      final delay = random.nextDouble() * 0.35;
      final local = ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
      if (local <= 0) {
        continue;
      }
      final speed = 0.6 + random.nextDouble() * 0.8;
      final y = -20 + local * (size.height + 60) * speed;
      final drift = math.sin(local * math.pi * 3 + i) * 32;
      final paint = Paint()
        ..color = colors[i % colors.length].withValues(
          alpha: (1 - local).clamp(0.0, 1.0),
        );
      final rect = Rect.fromCenter(
        center: Offset(startX + drift, y),
        width: 6 + random.nextDouble() * 5,
        height: 10 + random.nextDouble() * 6,
      );
      canvas.save();
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.rotate(local * math.pi * 4 + i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: rect.width,
            height: rect.height,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

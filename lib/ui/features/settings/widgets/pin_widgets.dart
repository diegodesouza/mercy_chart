import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/services/pin_service.dart';

/// Tactile 4-digit PIN entry keypad with calm, non-spammy inline feedback.
class PinEntryWidget extends StatefulWidget {
  const PinEntryWidget({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onComplete,
    this.errorText,
    this.onForgotPin,
    this.compact = false,
  });

  final String title;
  final String subtitle;

  /// Called automatically once 4 digits are entered. Return `false` to shake
  /// the indicators, clear the digits, and show `"Try again"` for retry.
  final bool Function(String pin) onComplete;
  final String? errorText;
  final VoidCallback? onForgotPin;
  final bool compact;

  @override
  State<PinEntryWidget> createState() => _PinEntryWidgetState();
}

class _PinEntryWidgetState extends State<PinEntryWidget>
    with SingleTickerProviderStateMixin {
  String _digits = '';
  String? _localError;
  final FocusNode _focusNode = FocusNode();
  late final AnimationController _shakeController;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
  }

  @override
  void didUpdateWidget(PinEntryWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.title != oldWidget.title ||
        widget.subtitle != oldWidget.subtitle) {
      _digits = '';
      _localError = null;
      _shakeController.reset();
    }
  }

  @override
  void dispose() {
    _shakeController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onDigit(String digit) {
    if (_digits.length >= PinService.pinLength) {
      return;
    }
    setState(() {
      _digits += digit;
      if (_localError != null) {
        _localError = null;
      }
    });

    if (_digits.length == PinService.pinLength) {
      final entered = _digits;
      final accepted = widget.onComplete(entered);
      if (!accepted && mounted) {
        _shakeController.forward(from: 0);
        setState(() {
          _digits = '';
          _localError = widget.errorText ?? 'Try again';
        });
      }
    }
  }

  void _onBackspace() {
    if (_digits.isEmpty) {
      return;
    }
    setState(() {
      _digits = _digits.substring(0, _digits.length - 1);
      _localError = null;
    });
  }

  void _onClear() {
    if (_digits.isEmpty && _localError == null) {
      return;
    }
    setState(() {
      _digits = '';
      _localError = null;
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _onBackspace();
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null &&
        character.length == 1 &&
        character.codeUnitAt(0) >= 48 &&
        character.codeUnitAt(0) <= 57) {
      _onDigit(character);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final keyHeight = widget.compact ? 48.0 : 58.0;
    final keyWidth = widget.compact ? 64.0 : 76.0;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: widget.compact ? 48 : 60,
            height: widget.compact ? 48 : 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(
              Icons.lock_outline_rounded,
              size: widget.compact ? 24 : 30,
              color: colorScheme.primary,
            ),
          ),
          SizedBox(height: widget.compact ? 12 : 16),
          Text(
            widget.title,
            style: widget.compact
                ? theme.textTheme.titleLarge
                : theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            widget.subtitle,
            style: theme.textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: widget.compact ? 16 : 22),
          Semantics(
            label:
                '${_digits.length} of ${PinService.pinLength} digits entered',
            child: AnimatedBuilder(
              animation: _shakeController,
              builder: (context, child) {
                final t = _shakeController.value;
                final offsetX = math.sin(t * math.pi * 6) * (1.0 - t) * 14.0;
                return Transform.translate(
                  key: const ValueKey('pin_dots_shake'),
                  offset: Offset(offsetX, 0),
                  child: child,
                );
              },
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < PinService.pinLength; i++) ...[
                    if (i > 0) const SizedBox(width: 14),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: i == _digits.length && _localError == null
                          ? 20
                          : 18,
                      height: i == _digits.length && _localError == null
                          ? 20
                          : 18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: i < _digits.length
                            ? colorScheme.primary
                            : Colors.transparent,
                        border: Border.all(
                          color: _localError != null
                              ? colorScheme.error
                              : i <= _digits.length
                              ? colorScheme.primary
                              : colorScheme.outline,
                          width: i == _digits.length && _localError == null
                              ? 2.5
                              : 2,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 22,
            child: Center(
              child: _localError == null
                  ? null
                  : Text(
                      _localError!,
                      key: const ValueKey('pin_error_message'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.error,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
          SizedBox(height: widget.compact ? 10 : 14),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildRow(['1', '2', '3'], keyWidth, keyHeight),
              const SizedBox(height: 10),
              _buildRow(['4', '5', '6'], keyWidth, keyHeight),
              const SizedBox(height: 10),
              _buildRow(['7', '8', '9'], keyWidth, keyHeight),
              const SizedBox(height: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: keyWidth,
                    height: keyHeight,
                    child: TextButton(
                      onPressed: _digits.isEmpty ? null : _onClear,
                      child: const Text('Clear'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _DigitKey(
                    label: '0',
                    width: keyWidth,
                    height: keyHeight,
                    onTap: () => _onDigit('0'),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: keyWidth,
                    height: keyHeight,
                    child: IconButton(
                      onPressed: _digits.isEmpty ? null : _onBackspace,
                      tooltip: 'Backspace',
                      icon: const Icon(Icons.backspace_outlined),
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (widget.onForgotPin != null) ...[
            SizedBox(height: widget.compact ? 8 : 12),
            TextButton(
              onPressed: widget.onForgotPin,
              child: const Text('Forgot PIN?'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRow(List<String> digits, double width, double height) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < digits.length; i++) ...[
          if (i > 0) const SizedBox(width: 12),
          _DigitKey(
            label: digits[i],
            width: width,
            height: height,
            onTap: () => _onDigit(digits[i]),
          ),
        ],
      ],
    );
  }
}

class _DigitKey extends StatelessWidget {
  const _DigitKey({
    required this.label,
    required this.width,
    required this.height,
    required this.onTap,
  });

  final String label;
  final double width;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Center(
            child: Text(
              label,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Prompts the parent to confirm resetting a forgotten PIN to [PinService.defaultPin].
Future<bool> confirmForgotPinResetDialog(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Reset PIN to default?'),
      content: const Text(
        'This will reset your parental PIN to the default (${PinService.defaultPin}). '
        'You can change it again once unlocked.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Reset to 1234'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Prompts the parent to enter the current 4-digit PIN before protected actions.
///
/// Returns the verified 4-digit PIN string when accepted, or `null` if cancelled.
Future<String?> showPinUnlockDialog(
  BuildContext context, {
  required bool Function(String pin) verifyPin,
  String title = 'Enter Parent PIN',
  String subtitle = 'Enter your 4-digit PIN to continue.',
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      content: SingleChildScrollView(
        child: PinEntryWidget(
          title: title,
          subtitle: subtitle,
          compact: true,
          onComplete: (pin) {
            final valid = verifyPin(pin);
            if (valid) {
              Navigator.of(dialogContext).pop(pin);
            }
            return valid;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(null),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}

/// Prompts the parent to create and confirm a new 4-digit PIN.
Future<String?> showPinSetupDialog(
  BuildContext context, {
  String title = 'Set Parent PIN',
}) {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => _ConfirmNewPinDialog(title: title),
  );
}

class _ConfirmNewPinDialog extends StatefulWidget {
  const _ConfirmNewPinDialog({required this.title});

  final String title;

  @override
  State<_ConfirmNewPinDialog> createState() => _ConfirmNewPinDialogState();
}

class _ConfirmNewPinDialogState extends State<_ConfirmNewPinDialog> {
  String? _firstPin;

  @override
  Widget build(BuildContext context) {
    final confirming = _firstPin != null;
    return AlertDialog(
      content: SingleChildScrollView(
        child: PinEntryWidget(
          key: ValueKey(confirming),
          title: confirming ? 'Confirm PIN' : widget.title,
          subtitle: confirming
              ? 'Re-enter the same 4 digits to confirm.'
              : 'Choose a 4-digit PIN to protect settings.',
          compact: true,
          onComplete: (pin) {
            if (!confirming) {
              setState(() => _firstPin = pin);
              return true;
            }
            if (pin == _firstPin) {
              Navigator.of(context).pop(pin);
              return true;
            }
            return false;
          },
        ),
      ),
      actions: [
        if (confirming)
          TextButton(
            onPressed: () => setState(() => _firstPin = null),
            child: const Text('Start Over'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

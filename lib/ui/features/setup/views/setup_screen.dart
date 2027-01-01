import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../domain/models/child_profile.dart';
import '../../../../domain/models/prize_config.dart';
import '../../../../domain/models/reset_frequency.dart';
import '../../../../domain/presets.dart';
import '../../../core/state/chart_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../chart/widgets/prize_display.dart';

/// Form screen for creating or editing a child profile and its prizes.
class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key, this.existingProfile});

  final ChildProfile? existingProfile;

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  static const _uuid = Uuid();

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _childNameController;
  late final TextEditingController _prizeNameController;

  late String _avatarEmoji;
  late int _avatarColorValue;
  late ResetFrequency _resetFrequency;
  late List<PrizeConfig> _prizes;
  int _selectedPrizeIndex = 0;

  bool get _isEditing => widget.existingProfile != null;

  PrizeConfig get _currentPrize => _prizes[_selectedPrizeIndex];

  @override
  void initState() {
    super.initState();
    final existing = widget.existingProfile;
    _childNameController = TextEditingController(text: existing?.name ?? '');
    _avatarEmoji = existing?.avatarEmoji ?? MercyPresets.avatarEmojis.first;
    _avatarColorValue =
        existing?.avatarColorValue ?? AppColors.paletteChoices.first;
    _resetFrequency = existing?.resetFrequency ?? ResetFrequency.daily;
    _prizes = existing != null
        ? List<PrizeConfig>.from(existing.prizes)
        : [
            PrizeConfig(
              id: _uuid.v4(),
              name: 'Ice cream treat',
              emoji: MercyPresets.prizeEmojis.first,
              category: PrizeCategory.treat,
              colorValue: AppColors.paletteChoices[2],
              period: PrizePeriod.daily,
              isActive: true,
            ),
          ];
    _prizeNameController = TextEditingController(text: _currentPrize.name);
  }

  @override
  void dispose() {
    _childNameController.dispose();
    _prizeNameController.dispose();
    super.dispose();
  }

  void _updateCurrentPrize(PrizeConfig updated) {
    setState(() {
      _prizes[_selectedPrizeIndex] = updated;
    });
  }

  void _selectPrize(int index) {
    if (index == _selectedPrizeIndex || index < 0 || index >= _prizes.length) {
      return;
    }
    setState(() {
      _selectedPrizeIndex = index;
      _prizeNameController.text = _prizes[index].name;
    });
  }

  void _addAnotherPrize() {
    final hasDaily = _prizes.any((prize) => prize.period == PrizePeriod.daily);
    final nextPeriod = hasDaily ? PrizePeriod.weekly : PrizePeriod.daily;
    final suggestion = nextPeriod == PrizePeriod.weekly
        ? MercyPresets.quickPrizeIdeas[2]
        : MercyPresets.quickPrizeIdeas.first;
    final newPrize = suggestion.copyWith(
      id: _uuid.v4(),
      period: nextPeriod,
      isActive: true,
    );

    setState(() {
      _prizes.add(newPrize);
      _selectedPrizeIndex = _prizes.length - 1;
      _prizeNameController.text = newPrize.name;
    });
  }

  void _removePrizeAt(int index) {
    if (_prizes.length <= 1) {
      return;
    }
    setState(() {
      _prizes.removeAt(index);
      if (_selectedPrizeIndex >= _prizes.length) {
        _selectedPrizeIndex = _prizes.length - 1;
      }
      _prizeNameController.text = _currentPrize.name;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final previewPrize = _currentPrize.copyWith(
      name: _prizeNameController.text.trim().isEmpty
          ? 'Your prize'
          : _prizeNameController.text.trim(),
    );
    final activeCount = _prizes.where((prize) => prize.isActive).length;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isEditing ? 'Edit Chart' : 'New Mercy Chart',
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          if (_isEditing)
            IconButton(
              onPressed: _confirmDelete,
              tooltip: 'Delete profile',
              icon: Icon(
                Icons.delete_outline_rounded,
                color: colorScheme.error,
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  PrizeDisplay(
                    prize: previewPrize,
                    statusHeadline: 'Preview · All 3 chances open',
                    statusMessage: _childNameController.text.trim().isEmpty
                        ? 'Your child will work toward this prize.'
                        : '${_childNameController.text.trim()} works toward this prize.',
                    compact: true,
                  ),
                  const SizedBox(height: 22),
                  _SectionCard(
                    title: 'Child Profile',
                    children: [
                      TextFormField(
                        controller: _childNameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: "Child's name",
                          hintText: 'e.g. Maya',
                          prefixIcon: Icon(Icons.child_care_rounded),
                        ),
                        onChanged: (_) => setState(() {}),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter a name.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 18),
                      Text('Avatar', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 10),
                      _EmojiPicker(
                        emojis: MercyPresets.avatarEmojis,
                        selectedEmoji: _avatarEmoji,
                        accentColor: Color(_avatarColorValue),
                        onSelected: (emoji) =>
                            setState(() => _avatarEmoji = emoji),
                      ),
                      const SizedBox(height: 16),
                      Text('Profile color', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 10),
                      _ColorPalettePicker(
                        selectedColorValue: _avatarColorValue,
                        onSelected: (color) =>
                            setState(() => _avatarColorValue = color),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: 'Prizes ($activeCount active)',
                    children: [
                      for (var index = 0; index < _prizes.length; index++) ...[
                        _PrizeListTile(
                          prize: _prizes[index],
                          isSelected: index == _selectedPrizeIndex,
                          canRemove: _prizes.length > 1,
                          onTap: () => _selectPrize(index),
                          onToggleActive: (value) {
                            setState(() {
                              _prizes[index] = _prizes[index].copyWith(
                                isActive: value,
                              );
                            });
                          },
                          onRemove: () => _removePrizeAt(index),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: _addAnotherPrize,
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: const Text('Add Another Prize'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                          ),
                        ),
                      ),
                      const Divider(height: 28),
                      Text(
                        'Editing Prize ${_selectedPrizeIndex + 1}',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Period', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: PrizePeriod.values
                            .map((period) {
                              return ChoiceChip(
                                label: Text(period.label),
                                selected: _currentPrize.period == period,
                                onSelected: (_) => _updateCurrentPrize(
                                  _currentPrize.copyWith(period: period),
                                ),
                              );
                            })
                            .toList(growable: false),
                      ),
                      const SizedBox(height: 16),
                      Text('Quick ideas', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: MercyPresets.quickPrizeIdeas
                            .map((idea) {
                              return ActionChip(
                                avatar: Text(idea.emoji),
                                label: Text(idea.name),
                                onPressed: () {
                                  _prizeNameController.text = idea.name;
                                  _updateCurrentPrize(
                                    _currentPrize.copyWith(
                                      name: idea.name,
                                      emoji: idea.emoji,
                                      category: idea.category,
                                      colorValue: idea.colorValue,
                                      period: idea.period,
                                    ),
                                  );
                                },
                              );
                            })
                            .toList(growable: false),
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _prizeNameController,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Prize name',
                          hintText: 'e.g. Park adventure',
                          prefixIcon: Icon(Icons.card_giftcard_rounded),
                        ),
                        onChanged: (value) {
                          _updateCurrentPrize(
                            _currentPrize.copyWith(name: value.trim()),
                          );
                        },
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter a prize to work toward.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 18),
                      Text('Prize icon', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 10),
                      _EmojiPicker(
                        emojis: MercyPresets.prizeEmojis,
                        selectedEmoji: _currentPrize.emoji,
                        accentColor: Color(_currentPrize.colorValue),
                        onSelected: (emoji) => _updateCurrentPrize(
                          _currentPrize.copyWith(emoji: emoji),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text('Category', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: PrizeCategory.values
                            .map((category) {
                              return ChoiceChip(
                                label: Text(category.label),
                                selected: _currentPrize.category == category,
                                onSelected: (_) => _updateCurrentPrize(
                                  _currentPrize.copyWith(category: category),
                                ),
                              );
                            })
                            .toList(growable: false),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Prize theme color',
                        style: theme.textTheme.labelLarge,
                      ),
                      const SizedBox(height: 10),
                      _ColorPalettePicker(
                        selectedColorValue: _currentPrize.colorValue,
                        onSelected: (color) => _updateCurrentPrize(
                          _currentPrize.copyWith(colorValue: color),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _SectionCard(
                    title: 'Reset Schedule',
                    children: [
                      RadioGroup<ResetFrequency>(
                        groupValue: _resetFrequency,
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _resetFrequency = value);
                          }
                        },
                        child: Column(
                          children: [
                            for (final frequency in ResetFrequency.values)
                              RadioListTile<ResetFrequency>(
                                value: frequency,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  frequency.label,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(frequency.description),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.check_rounded),
                    label: Text(_isEditing ? 'Save Changes' : 'Create Chart'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final normalizedPrizes = [
      for (var i = 0; i < _prizes.length; i++)
        i == _selectedPrizeIndex
            ? _prizes[i].copyWith(name: _prizeNameController.text.trim())
            : _prizes[i],
    ];

    final controller = ref.read(chartControllerProvider.notifier);
    final existing = widget.existingProfile;
    if (existing != null) {
      await controller.updateChild(
        existing.copyWith(
          name: _childNameController.text.trim(),
          avatarEmoji: _avatarEmoji,
          avatarColorValue: _avatarColorValue,
          prizes: normalizedPrizes,
          resetFrequency: _resetFrequency,
        ),
      );
    } else {
      final profile = await controller.addChild(
        name: _childNameController.text.trim(),
        avatarEmoji: _avatarEmoji,
        avatarColorValue: _avatarColorValue,
        prizes: normalizedPrizes,
        resetFrequency: _resetFrequency,
      );
      // Select the newly created child so it's visible on the chart screen
      if (mounted) {
        await controller.selectChild(profile.id);
      }
    }

    // Trigger a state refresh to ensure UI updates with the changes
    setState(() {});

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmDelete() async {
    final existing = widget.existingProfile;
    if (existing == null) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete ${existing.name}?'),
        content: const Text(
          'This removes the profile and its Mercy Chart progress from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      await ref.read(chartControllerProvider.notifier).deleteChild(existing.id);
      if (mounted) {
        Navigator.of(context).pop();
      }
    }
  }
}

class _PrizeListTile extends StatelessWidget {
  const _PrizeListTile({
    required this.prize,
    required this.isSelected,
    required this.canRemove,
    required this.onTap,
    required this.onToggleActive,
    required this.onRemove,
  });

  final PrizeConfig prize;
  final bool isSelected;
  final bool canRemove;
  final VoidCallback onTap;
  final ValueChanged<bool> onToggleActive;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? colorScheme.primaryContainer.withValues(alpha: 0.45)
                : colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? colorScheme.primary : colorScheme.outline,
              width: isSelected ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Text(prize.emoji, style: const TextStyle(fontSize: 22)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      prize.name.isEmpty ? 'Untitled prize' : prize.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      '${prize.period.label} · ${prize.isActive ? 'Active' : 'Paused'}',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              Switch(value: prize.isActive, onChanged: onToggleActive),
              if (canRemove)
                IconButton(
                  onPressed: onRemove,
                  tooltip: 'Remove prize',
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _EmojiPicker extends StatelessWidget {
  const _EmojiPicker({
    required this.emojis,
    required this.selectedEmoji,
    required this.accentColor,
    required this.onSelected,
  });

  final List<String> emojis;
  final String selectedEmoji;
  final Color accentColor;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: emojis
          .map((emoji) {
            final isSelected = emoji == selectedEmoji;
            return InkWell(
              onTap: () => onSelected(emoji),
              borderRadius: BorderRadius.circular(14),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isSelected
                      ? accentColor.withValues(alpha: 0.2)
                      : colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isSelected ? accentColor : colorScheme.outline,
                    width: isSelected ? 2 : 1,
                  ),
                ),
                child: Text(emoji, style: const TextStyle(fontSize: 24)),
              ),
            );
          })
          .toList(growable: false),
    );
  }
}

class _ColorPalettePicker extends StatelessWidget {
  const _ColorPalettePicker({
    required this.selectedColorValue,
    required this.onSelected,
  });

  final int selectedColorValue;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: AppColors.paletteChoices
          .map((colorValue) {
            final isSelected = colorValue == selectedColorValue;
            final color = Color(colorValue);
            return InkWell(
              onTap: () => onSelected(colorValue),
              customBorder: const CircleBorder(),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  border: Border.all(
                    color: isSelected
                        ? Theme.of(context).colorScheme.onSurface
                        : Colors.transparent,
                    width: 3,
                  ),
                ),
                child: isSelected
                    ? const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 20,
                      )
                    : null,
              ),
            );
          })
          .toList(growable: false),
    );
  }
}

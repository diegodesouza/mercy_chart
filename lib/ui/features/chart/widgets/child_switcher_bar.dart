import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/child_profile.dart';

/// Scrollable row of child profile pills for quick switching on the chart screen.
class ChildSwitcherBar extends StatelessWidget {
  const ChildSwitcherBar({
    super.key,
    required this.profiles,
    required this.activeChildId,
    required this.onSelectChild,
    required this.onAddChild,
  });

  final List<ChildProfile> profiles;
  final String? activeChildId;
  final ValueChanged<String> onSelectChild;
  final VoidCallback onAddChild;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: profiles.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          if (index == profiles.length) {
            return OutlinedButton.icon(
              onPressed: onAddChild,
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
              label: const Text('Add Child'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            );
          }

          final profile = profiles[index];
          final isSelected = profile.id == activeChildId;

          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => onSelectChild(profile.id),
              borderRadius: BorderRadius.circular(999),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? profile.avatarColor.withValues(alpha: 0.16)
                      : colorScheme.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isSelected
                        ? profile.avatarColor
                        : colorScheme.outline,
                    width: isSelected ? 2 : 1.2,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      profile.avatarEmoji,
                      style: const TextStyle(fontSize: 20),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      profile.name,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: isSelected
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _MiniXDots(xCount: profile.currentXCount),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MiniXDots extends StatelessWidget {
  const _MiniXDots({required this.xCount});

  final int xCount;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < ChildProfile.maxXs; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: i < xCount
                  ? colorScheme.error
                  : colorScheme.outline.withValues(alpha: 0.7),
            ),
          ),
        ],
      ],
    );
  }
}

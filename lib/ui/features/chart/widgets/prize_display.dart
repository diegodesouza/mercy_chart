import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/child_profile.dart';
import '../../../../domain/models/prize_config.dart';

/// Displays the reward area that motivates positive choices on the Mercy Chart.
class PrizeDisplay extends StatelessWidget {
  const PrizeDisplay({
    super.key,
    required this.prize,
    required this.statusHeadline,
    required this.statusMessage,
    this.isLost = false,
    this.isClaimed = false,
    this.chancesRemaining = ChildProfile.maxXs,
    this.resetLabel,
    this.prizesEarned,
    this.activePeriod,
    this.availablePeriods = const {},
    this.otherActivePrizes = const [],
    this.onPeriodChanged,
    this.compact = false,
    this.onEditPrize,
  });

  final PrizeConfig prize;
  final String statusHeadline;
  final String statusMessage;
  final bool isLost;
  final bool isClaimed;
  final int chancesRemaining;
  final String? resetLabel;
  final int? prizesEarned;
  final PrizePeriod? activePeriod;
  final Set<PrizePeriod> availablePeriods;
  final List<PrizeConfig> otherActivePrizes;
  final ValueChanged<PrizePeriod>? onPeriodChanged;
  final bool compact;
  final VoidCallback? onEditPrize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final accentColor = isClaimed
        ? colorScheme.primary
        : isLost
        ? colorScheme.onSurfaceVariant
        : prize.color;

    final backgroundColor = isClaimed
        ? colorScheme.primaryContainer
        : isLost
        ? colorScheme.surfaceContainer
        : Color.alphaBlend(
            prize.color.withValues(alpha: isDark ? 0.18 : 0.11),
            colorScheme.surfaceContainerLowest,
          );

    final borderColor = isClaimed
        ? colorScheme.primary.withValues(alpha: 0.55)
        : isLost
        ? colorScheme.outline
        : prize.color.withValues(alpha: 0.4);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: borderColor, width: 1.6),
      ),
      padding: EdgeInsets.all(compact ? 18 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: isDark ? 0.25 : 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isClaimed
                            ? Icons.celebration_rounded
                            : Icons.card_giftcard_rounded,
                        size: 16,
                        color: isDark ? colorScheme.onSurface : accentColor,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          isClaimed
                              ? 'EARNED · ${prize.period.label.toUpperCase()}'
                              : '${prize.period.label.toUpperCase()} PRIZE · ${prize.category.label.toUpperCase()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                            color: isDark ? colorScheme.onSurface : accentColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (onEditPrize != null) ...[
                const SizedBox(width: 8),
                IconButton(
                  onPressed: onEditPrize,
                  tooltip: 'Edit profile and prize',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  style: IconButton.styleFrom(
                    foregroundColor: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          SizedBox(height: compact ? 14 : 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AnimatedOpacity(
                duration: const Duration(milliseconds: 240),
                opacity: isLost ? 0.45 : 1.0,
                child: Container(
                  width: compact ? 64 : 84,
                  height: compact ? 64 : 84,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: accentColor.withValues(alpha: 0.35),
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    prize.emoji,
                    style: TextStyle(fontSize: compact ? 34 : 44),
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      prize.name,
                      style:
                          (compact
                                  ? theme.textTheme.titleLarge
                                  : theme.textTheme.headlineSmall)
                              ?.copyWith(
                                decoration: isLost
                                    ? TextDecoration.lineThrough
                                    : TextDecoration.none,
                                color: isLost
                                    ? colorScheme.onSurfaceVariant
                                    : colorScheme.onSurface,
                              ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      statusHeadline,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isClaimed
                            ? colorScheme.primary
                            : isLost
                            ? colorScheme.error
                            : accentColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 12 : 16),
          Text(
            statusMessage,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurface.withValues(alpha: 0.85),
              fontSize: compact ? 14 : 15,
            ),
          ),
          if (!compact &&
              availablePeriods.length > 1 &&
              onPeriodChanged != null) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: PrizePeriod.values
                  .where(availablePeriods.contains)
                  .map((period) {
                    final selected = period == (activePeriod ?? prize.period);
                    return ChoiceChip(
                      label: Text('${period.label} prize'),
                      selected: selected,
                      onSelected: (_) => onPeriodChanged!(period),
                    );
                  })
                  .toList(growable: false),
            ),
          ],
          if (!compact && otherActivePrizes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: otherActivePrizes
                  .map(
                    (other) => _InfoPill(
                      icon: Icons.layers_outlined,
                      label:
                          'Also active: ${other.emoji} ${other.name} (${other.period.label})',
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
          if (!compact && (resetLabel != null || prizesEarned != null)) ...[
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                if (resetLabel != null)
                  _InfoPill(
                    icon: Icons.autorenew_rounded,
                    label: '$resetLabel reset',
                  ),
                if (prizesEarned != null)
                  _InfoPill(
                    icon: Icons.star_rounded,
                    label:
                        '$prizesEarned ${prizesEarned == 1 ? 'prize' : 'prizes'} earned',
                  ),
                if (!isClaimed && !isLost)
                  _InfoPill(
                    icon: Icons.favorite_outline_rounded,
                    label: '$chancesRemaining of 3 open',
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  const _InfoPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colorScheme.outline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

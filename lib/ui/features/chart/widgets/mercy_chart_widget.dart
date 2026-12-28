import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/child_profile.dart';
import '../../../../domain/models/x_mark.dart';
import 'x_mark_widget.dart';

/// Renders the core 3-box Mercy Chart board with tactile, accessible boxes
/// and optional per-mark context notes.
class MercyChartWidget extends StatelessWidget {
  const MercyChartWidget({
    super.key,
    required this.currentXCount,
    this.xMarks = const [],
    this.isClaimed = false,
    this.onTapNextEmpty,
    this.onTapLastFilled,
    this.onEditNote,
  });

  final int currentXCount;
  final List<XMark> xMarks;
  final bool isClaimed;
  final VoidCallback? onTapNextEmpty;
  final VoidCallback? onTapLastFilled;
  final ValueChanged<int>? onEditNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Mercy Chart',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: currentXCount >= ChildProfile.maxXs
                        ? colorScheme.errorContainer
                        : isClaimed
                        ? colorScheme.primaryContainer
                        : colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$currentXCount / ${ChildProfile.maxXs} Xs',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: currentXCount >= ChildProfile.maxXs
                          ? colorScheme.onErrorContainer
                          : isClaimed
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              isClaimed
                  ? 'Prize earned with ${ChildProfile.maxXs - currentXCount} open '
                        '${ChildProfile.maxXs - currentXCount == 1 ? 'box' : 'boxes'}.'
                  : currentXCount >= ChildProfile.maxXs
                  ? 'All 3 boxes have an X. Reset calmly for a fresh start.'
                  : '3 Xs = No prize this cycle. Tap a box to place or undo calmly.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                for (var index = 0; index < ChildProfile.maxXs; index++) ...[
                  if (index > 0) const SizedBox(width: 14),
                  Expanded(
                    child: _ChartBox(
                      index: index,
                      isFilled: index < currentXCount,
                      isNextAvailable: index == currentXCount && !isClaimed,
                      isLastFilled: index == currentXCount - 1 && !isClaimed,
                      isClaimed: isClaimed,
                      onTap: _resolveTap(index),
                    ),
                  ),
                ],
              ],
            ),
            if (xMarks.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 12),
              Text(
                'Notes',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              for (var i = 0; i < xMarks.length; i++) ...[
                if (i > 0) const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'X${i + 1}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        xMarks[i].note ?? 'No note added',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: xMarks[i].note == null
                              ? colorScheme.onSurfaceVariant
                              : colorScheme.onSurface,
                          fontStyle: xMarks[i].note == null
                              ? FontStyle.italic
                              : FontStyle.normal,
                        ),
                      ),
                    ),
                    if (onEditNote != null)
                      IconButton(
                        onPressed: () => onEditNote!(i),
                        tooltip: xMarks[i].note == null
                            ? 'Add note for X${i + 1}'
                            : 'Edit note for X${i + 1}',
                        icon: Icon(
                          xMarks[i].note == null
                              ? Icons.note_add_outlined
                              : Icons.edit_note_rounded,
                          size: 20,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  VoidCallback? _resolveTap(int index) {
    if (isClaimed) {
      return null;
    }
    if (index == currentXCount - 1) {
      return onTapLastFilled;
    }
    if (index >= currentXCount) {
      return onTapNextEmpty;
    }
    return null;
  }
}

class _ChartBox extends StatelessWidget {
  const _ChartBox({
    required this.index,
    required this.isFilled,
    required this.isNextAvailable,
    required this.isLastFilled,
    required this.isClaimed,
    required this.onTap,
  });

  final int index;
  final bool isFilled;
  final bool isNextAvailable;
  final bool isLastFilled;
  final bool isClaimed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final boxNumber = index + 1;

    final backgroundColor = isFilled
        ? colorScheme.errorContainer
        : isClaimed
        ? colorScheme.primaryContainer.withValues(alpha: 0.6)
        : colorScheme.surfaceContainerLow;

    final borderColor = isFilled
        ? colorScheme.error.withValues(alpha: 0.65)
        : isClaimed
        ? colorScheme.primary.withValues(alpha: 0.5)
        : isNextAvailable
        ? colorScheme.primary.withValues(alpha: 0.45)
        : colorScheme.outline;

    final semanticLabel = isFilled
        ? 'Box $boxNumber has an X mark${isLastFilled ? '. Tap to undo.' : ''}'
        : isClaimed
        ? 'Box $boxNumber stayed open for the earned prize.'
        : 'Box $boxNumber is open. Tap to place an X mark.';

    return Semantics(
      button: onTap != null,
      label: semanticLabel,
      child: AspectRatio(
        aspectRatio: 0.92,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(22),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                color: backgroundColor,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: borderColor,
                  width: isFilled || isNextAvailable ? 2.2 : 1.4,
                ),
              ),
              padding: const EdgeInsets.all(10),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final xSize = (constraints.maxWidth * 0.56).clamp(32.0, 88.0);
                  return Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'BOX $boxNumber',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          color: isFilled
                              ? colorScheme.onErrorContainer
                              : isClaimed
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: isFilled
                              ? XMarkWidget(
                                  visible: true,
                                  color: colorScheme.error,
                                  size: xSize,
                                )
                              : isClaimed
                              ? Icon(
                                  Icons.star_rounded,
                                  size: xSize * 0.9,
                                  color: colorScheme.primary,
                                )
                              : Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: colorScheme.outline.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                      Text(
                        isFilled
                            ? (isLastFilled ? 'Tap to undo' : 'X placed')
                            : isClaimed
                            ? 'Saved!'
                            : 'Open',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: isFilled
                              ? colorScheme.onErrorContainer.withValues(
                                  alpha: 0.8,
                                )
                              : isClaimed
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

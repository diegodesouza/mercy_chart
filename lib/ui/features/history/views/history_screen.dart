import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../domain/models/child_profile.dart';
import '../../../../domain/models/x_mark.dart';
import '../../../../domain/services/chart_service.dart';
import '../../../core/state/chart_controller.dart';

/// Displays past X marks in a per-child table with dates, prizes, X counts,
/// optional notes, and whether the prize was received. Filterable by child
/// and date range (last 7 or 30 days).
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  String? _selectedChildId;
  HistoryDateRange _dateRange = HistoryDateRange.last30Days;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chartControllerProvider);
    final chartService = ref.watch(chartServiceProvider);
    final now = ref.watch(clockProvider)();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final profilesById = {
      for (final profile in state.profiles) profile.id: profile,
    };
    final validSelectedChildId =
        _selectedChildId != null && profilesById.containsKey(_selectedChildId)
        ? _selectedChildId
        : null;

    final entries = chartService.filterHistory(
      state.xMarkHistory,
      childId: validSelectedChildId,
      dateRange: _dateRange,
      now: now,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'History',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SegmentedButton<HistoryDateRange>(
                            segments: [
                              for (final range in HistoryDateRange.values)
                                ButtonSegment(
                                  value: range,
                                  label: Text(range.label),
                                ),
                            ],
                            selected: {_dateRange},
                            onSelectionChanged: (selection) {
                              setState(() => _dateRange = selection.first);
                            },
                          ),
                          if (state.profiles.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  ChoiceChip(
                                    label: const Text('All children'),
                                    selected: validSelectedChildId == null,
                                    onSelected: (_) =>
                                        setState(() => _selectedChildId = null),
                                  ),
                                  for (final profile in state.profiles) ...[
                                    const SizedBox(width: 8),
                                    ChoiceChip(
                                      key: ValueKey(
                                        'history_child_filter_${profile.id}',
                                      ),
                                      avatar: Text(profile.avatarEmoji),
                                      label: Text(profile.name),
                                      selected:
                                          validSelectedChildId == profile.id,
                                      onSelected: (_) => setState(
                                        () => _selectedChildId = profile.id,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (entries.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                    child: Text(
                      '${entries.length} '
                      '${entries.length == 1 ? 'incident' : 'incidents'} '
                      'in the ${_dateRange.label.toLowerCase()}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                Expanded(
                  child: entries.isEmpty
                      ? _EmptyHistoryView(
                          hasAnyHistory: state.xMarkHistory.isNotEmpty,
                        )
                      : validSelectedChildId != null
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                          child: SingleChildScrollView(
                            child: _HistoryTable(
                              entries: entries,
                              child: profilesById[validSelectedChildId],
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                          children: [
                            for (final profile in state.profiles)
                              if (entries.any(
                                (mark) => mark.childId == profile.id,
                              ))
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 18),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _ChildTableHeading(profile: profile),
                                      const SizedBox(height: 8),
                                      _HistoryTable(
                                        entries: entries
                                            .where(
                                              (mark) =>
                                                  mark.childId == profile.id,
                                            )
                                            .toList(growable: false),
                                        child: profile,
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
      ),
    );
  }
}

class _ChildTableHeading extends StatelessWidget {
  const _ChildTableHeading({required this.profile});

  final ChildProfile profile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: profile.avatarColor.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Text(
            profile.avatarEmoji,
            style: const TextStyle(fontSize: 18),
          ),
        ),
        const SizedBox(width: 10),
        RichText(
          text: TextSpan(
            text: profile.name,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: colorScheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

class _HistoryTable extends StatelessWidget {
  const _HistoryTable({required this.entries, required this.child});

  final List<XMark> entries;
  final ChildProfile? child;

  @override
  Widget build(BuildContext context) {
    final rows = _buildRows(entries, child);
    final tableKey = child?.id ?? 'unknown';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          key: ValueKey('history_table_$tableKey'),
          columnSpacing: 24,
          dataRowMinHeight: 56,
          dataRowMaxHeight: double.infinity,
          columns: const [
            DataColumn(label: Text('Date')),
            DataColumn(label: Text('Prize')),
            DataColumn(label: Text('Number of Xs'), numeric: true),
            DataColumn(label: Text('Comments (Notes)')),
            DataColumn(label: Text('Prize Received')),
          ],
          rows: [
            for (final row in rows)
              DataRow(
                cells: [
                  DataCell(
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        '${_formatDate(row.timestamp)} · '
                        '${row.times.join(', ')}',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  DataCell(
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          row.prizeEmoji,
                          style: const TextStyle(fontSize: 16),
                        ),
                        const SizedBox(width: 6),
                        Text(row.prizeName),
                      ],
                    ),
                  ),
                  DataCell(Text('${row.xCount}')),
                  DataCell(
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: row.notes.isEmpty
                          ? const Text('—')
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final note in row.notes)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 3,
                                    ),
                                    child: Text(note),
                                  ),
                              ],
                            ),
                    ),
                  ),
                  DataCell(_PrizeReceivedBadge(received: row.prizeReceived)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  static List<_HistoryTableRow> _buildRows(
    List<XMark> entries,
    ChildProfile? child,
  ) {
    final grouped = <String, List<XMark>>{};
    for (final mark in entries) {
      final date = mark.timestamp;
      final prizeName = _prizeNameFor(mark, child);
      final key =
          '${date.year}-${date.month}-${date.day}|'
          '${mark.prizeId ?? prizeName}';
      grouped.putIfAbsent(key, () => []).add(mark);
    }

    return grouped.values
        .map((marks) {
          final sorted = [...marks]
            ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
          final first = sorted.first;
          final date = first.timestamp;
          final uniqueTimes = <String>[];
          for (final mark in sorted) {
            final formatted = _formatTime(mark.timestamp);
            if (!uniqueTimes.contains(formatted)) {
              uniqueTimes.add(formatted);
            }
          }
          final notes = [
            for (final mark in sorted)
              if (mark.note != null) mark.note!,
          ];
          return _HistoryTableRow(
            timestamp: date,
            times: uniqueTimes,
            prizeEmoji: _prizeEmojiFor(first, child),
            prizeName: _prizeNameFor(first, child),
            xCount: sorted.length,
            notes: notes,
            prizeReceived: _didReceivePrize(sorted, child),
          );
        })
        .toList(growable: false);
  }

  static String _prizeNameFor(XMark mark, ChildProfile? child) {
    return mark.prizeName ?? child?.prize.name ?? 'Special Prize';
  }

  static String _prizeEmojiFor(XMark mark, ChildProfile? child) {
    return mark.prizeEmoji ?? child?.prize.emoji ?? '🎁';
  }

  static bool _didReceivePrize(List<XMark> marks, ChildProfile? child) {
    if (marks.any((mark) => mark.prizeAwarded == true)) {
      return true;
    }
    final hasExplicitAwardData = marks.any((mark) => mark.prizeAwarded != null);
    if (hasExplicitAwardData) {
      return false;
    }
    if (child == null) {
      return false;
    }
    // Legacy history did not track which cycle earned a prize.
    return child.prizeClaimedThisCycle || child.prizesEarned > 0;
  }
}

class _HistoryTableRow {
  const _HistoryTableRow({
    required this.timestamp,
    required this.times,
    required this.prizeEmoji,
    required this.prizeName,
    required this.xCount,
    required this.notes,
    required this.prizeReceived,
  });

  final DateTime timestamp;
  final List<String> times;
  final String prizeEmoji;
  final String prizeName;
  final int xCount;
  final List<String> notes;
  final bool prizeReceived;
}

class _PrizeReceivedBadge extends StatelessWidget {
  const _PrizeReceivedBadge({required this.received});

  final bool received;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final background = received
        ? colorScheme.primaryContainer
        : colorScheme.surfaceContainerHighest;
    final foreground = received
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        received ? 'Yes' : 'No',
        style: theme.textTheme.labelMedium?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

const List<String> _months = [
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

String _formatDate(DateTime dateTime) {
  final month = _months[dateTime.month - 1];
  return '$month ${dateTime.day}, ${dateTime.year}';
}

String _formatTime(DateTime dateTime) {
  final hour24 = dateTime.hour;
  final period = hour24 >= 12 ? 'PM' : 'AM';
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final minute = dateTime.minute.toString().padLeft(2, '0');
  return '$hour12:$minute $period';
}

class _EmptyHistoryView extends StatelessWidget {
  const _EmptyHistoryView({required this.hasAnyHistory});

  final bool hasAnyHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(
                Icons.history_rounded,
                size: 32,
                color: colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No incidents recorded yet.',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              hasAnyHistory
                  ? 'Try switching the child or date range filter to view older marks.'
                  : 'X marks and optional notes will appear here to help you reflect on patterns.',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

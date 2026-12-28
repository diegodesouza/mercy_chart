import '../models/child_profile.dart';
import '../models/prize_config.dart';
import '../models/reset_frequency.dart';
import '../models/x_mark.dart';

/// Time window filter options for the X mark history screen.
enum HistoryDateRange {
  last7Days,
  last30Days;

  String get label => switch (this) {
    HistoryDateRange.last7Days => 'Last 7 days',
    HistoryDateRange.last30Days => 'Last 30 days',
  };

  Duration get duration => switch (this) {
    HistoryDateRange.last7Days => const Duration(days: 7),
    HistoryDateRange.last30Days => const Duration(days: 30),
  };
}

/// Stateless domain logic for selecting and managing Mercy Chart prizes.
class ChartService {
  const ChartService();

  /// Maps a child's [ResetFrequency] to its default [PrizePeriod].
  PrizePeriod defaultPeriodFor(ResetFrequency frequency) {
    return switch (frequency) {
      ResetFrequency.weekly => PrizePeriod.weekly,
      ResetFrequency.daily || ResetFrequency.manual => PrizePeriod.daily,
    };
  }

  /// Returns all simultaneously active prizes configured for [profile].
  List<PrizeConfig> activePrizes(ChildProfile profile) {
    return profile.prizes
        .where((prize) => prize.isActive)
        .toList(growable: false);
  }

  /// Returns active prizes matching [period] for [profile].
  List<PrizeConfig> activePrizesForPeriod(
    ChildProfile profile,
    PrizePeriod period,
  ) {
    return profile.prizes
        .where((prize) => prize.isActive && prize.period == period)
        .toList(growable: false);
  }

  /// Returns all distinct [PrizePeriod] values that have at least one active
  /// prize for [profile].
  Set<PrizePeriod> activePeriods(ChildProfile profile) {
    return {
      for (final prize in profile.prizes)
        if (prize.isActive) prize.period,
    };
  }

  /// Selects the active prize for [profile] matching [period].
  ///
  /// When [period] is omitted, uses [defaultPeriodFor] the child's
  /// `resetFrequency`. Falls back to the first active prize, then the first
  /// configured prize, then [ChildProfile.defaultPrize].
  PrizeConfig selectActivePrize(ChildProfile profile, {PrizePeriod? period}) {
    final targetPeriod = period ?? defaultPeriodFor(profile.resetFrequency);

    for (final prize in profile.prizes) {
      if (prize.isActive && prize.period == targetPeriod) {
        return prize;
      }
    }

    for (final prize in profile.prizes) {
      if (prize.isActive) {
        return prize;
      }
    }

    if (profile.prizes.isNotEmpty) {
      return profile.prizes.first;
    }

    return ChildProfile.defaultPrize;
  }

  /// Returns any other simultaneously active prizes besides [selectedPrize].
  List<PrizeConfig> otherActivePrizes(
    ChildProfile profile,
    PrizeConfig selectedPrize,
  ) {
    return profile.prizes
        .where((prize) => prize.isActive && prize != selectedPrize)
        .toList(growable: false);
  }

  /// Adds [prize] to [profile], or replaces the existing prize with the same
  /// non-empty `id`.
  ChildProfile upsertPrize(ChildProfile profile, PrizeConfig prize) {
    final updated = List<PrizeConfig>.from(profile.prizes);
    final existingIndex = prize.id.isEmpty
        ? -1
        : updated.indexWhere((item) => item.id == prize.id);

    if (existingIndex >= 0) {
      updated[existingIndex] = prize;
    } else {
      updated.add(prize);
    }

    return profile.copyWith(prizes: updated);
  }

  /// Removes the prize with [prizeId] from [profile], ensuring at least one
  /// prize remains configured.
  ChildProfile removePrize(ChildProfile profile, String prizeId) {
    if (profile.prizes.length <= 1) {
      return profile;
    }

    final updated = profile.prizes
        .where((prize) => prize.id != prizeId)
        .toList(growable: false);

    if (updated.isEmpty || updated.length == profile.prizes.length) {
      return profile;
    }

    return profile.copyWith(prizes: updated);
  }

  /// Places an X mark on [profile] with an optional context [note] (max 200
  /// chars) and stores it alongside the chart state and the prize at stake.
  ChildProfile placeX(
    ChildProfile profile, {
    String? note,
    DateTime? timestamp,
    PrizeConfig? prize,
  }) {
    if (profile.hasReachedLimit || profile.prizeClaimedThisCycle) {
      return profile;
    }
    final activePrize = prize ?? profile.prize;
    final mark = XMark(
      timestamp: timestamp ?? DateTime.now(),
      note: note,
      childId: profile.id,
      prizeId: activePrize.id.isEmpty ? null : activePrize.id,
      prizeName: activePrize.name,
      prizeEmoji: activePrize.emoji,
      prizeAwarded: false,
    );
    return profile.copyWith(
      currentXCount: profile.currentXCount + 1,
      totalXsPlaced: profile.totalXsPlaced + 1,
      xMarks: [...profile.xMarks, mark],
    );
  }

  /// Removes the most recent X mark (and its note) from [profile].
  ChildProfile undoX(ChildProfile profile) {
    if (profile.currentXCount <= 0 || profile.prizeClaimedThisCycle) {
      return profile;
    }
    final nextMarks = profile.xMarks.isNotEmpty
        ? profile.xMarks.sublist(0, profile.xMarks.length - 1)
        : const <XMark>[];
    return profile.copyWith(
      currentXCount: profile.currentXCount - 1,
      totalXsPlaced: profile.totalXsPlaced > 0 ? profile.totalXsPlaced - 1 : 0,
      xMarks: nextMarks,
    );
  }

  /// Resets [profile]'s current cycle X marks and notes for a fresh start.
  ChildProfile resetChart(ChildProfile profile, {DateTime? timestamp}) {
    return profile.copyWith(
      currentXCount: 0,
      prizeClaimedThisCycle: false,
      xMarks: const [],
      lastResetAt: timestamp ?? DateTime.now(),
    );
  }

  /// Updates the note attached to the X mark at [markIndex] for [profile].
  ChildProfile updateXMarkNote(
    ChildProfile profile, {
    required int markIndex,
    String? note,
  }) {
    if (markIndex < 0 || markIndex >= profile.xMarks.length) {
      return profile;
    }
    final updated = List<XMark>.from(profile.xMarks);
    updated[markIndex] = updated[markIndex].copyWith(note: note);
    return profile.copyWith(xMarks: updated);
  }

  /// Returns X mark history filtered by optional [childId] and [dateRange],
  /// sorted newest-first for reflection on patterns.
  List<XMark> filterHistory(
    List<XMark> history, {
    String? childId,
    required HistoryDateRange dateRange,
    DateTime? now,
  }) {
    final reference = now ?? DateTime.now();
    final cutoff = reference.subtract(dateRange.duration);
    final filtered = history
        .where((mark) {
          if (childId != null && mark.childId != childId) {
            return false;
          }
          return !mark.timestamp.isBefore(cutoff);
        })
        .toList(growable: true);
    filtered.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    return List<XMark>.unmodifiable(filtered);
  }

  /// Toggles whether the prize with [prizeId] is active on [profile].
  ///
  /// Multiple prizes (across daily and/or weekly periods) can stay active
  /// simultaneously.
  ChildProfile togglePrizeActive(ChildProfile profile, String prizeId) {
    final updated = profile.prizes
        .map(
          (prize) => prize.id == prizeId
              ? prize.copyWith(isActive: !prize.isActive)
              : prize,
        )
        .toList(growable: false);
    return profile.copyWith(prizes: updated);
  }
}

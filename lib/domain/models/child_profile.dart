import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'prize_config.dart';
import 'reset_frequency.dart';
import 'x_mark.dart';

/// Represents a child and their current Mercy Chart state.
@immutable
class ChildProfile {
  ChildProfile({
    required this.id,
    required this.name,
    required this.avatarEmoji,
    required this.avatarColorValue,
    required List<PrizeConfig> prizes,
    this.currentXCount = 0,
    this.totalXsPlaced = 0,
    this.prizesEarned = 0,
    this.prizeClaimedThisCycle = false,
    this.resetFrequency = ResetFrequency.daily,
    List<XMark> xMarks = const [],
    required this.lastResetAt,
  }) : prizes = List<PrizeConfig>.unmodifiable(
         prizes.isEmpty ? const [defaultPrize] : prizes,
       ),
       xMarks = List<XMark>.unmodifiable(xMarks);

  /// Maximum number of X marks before the prize is missed for the cycle.
  static const int maxXs = 3;

  static const PrizeConfig defaultPrize = PrizeConfig(
    id: '00000000-0000-4000-8000-000000000010',
    name: 'Special Prize',
    emoji: '🎁',
    category: PrizeCategory.other,
    colorValue: 0xFFE09132,
    period: PrizePeriod.daily,
    isActive: true,
  );

  final String id;
  final String name;
  final String avatarEmoji;
  final int avatarColorValue;
  final List<PrizeConfig> prizes;
  final int currentXCount;
  final int totalXsPlaced;
  final int prizesEarned;
  final bool prizeClaimedThisCycle;
  final ResetFrequency resetFrequency;
  final List<XMark> xMarks;
  final DateTime lastResetAt;

  Color get avatarColor => Color(avatarColorValue);

  /// All prizes currently marked active for this child.
  List<PrizeConfig> get activePrizes =>
      prizes.where((prize) => prize.isActive).toList(growable: false);

  /// Primary prize fallback matching [resetFrequency] when callers do not
  /// specify a period via `ChartService.selectActivePrize`.
  PrizeConfig get prize {
    final preferredPeriod = resetFrequency == ResetFrequency.weekly
        ? PrizePeriod.weekly
        : PrizePeriod.daily;
    for (final candidate in prizes) {
      if (candidate.isActive && candidate.period == preferredPeriod) {
        return candidate;
      }
    }
    for (final candidate in prizes) {
      if (candidate.isActive) {
        return candidate;
      }
    }
    return prizes.isNotEmpty ? prizes.first : defaultPrize;
  }

  /// Remaining open boxes (chances) to keep the prize.
  int get chancesRemaining => (maxXs - currentXCount).clamp(0, maxXs);

  /// Whether the child has received all 3 X marks for this cycle.
  bool get hasReachedLimit => currentXCount >= maxXs;

  /// Whether the child can still earn/claim the prize for this cycle.
  bool get canEarnPrize => !hasReachedLimit && !prizeClaimedThisCycle;

  /// Encouraging, calm status copy matching the current chart state.
  String get statusHeadline {
    if (prizeClaimedThisCycle) {
      return 'Prize earned!';
    }
    return switch (currentXCount) {
      0 => 'All 3 chances open',
      1 => '2 chances remaining',
      2 => '1 chance remaining',
      _ => 'Fresh start next time',
    };
  }

  /// Gentle, non-punitive message explaining what the state means.
  String get statusMessage {
    if (prizeClaimedThisCycle) {
      return 'Way to make great choices, $name! Ready to start a fresh chart?';
    }
    return switch (currentXCount) {
      0 => 'Great listening! Keep making positive choices toward your prize.',
      1 => 'That is one missed chance. You still have 2 boxes open!',
      2 => 'Take a deep breath and focus on listening to keep your prize.',
      _ => 'No prize this time, and that is okay. Reset whenever ready for a fresh start.',
    };
  }

  ChildProfile copyWith({
    String? id,
    String? name,
    String? avatarEmoji,
    int? avatarColorValue,
    List<PrizeConfig>? prizes,
    int? currentXCount,
    int? totalXsPlaced,
    int? prizesEarned,
    bool? prizeClaimedThisCycle,
    ResetFrequency? resetFrequency,
    List<XMark>? xMarks,
    DateTime? lastResetAt,
  }) {
    return ChildProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      avatarEmoji: avatarEmoji ?? this.avatarEmoji,
      avatarColorValue: avatarColorValue ?? this.avatarColorValue,
      prizes: prizes ?? this.prizes,
      currentXCount: (currentXCount ?? this.currentXCount).clamp(0, maxXs),
      totalXsPlaced: totalXsPlaced ?? this.totalXsPlaced,
      prizesEarned: prizesEarned ?? this.prizesEarned,
      prizeClaimedThisCycle:
          prizeClaimedThisCycle ?? this.prizeClaimedThisCycle,
      resetFrequency: resetFrequency ?? this.resetFrequency,
      xMarks: xMarks ?? this.xMarks,
      lastResetAt: lastResetAt ?? this.lastResetAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'avatarEmoji': avatarEmoji,
      'avatarColorValue': avatarColorValue,
      'prizes': prizes.map((prize) => prize.toJson()).toList(growable: false),
      'currentXCount': currentXCount,
      'totalXsPlaced': totalXsPlaced,
      'prizesEarned': prizesEarned,
      'prizeClaimedThisCycle': prizeClaimedThisCycle,
      'resetFrequency': resetFrequency.name,
      'xMarks': xMarks.map((mark) => mark.toJson()).toList(growable: false),
      'lastResetAt': lastResetAt.toIso8601String(),
    };
  }

  factory ChildProfile.fromJson(Map<String, dynamic> json) {
    final parsedPrizes = _parsePrizes(json);
    final lastResetRaw = json['lastResetAt'] as String?;
    return ChildProfile(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Child',
      avatarEmoji: json['avatarEmoji'] as String? ?? '🌟',
      avatarColorValue: json['avatarColorValue'] as int? ?? 0xFF2D7D6F,
      prizes: parsedPrizes,
      currentXCount: (json['currentXCount'] as int? ?? 0).clamp(0, maxXs),
      totalXsPlaced: json['totalXsPlaced'] as int? ?? 0,
      prizesEarned: json['prizesEarned'] as int? ?? 0,
      prizeClaimedThisCycle: json['prizeClaimedThisCycle'] as bool? ?? false,
      resetFrequency: ResetFrequency.fromName(
        json['resetFrequency'] as String?,
      ),
      xMarks: _parseXMarks(json),
      lastResetAt: lastResetRaw != null
          ? DateTime.tryParse(lastResetRaw) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  static List<XMark> _parseXMarks(Map<String, dynamic> json) {
    final rawMarks = json['xMarks'];
    if (rawMarks is! List) {
      return const [];
    }
    final parsed = <XMark>[];
    for (final entry in rawMarks) {
      if (entry is Map<String, dynamic>) {
        parsed.add(XMark.fromJson(entry));
      }
    }
    return parsed;
  }

  /// Parses `prizes` list while seamlessly migrating legacy single `prize` JSON.
  static List<PrizeConfig> _parsePrizes(Map<String, dynamic> json) {
    final prizesRaw = json['prizes'];
    if (prizesRaw is List) {
      final parsed = <PrizeConfig>[];
      for (final entry in prizesRaw) {
        if (entry is Map<String, dynamic>) {
          parsed.add(PrizeConfig.fromJson(entry));
        }
      }
      if (parsed.isNotEmpty) {
        return parsed;
      }
    }

    final legacyPrizeRaw = json['prize'];
    if (legacyPrizeRaw is Map<String, dynamic>) {
      return [PrizeConfig.fromJson(legacyPrizeRaw)];
    }

    return const [defaultPrize];
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is ChildProfile &&
            other.id == id &&
            other.name == name &&
            other.avatarEmoji == avatarEmoji &&
            other.avatarColorValue == avatarColorValue &&
            listEquals(other.prizes, prizes) &&
            other.currentXCount == currentXCount &&
            other.totalXsPlaced == totalXsPlaced &&
            other.prizesEarned == prizesEarned &&
            other.prizeClaimedThisCycle == prizeClaimedThisCycle &&
            other.resetFrequency == resetFrequency &&
            listEquals(other.xMarks, xMarks) &&
            other.lastResetAt == lastResetAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    avatarEmoji,
    avatarColorValue,
    Object.hashAll(prizes),
    currentXCount,
    totalXsPlaced,
    prizesEarned,
    prizeClaimedThisCycle,
    resetFrequency,
    Object.hashAll(xMarks),
    lastResetAt,
  );
}

import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

/// Reward period for a configured prize.
enum PrizePeriod {
  daily,
  weekly;

  String get label => switch (this) {
    PrizePeriod.daily => 'Daily',
    PrizePeriod.weekly => 'Weekly',
  };

  static PrizePeriod fromName(String? value) => switch (value) {
    'weekly' => PrizePeriod.weekly,
    _ => PrizePeriod.daily,
  };
}

/// Broad category for a prize a child works toward.
enum PrizeCategory {
  treat,
  activity,
  outing,
  screenTime,
  toy,
  other;

  String get label => switch (this) {
    PrizeCategory.treat => 'Treat',
    PrizeCategory.activity => 'Activity',
    PrizeCategory.outing => 'Outing',
    PrizeCategory.screenTime => 'Screen Time',
    PrizeCategory.toy => 'Toy',
    PrizeCategory.other => 'Other',
  };

  static PrizeCategory fromName(String? value) => switch (value) {
    'treat' => PrizeCategory.treat,
    'activity' => PrizeCategory.activity,
    'outing' => PrizeCategory.outing,
    'screenTime' => PrizeCategory.screenTime,
    'toy' => PrizeCategory.toy,
    _ => PrizeCategory.other,
  };
}

/// Configuration for a reward displayed in the Prize Earning Area.
@immutable
class PrizeConfig {
  const PrizeConfig({
    this.id = '',
    required this.name,
    required this.emoji,
    required this.category,
    required this.colorValue,
    this.period = PrizePeriod.daily,
    this.isActive = true,
  });

  final String id;
  final String name;
  final String emoji;
  final PrizeCategory category;
  final int colorValue;
  final PrizePeriod period;
  final bool isActive;

  Color get color => Color(colorValue);

  PrizeConfig copyWith({
    String? id,
    String? name,
    String? emoji,
    PrizeCategory? category,
    int? colorValue,
    PrizePeriod? period,
    bool? isActive,
  }) {
    return PrizeConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      emoji: emoji ?? this.emoji,
      category: category ?? this.category,
      colorValue: colorValue ?? this.colorValue,
      period: period ?? this.period,
      isActive: isActive ?? this.isActive,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'emoji': emoji,
      'category': category.name,
      'colorValue': colorValue,
      'period': period.name,
      'isActive': isActive,
    };
  }

  factory PrizeConfig.fromJson(Map<String, dynamic> json) {
    final name = json['name'] as String? ?? 'Special Prize';
    final period = PrizePeriod.fromName(json['period'] as String?);
    final rawId = json['id'] as String?;
    return PrizeConfig(
      id: (rawId != null && rawId.isNotEmpty)
          ? rawId
          : const Uuid().v5(
              Namespace.url.value,
              'mercychart:prize:${period.name}:$name',
            ),
      name: name,
      emoji: json['emoji'] as String? ?? '🎁',
      category: PrizeCategory.fromName(json['category'] as String?),
      colorValue: json['colorValue'] as int? ?? 0xFFE09132,
      period: period,
      isActive: json['isActive'] as bool? ?? true,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PrizeConfig &&
            other.id == id &&
            other.name == name &&
            other.emoji == emoji &&
            other.category == category &&
            other.colorValue == colorValue &&
            other.period == period &&
            other.isActive == isActive;
  }

  @override
  int get hashCode =>
      Object.hash(id, name, emoji, category, colorValue, period, isActive);
}

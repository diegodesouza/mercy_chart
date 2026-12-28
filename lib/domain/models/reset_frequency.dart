/// How often a child's Mercy Chart resets automatically.
enum ResetFrequency {
  daily,
  weekly,
  manual;

  String get label => switch (this) {
    ResetFrequency.daily => 'Daily',
    ResetFrequency.weekly => 'Weekly',
    ResetFrequency.manual => 'Manual',
  };

  String get description => switch (this) {
    ResetFrequency.daily => 'Fresh 3 boxes every morning',
    ResetFrequency.weekly => 'Fresh 3 boxes every Monday',
    ResetFrequency.manual => 'Reset only when you choose',
  };

  static ResetFrequency fromName(String? value) => switch (value) {
    'weekly' => ResetFrequency.weekly,
    'manual' => ResetFrequency.manual,
    _ => ResetFrequency.daily,
  };

  /// Returns whether a chart last reset at [lastReset] should automatically
  /// reset as of [now].
  bool shouldReset({required DateTime lastReset, required DateTime now}) {
    final lastDay = DateTime(lastReset.year, lastReset.month, lastReset.day);
    final today = DateTime(now.year, now.month, now.day);

    return switch (this) {
      ResetFrequency.manual => false,
      ResetFrequency.daily => today.isAfter(lastDay),
      ResetFrequency.weekly => _startOfWeek(
        today,
      ).isAfter(_startOfWeek(lastDay)),
    };
  }

  static DateTime _startOfWeek(DateTime date) {
    final normalized = DateTime(date.year, date.month, date.day);
    return normalized.subtract(Duration(days: normalized.weekday - 1));
  }
}

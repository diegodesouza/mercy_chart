import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mercy_chart/data/repositories/chart_repository.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ResetFrequency', () {
    test('daily resets on the next calendar day only', () {
      final mondayEvening = DateTime(2026, 12, 21, 21, 30);
      final mondayLate = DateTime(2026, 12, 21, 23, 59);
      final tuesdayMorning = DateTime(2026, 12, 22, 6, 0);

      expect(
        ResetFrequency.daily.shouldReset(
          lastReset: mondayEvening,
          now: mondayLate,
        ),
        isFalse,
      );
      expect(
        ResetFrequency.daily.shouldReset(
          lastReset: mondayEvening,
          now: tuesdayMorning,
        ),
        isTrue,
      );
    });

    test('weekly resets when moving to a new week starting Monday', () {
      final wednesday = DateTime(2026, 12, 23, 12);
      final sunday = DateTime(2026, 12, 27, 20);
      final nextMonday = DateTime(2026, 12, 28, 7);

      expect(
        ResetFrequency.weekly.shouldReset(lastReset: wednesday, now: sunday),
        isFalse,
      );
      expect(
        ResetFrequency.weekly.shouldReset(
          lastReset: wednesday,
          now: nextMonday,
        ),
        isTrue,
      );
    });

    test('manual never auto-resets', () {
      expect(
        ResetFrequency.manual.shouldReset(
          lastReset: DateTime(2025, 1, 1),
          now: DateTime(2026, 12, 27),
        ),
        isFalse,
      );
    });
  });

  group('ChildProfile', () {
    final sample = ChildProfile(
      id: 'child-1',
      name: 'Maya',
      avatarEmoji: '🌟',
      avatarColorValue: 0xFF2D7D6F,
      prizes: const [
        PrizeConfig(
          id: 'p_daily',
          name: 'Ice cream treat',
          emoji: '🍦',
          category: PrizeCategory.treat,
          colorValue: 0xFFE09132,
          period: PrizePeriod.daily,
        ),
      ],
      currentXCount: 2,
      totalXsPlaced: 5,
      prizesEarned: 3,
      resetFrequency: ResetFrequency.weekly,
      lastResetAt: DateTime(2026, 12, 25, 9, 30),
    );

    test('round-trips JSON serialization faithfully', () {
      final decoded = ChildProfile.fromJson(sample.toJson());
      expect(decoded, equals(sample));
    });

    test('clamps currentXCount between 0 and 3', () {
      expect(sample.copyWith(currentXCount: 99).currentXCount, 3);
      expect(sample.copyWith(currentXCount: -4).currentXCount, 0);
    });

    test('computes status helpers accurately', () {
      expect(sample.chancesRemaining, 1);
      expect(sample.canEarnPrize, isTrue);
      expect(sample.hasReachedLimit, isFalse);

      final reachedLimit = sample.copyWith(currentXCount: 3);
      expect(reachedLimit.chancesRemaining, 0);
      expect(reachedLimit.canEarnPrize, isFalse);
      expect(reachedLimit.hasReachedLimit, isTrue);

      final claimed = sample.copyWith(prizeClaimedThisCycle: true);
      expect(claimed.canEarnPrize, isFalse);
      expect(claimed.statusHeadline, 'Prize earned!');
    });
  });

  group('StorageService & ChartRepository', () {
    test('persists profiles, active child id, and theme mode', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final now = DateTime(2026, 12, 27, 10);

      final profile = ChildProfile(
        id: 'p1',
        name: 'Leo',
        avatarEmoji: '🦁',
        avatarColorValue: 0xFF3D7EA6,
        prizes: const [
          PrizeConfig(
            id: 'p_park',
            name: 'Park outing',
            emoji: '🛝',
            category: PrizeCategory.outing,
            colorValue: 0xFF5C8D5E,
            period: PrizePeriod.weekly,
          ),
        ],
        currentXCount: 1,
        lastResetAt: now,
      );

      await storage.saveProfiles([profile]);
      await storage.saveActiveChildId('p1');
      await storage.saveThemeMode(ThemeMode.dark);

      expect(storage.loadProfiles(), [profile]);
      expect(storage.loadActiveChildId(), 'p1');
      expect(storage.loadThemeMode(), ThemeMode.dark);
    });

    test('returns empty list when stored JSON is malformed', () async {
      SharedPreferences.setMockInitialValues({
        'mercy_chart_profiles_v1': '{not valid json',
      });
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      expect(storage.loadProfiles(), isEmpty);
    });

    test('repository applies daily auto-reset on load', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = StorageService(prefs);
      final yesterday = DateTime(2026, 12, 26, 15);
      final today = DateTime(2026, 12, 27, 9);

      final profile = ChildProfile(
        id: 'p1',
        name: 'Maya',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: const [
          PrizeConfig(
            id: 'p_movie',
            name: 'Movie night',
            emoji: '🎬',
            category: PrizeCategory.outing,
            colorValue: 0xFF7A68A6,
            period: PrizePeriod.weekly,
          ),
        ],
        currentXCount: 2,
        totalXsPlaced: 4,
        prizesEarned: 1,
        resetFrequency: ResetFrequency.daily,
        lastResetAt: yesterday,
      );
      await storage.saveProfiles([profile]);

      final repo = ChartRepository(storageService: storage, clock: () => today);
      final loaded = await repo.loadAndApplyAutoResets();

      expect(loaded.autoResetChildNames, ['Maya']);
      expect(loaded.profiles.single.currentXCount, 0);
      expect(loaded.profiles.single.totalXsPlaced, 4);
      expect(loaded.profiles.single.prizesEarned, 1);
      expect(loaded.profiles.single.lastResetAt, today);
      expect(loaded.activeChildId, 'p1');
    });
  });
}

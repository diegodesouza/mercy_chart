import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mercy_chart/data/powersync/powersync_service.dart';
import 'package:mercy_chart/data/services/storage_service.dart';
import 'package:mercy_chart/domain/models/child_profile.dart';
import 'package:mercy_chart/domain/models/prize_config.dart';
import 'package:mercy_chart/domain/models/reset_frequency.dart';
import 'package:mercy_chart/domain/services/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Storage wrapper that lets a test run local writes while an older PowerSync
/// hydration snapshot is being applied.
class _RacingStorageService extends StorageService {
  _RacingStorageService(super.prefs);

  Future<void> Function()? onEmptySnapshotApply;

  @override
  Future<bool> applyCloudSnapshotToLocal(
    Map<String, dynamic> snapshot, {
    int? expectedRevision,
  }) async {
    final profiles = snapshot['profiles'];
    final hook = onEmptySnapshotApply;
    if (profiles is List && profiles.isEmpty && hook != null) {
      onEmptySnapshotApply = null;
      await hook();
    }
    return super.applyCloudSnapshotToLocal(
      snapshot,
      expectedRevision: expectedRevision,
    );
  }
}

void main() {
  test(
    'stale empty PowerSync hydration does not clear a child created during it',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final storage = _RacingStorageService(prefs);

      const userId = '10000000-0000-4000-8000-000000000011';
      const familyId = '20000000-0000-4000-8000-000000000022';
      final now = DateTime.utc(2027, 1, 1, 12);

      final ghost = ChildProfile(
        id: '30000000-0000-4000-8000-000000000033',
        name: 'Ghost',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: const [],
        resetFrequency: ResetFrequency.daily,
        lastResetAt: now,
      );
      await storage.saveAuthUsers([
        UserAccount(
          id: userId,
          email: 'parent@example.com',
          provider: AuthProvider.email,
          familyId: familyId,
          createdAt: now,
        ),
      ]);
      await storage.saveFamilies([
        Family(
          id: familyId,
          ownerId: userId,
          name: 'Test Family',
          createdAt: now,
        ),
      ]);
      await storage.saveFamilyMembers([
        FamilyMember(
          familyId: familyId,
          userId: userId,
          role: FamilyRole.owner,
          joinedAt: now,
        ),
      ]);
      await storage.saveCurrentUserId(userId);
      await storage.saveProfiles([ghost]);
      await storage.saveActiveChildId(ghost.id);

      final directory = await Directory.systemTemp.createTemp(
        'mercy_chart_race_',
      );
      final service = await PowerSyncService.open(
        legacyStorage: storage,
        databasePath: '${directory.path}/test.sqlite',
        initializeSupabase: false,
      );
      addTearDown(() async {
        await service.dispose();
        if (directory.existsSync()) {
          await directory.delete(recursive: true);
        }
      });
      await service.onSignedIn(userId: userId, familyId: familyId);

      // Simulate a sync snapshot arriving after the stale cache was left
      // behind while the database momentarily has no children.
      await service.database.writeTransaction((tx) async {
        for (final table in ['x_marks', 'prizes', 'chart_state', 'children']) {
          await tx.execute('DELETE FROM "$table"');
        }
      });

      final noah = ChildProfile(
        id: '40000000-0000-4000-8000-000000000044',
        name: 'Noah',
        avatarEmoji: '🌟',
        avatarColorValue: 0xFF2D7D6F,
        prizes: [
          PrizeConfig(
            id: '50000000-0000-4000-8000-000000000055',
            name: 'Ice cream treat',
            emoji: '🍦',
            category: PrizeCategory.treat,
            colorValue: 0xFFE09132,
            period: PrizePeriod.daily,
            isActive: true,
          ),
        ],
        resetFrequency: ResetFrequency.daily,
        lastResetAt: now,
      );

      // The hydration already read the empty database before this hook runs.
      // A user creates their child while that stale snapshot is in flight.
      storage.onEmptySnapshotApply = () async {
        await service.createChild(noah);
        await storage.saveProfiles([noah]);
        await storage.saveActiveChildId(noah.id);
      };

      await service.hydrateChartCacheFromPowerSync(storage);

      expect(storage.loadProfiles().map((profile) => profile.id), [
        noah.id,
      ], reason: 'a stale empty hydration must not wipe the new child');
      expect(
        storage.loadActiveChildId(),
        noah.id,
        reason: 'the new child should remain selected',
      );
    },
  );
}

import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'data/powersync/app_config.dart';
import 'data/powersync/powersync_providers.dart';
import 'data/powersync/powersync_service.dart';
import 'data/services/storage_service.dart';
import 'ui/core/state/chart_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final storageService = StorageService(prefs);

  // Initialize the singleton PowerSync database (documents directory) and
  // migrate legacy SharedPreferences data once. When cloud configuration is
  // absent the database still opens and all reads/writes remain local.
  final appConfig = AppConfig.fromEnvironment();
  developer.log(
    'Startup config: $appConfig '
    '(supabaseUrl: ${appConfig.supabaseUrl.isEmpty ? "MISSING" : appConfig.supabaseUrl}, '
    'powersyncUrl: ${appConfig.powersyncUrl.isEmpty ? "MISSING" : appConfig.powersyncUrl})',
    name: 'MercyChart.PowerSync',
  );

  PowerSyncService? powerSyncService;
  try {
    powerSyncService = await PowerSyncService.open(
      config: appConfig,
      legacyStorage: storageService,
    );
    developer.log(
      'PowerSync initialized '
      '(cloudConfigured: ${powerSyncService.isCloudConfigured}, '
      'hasSupabaseClient: ${powerSyncService.supabaseClient != null}, '
      'hasSession: ${powerSyncService.supabaseClient?.auth.currentSession != null})',
      name: 'MercyChart.PowerSync',
    );
  } on Object catch (error, stackTrace) {
    developer.log(
      'PowerSync initialization failed; falling back to local storage.',
      name: 'MercyChart.PowerSync',
      error: error,
      stackTrace: stackTrace,
    );
  }

  runApp(
    ProviderScope(
      overrides: [
        storageServiceProvider.overrideWithValue(storageService),
        powerSyncServiceProvider.overrideWithValue(powerSyncService),
      ],
      child: const MercyChartApp(),
    ),
  );
}

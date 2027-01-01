import 'dart:developer' as developer;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  // Initialize PowerSync as the durable local store and import any legacy
  // SharedPreferences app data once. Without cloud credentials it stays local.
  final appConfig = AppConfig.fromEnvironment();
  developer.log(
    'Startup config: $appConfig '
    '(supabaseUrl: ${appConfig.supabaseUrl.isEmpty ? "MISSING" : appConfig.supabaseUrl}, '
    'powersyncUrl: ${appConfig.powersyncUrl.isEmpty ? "MISSING" : appConfig.powersyncUrl})',
    name: 'MercyChart.PowerSync',
  );

  if (!appConfig.isCloudEnabled) {
    throw StateError(
      'Supabase Auth and PowerSync must be configured to use Mercy Chart. '
      'Run with --dart-define-from-file=.client.env.',
    );
  }

  SupabaseClient? supabaseClient;
  try {
    await Supabase.initialize(
      url: appConfig.supabaseUrl,
      publishableKey: appConfig.supabasePublishableKey,
    );
    supabaseClient = Supabase.instance.client;
  } on Exception catch (error, stackTrace) {
    developer.log(
      'Supabase Auth initialization failed; refusing to run without account authentication.',
      name: 'MercyChart.Auth',
      error: error,
      stackTrace: stackTrace,
    );
    rethrow;
  }

  final PowerSyncService powerSyncService;
  try {
    powerSyncService = await PowerSyncService.open(
      config: appConfig,
      legacyStorage: storageService,
      supabaseClient: supabaseClient,
      initializeSupabase: false,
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
      'PowerSync initialization failed; refusing to run without its local database.',
      name: 'MercyChart.PowerSync',
      error: error,
      stackTrace: stackTrace,
    );
    rethrow;
  }

  runApp(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(appConfig),
        supabaseClientProvider.overrideWithValue(supabaseClient),
        storageServiceProvider.overrideWithValue(storageService),
        powerSyncServiceProvider.overrideWithValue(powerSyncService),
      ],
      child: const MercyChartApp(),
    ),
  );
}

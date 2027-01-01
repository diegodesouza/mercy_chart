import 'package:flutter/foundation.dart';

/// Build-time configuration for Supabase and PowerSync Cloud.
///
/// Values are supplied with `--dart-define`; Supabase Auth is required to
/// launch the app, while PowerSync connectivity may be temporarily offline.
@immutable
class AppConfig {
  const AppConfig({
    this.supabaseUrl = '',
    this.supabasePublishableKey = '',
    this.powersyncUrl = '',
  });

  factory AppConfig.fromEnvironment() {
    return const AppConfig(
      supabaseUrl: String.fromEnvironment('SUPABASE_URL'),
      supabasePublishableKey: String.fromEnvironment(
        'SUPABASE_PUBLISHABLE_KEY',
      ),
      powersyncUrl: String.fromEnvironment('POWERSYNC_URL'),
    );
  }

  final String supabaseUrl;
  final String supabasePublishableKey;
  final String powersyncUrl;

  bool get hasSupabase =>
      supabaseUrl.trim().isNotEmpty && supabasePublishableKey.trim().isNotEmpty;

  bool get hasPowerSync => powersyncUrl.trim().isNotEmpty;

  /// True when both Supabase Auth and the PowerSync endpoint are configured.
  bool get isCloudEnabled => hasSupabase && hasPowerSync;

  AppConfig copyWith({
    String? supabaseUrl,
    String? supabasePublishableKey,
    String? powersyncUrl,
  }) {
    return AppConfig(
      supabaseUrl: supabaseUrl ?? this.supabaseUrl,
      supabasePublishableKey:
          supabasePublishableKey ?? this.supabasePublishableKey,
      powersyncUrl: powersyncUrl ?? this.powersyncUrl,
    );
  }

  @override
  String toString() =>
      'AppConfig(supabase: $hasSupabase, powerSync: $hasPowerSync)';
}

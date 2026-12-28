import 'package:powersync/powersync.dart';

/// PowerSync local SQLite schema.
///
/// The first seven tables mirror the Supabase canonical schema (MC-041) and
/// the Sync Stream queries in `powersync/sync-config.yaml` (MC-042). The
/// `local_*` tables are device-only: credentials/accounts, device preferences
/// and the legacy family snapshot used by the compatibility layer. They never
/// enter the upload queue.
const Schema mercyChartSchema = Schema([
  Table('families', [
    Column.text('name'),
    Column.text('owner_id'),
    Column.text('created_at'),
  ]),
  Table('family_members', [
    Column.text('family_id'),
    Column.text('user_id'),
    Column.text('role'),
    Column.text('joined_at'),
  ]),
  Table('children', [
    Column.text('family_id'),
    Column.text('name'),
    Column.text('avatar_url'),
    Column.text('created_at'),
    // Local-first fields preserved across devices.
    Column.text('avatar_emoji'),
    Column.integer('avatar_color'),
    Column.text('reset_frequency'),
    Column.integer('total_xs_placed'),
    Column.integer('prizes_earned'),
    Column.integer('prize_claimed_this_cycle'),
  ]),
  Table('prizes', [
    Column.text('child_id'),
    Column.text('name'),
    Column.text('image_url'),
    Column.text('theme_color'),
    Column.text('category'),
    Column.text('period'),
    Column.integer('is_active'),
    Column.text('created_at'),
    Column.text('emoji'),
  ]),
  Table('x_marks', [
    Column.text('child_id'),
    Column.text('timestamp'),
    Column.text('note'),
    Column.text('created_by'),
    Column.text('created_at'),
    Column.text('prize_id'),
    Column.text('prize_name'),
    Column.text('prize_emoji'),
    Column.integer('prize_awarded'),
  ]),
  Table('chart_state', [
    Column.text('child_id'),
    Column.integer('x_count'),
    Column.text('last_reset_at'),
    Column.text('reset_mode'),
  ]),
  Table('invites', [
    Column.text('family_id'),
    Column.text('code'),
    Column.text('expires_at'),
    Column.text('created_by'),
    Column.text('created_at'),
    Column.text('used_at'),
    Column.text('used_by'),
    Column.text('cancelled_at'),
    Column.text('invalidated_at'),
  ]),
  // Device-only tables (never uploaded / never downloaded).
  Table.localOnly('local_auth_users', [
    Column.text('email'),
    Column.text('provider'),
    Column.text('family_id'),
    Column.text('created_at'),
    Column.text('password_hash'),
  ]),
  Table.localOnly('local_preferences', [
    Column.text('key'),
    Column.text('value'),
  ]),
  Table.localOnly('local_cloud_snapshots', [
    Column.text('family_id'),
    Column.text('payload'),
  ]),
]);

/// Names of the synced tables, used when filtering update notifications.
const Set<String> syncedTableNames = {
  'families',
  'family_members',
  'children',
  'prizes',
  'x_marks',
  'chart_state',
  'invites',
};

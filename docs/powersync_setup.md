# PowerSync + Supabase Setup (MC-041…MC-050)

Mercy Chart requires a permanent Supabase Auth account and PowerSync
configuration before showing family or chart data. PowerSync keeps that
account's data in a local SQLite database for offline use and syncs it to
Supabase when connected.

## 1. Supabase schema (MC-041)

Apply the migration in the Supabase SQL editor or with the Supabase CLI:

```bash
supabase db push
# or: psql "$SUPABASE_DB_URL" -f supabase/migrations/20261227000001_mercy_chart_schema.sql
```

It creates the seven canonical tables (`families`, `family_members`,
`children`, `prizes`, `x_marks`, `chart_state`, `invites`), enables RLS on all
of them, and adds membership-scoped policies plus `accept_family_invite(text)`.

## 2. PowerSync Cloud instance (MC-042)

1. Create a PowerSync Cloud instance (free tier: 2 GB/month, 50 clients).
2. Apply the account-hardening migration after the base schema. It adds
   restrictive policies that reject anonymous Auth users and revokes direct
   table access from the unauthenticated `anon` role. Then apply
   `20270101050000_family_members_self_select.sql` so users can read their own
   membership row during family bootstrap.
3. Run `supabase/powersync_role.sql` in Supabase after replacing the password.
   It creates `powersync_role` with `REPLICATION BYPASSRLS`, grants `SELECT` on
   all `public` tables, and creates the `powersync` logical replication
   publication for the seven synced tables.
4. Add a Supabase database connection in PowerSync using
   `postgresql://powersync_role:<password>@db.<project-ref>.supabase.co:5432/postgres`.
5. Under **Client Auth**, enable **Use Supabase Auth** (JWT verified against
   the project's JWKS endpoint).
6. Disable anonymous sign-ins in Supabase Auth settings and deploy
   `powersync/sync-config.yaml` (Sync Streams, edition 3). The config uses one
   auto-subscribed `chart_data` stream with a `my_families` CTE
   (`SELECT family_id FROM family_members WHERE user_id = auth.user_id()`)
   shared across all seven synced tables, so a user only receives rows for
   owned or joined families. The Flutter client does not create stream
   subscriptions explicitly. Do not add boolean JWT-claim filters such as
   `auth.parameter('is_anonymous') = false`; in Sync Streams they evaluate to
   no rows for valid JWTs and leave the client with an empty sync state.
   Anonymous sessions are blocked by the app and by Supabase Auth settings.
   Deploy changes with `powersync deploy sync-config --directory powersync`.

## 3. Flutter configuration (MC-043 / MC-044)

For web builds, install the PowerSync SQLite WebAssembly and worker assets
after `flutter pub get` and whenever the PowerSync package is upgraded:

```bash
flutter pub run powersync:setup_web
```

Put only the three client settings below in `.client.env`. Do not put Supabase
secret keys, database passwords, or JWT secrets in a file passed to Flutter:

```bash
SUPABASE_URL=https://<project-ref>.supabase.co
SUPABASE_PUBLISHABLE_KEY=<publishable-key>
POWERSYNC_URL=https://<instance>.powersync.journeyapps.com
```

Run the app with:

```bash
flutter run --dart-define-from-file=.client.env
```

Missing Supabase or PowerSync configuration stops startup rather than opening
the chart in an unauthenticated mode. PowerSync can be temporarily offline
after a user has signed in; local changes remain in that account's database
until sync succeeds.

Supabase Auth initializes before the app is shown. Anonymous sessions are
rejected by the app and cannot sync through PowerSync. Signing out clears the
local PowerSync database after pending uploads drain; sign-out is blocked while
uploads remain queued, so pending data cannot be lost or uploaded under a
different account.

What is wired in code:

- `lib/data/powersync/powersync_schema.dart` — `Schema` matching the tables.
- `lib/data/powersync/powersync_service.dart` — singleton `PowerSyncDatabase`
  (through `powerSyncServiceProvider`), query subscriptions, write path,
  invite operations, one-time import, cache hydration, and sync indicator
  stream.
- `lib/data/powersync/supabase_authenticator.dart` — `SupabaseAuthenticator`
  implementing PowerSync v2 `Authenticator` using the Supabase access token.
- `lib/data/powersync/mutation_uploader.dart` — `SupabaseMutationUploader`
  implementing PowerSync v2 `MutationUploader`, converting SQLite integer
  booleans to Postgres booleans and applying writes through
  `backend_write_executor.dart` without requesting returned rows, so RLS
  `RETURNING` checks cannot reject membership bootstrap. Local-only guest rows
  and their dependent
  chart rows are skipped without entering upload transactions. Permanent
  RLS/permission rejections are skipped and recorded in the local
  `sync_dead_letters_v1` preference (capped at 100 entries) so one rejected
  mutation cannot wedge later transactions; network and other transient
  PostgREST errors remain queued for retry. On owner sign-in, the app adopts
  the existing Supabase family ID when a restored local family ID is stale,
  repairs a missing local membership, and re-mirrors cached chart data so
  family-scoped RLS can authorize its writes.
- `AuthController` calls `onSignedIn()` → `db.connect(...)` and
  `onSignedOut()` → `db.disconnectAndClear()`. If cloud connect fails, the sync
  indicator switches to unavailable and the service retries with backoff
  instead of silently staying offline.

## 4. Local data migration (MC-050)

At startup, `PowerSyncService.open()` performs an idempotent legacy import only
when the PowerSync database's local `legacy_shared_preferences_import_v2`
marker is absent. Families and owner memberships are mirrored before chart rows
so the upload queue is ordered `families` → `family_members` → `children` and
their dependents. Chart rows are inserted without overwriting existing
PowerSync rows; family and account rows only fill missing records. The marker
is written after the import succeeds. Then the app hydrates its synchronous
in-memory compatibility cache from PowerSync and removes the old SharedPreferences copies
of profiles, history, families, memberships, invites, and legacy snapshots.

After cutover, PowerSync's local SQLite database is the durable source for
chart and family data, whether or not the device is online. SharedPreferences
is retained for device-only settings and authentication metadata such as
theme, PIN, and session state. The cache exists for synchronous legacy service
APIs; it is not another durable copy. The PowerSync database is cleared on
sign-out to prevent a later account on the same device from seeing prior local
rows. Anonymous sessions and their local data are discarded at startup.
Sign-out is blocked until queued writes have uploaded; the user can sign
back in to retry when connectivity returns.

Legacy family import and subsequent writes are scoped to the signed-in user's
active family. A family row is only eligible when its owner ID matches that
user; member and invite writes require the corresponding active-family
permissions. Unrelated or stale local family records are not uploaded under
the current account.

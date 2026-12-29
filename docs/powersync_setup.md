# PowerSync + Supabase Setup (MC-041…MC-050)

Mercy Chart is local-first. The app opens a PowerSync-managed SQLite database
on every launch. Without cloud credentials it never connects, and every read
and write continues to work offline.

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
2. Run `supabase/powersync_role.sql` in Supabase after replacing the password.
   It creates `powersync_role` with `REPLICATION BYPASSRLS`, grants `SELECT` on
   all `public` tables, and creates the `powersync` logical replication
   publication for the seven synced tables.
3. Add a Supabase database connection in PowerSync using
   `postgresql://powersync_role:<password>@db.<project-ref>.supabase.co:5432/postgres`.
4. Under **Client Auth**, enable **Use Supabase Auth** (JWT verified against
   the project's JWKS endpoint).
5. Deploy `powersync/sync-config.yaml` (Sync Streams, edition 3). It defines
   one auto-subscribed stream, `family_data`, with the seven family-scoped
   queries. Validate it in the dashboard and confirm each client only receives
   rows for families it belongs to.

## 3. Flutter configuration (MC-043 / MC-044)

Pass the public client settings at build/run time:

```bash
flutter run --dart-define-from-file=.env
```

Or pass the values explicitly:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable-key> \
  --dart-define=POWERSYNC_URL=https://<instance>.powersync.journeyapps.com
```

Without these defines the app runs in offline mode: `PowerSyncDatabase` is
still created with the application documents directory, but `connect()` is not
called.

What is wired in code:

- `lib/data/powersync/powersync_schema.dart` — `Schema` matching the tables.
- `lib/data/powersync/powersync_service.dart` — singleton `PowerSyncDatabase`
  (through `powerSyncServiceProvider`), query subscriptions, write path,
  invite operations, migration, and sync indicator stream.
- `lib/data/powersync/supabase_authenticator.dart` — `SupabaseAuthenticator`
  implementing PowerSync v2 `Authenticator` using the Supabase access token.
- `lib/data/powersync/mutation_uploader.dart` — `SupabaseMutationUploader`
  implementing PowerSync v2 `MutationUploader`, converting SQLite integer
  booleans to Postgres booleans and applying writes through
  `backend_write_executor.dart`. RLS/permission errors are skipped; network and
  other errors are rethrown so PowerSync retries.
- `AuthController` calls `onSignedIn()` → `db.connect(...)` and
  `onSignedOut()` → `db.disconnect()`.

## 4. Local data migration (MC-050)

On the first launch after upgrading, `PowerSyncService.migrateFromLegacy()`
checks the SharedPreferences flag `mercy_chart_powersync_migration_v1`. If it
is absent it reads the existing profiles/chart history and writes children,
prizes, chart_state and x_marks into SQLite using `INSERT OR IGNORE`, then sets
the flag. Running it again is a no-op. Signed-in users upload those rows on the
next sync; offline users keep them locally until they sign in.

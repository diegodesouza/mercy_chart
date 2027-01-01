---
name: debugging-powersync-supabase-sync
description: Use when PowerSync + Supabase rows disappear, revert to an empty screen, or fail to persist after writes appear successful — especially with HTTP 201 responses, "All changes synced", Sync Streams edition 3, RLS, or local SQLite rows being deleted after upload/hydration.
---

# Debugging PowerSync + Supabase Sync

## Overview

Writes and sync downloads are independent paths. An HTTP 201 confirms an insert was accepted; it does **not** confirm the row is visible to PowerSync's download stream. PowerSync checkpoints are authoritative: if a synced table row is absent from the server stream, the client deletes its local copy.

**Core principle:** Prove which layer drops the row — upload, stream download, or hydrate/cache — before changing code.

## Symptoms and First Check

| Symptom | Likely layer | First check |
|---|---|---|
| POST returns 403/401 | Upload / RLS | Request headers (`Prefer`, `select`) and write policy |
| POST returns 201 but row disappears later | Download stream | Local row counts before/after upload and after hydrate |
| "All changes synced" but UI is empty | Download stream / hydrate | Query local SQLite table count directly |
| Works offline, fails online | Download stream overwrites local | Pause sync after upload and inspect stream results |
| Duplicate/upsert write fails only on `family_members` | RLS SELECT during RETURNING/conflict | Direct REST call without `Prefer`/representation |

## Step 1: Prove Where the Row Dies

Add temporary logging (remove before finishing) around the uploader and hydration:

1. Count local SQLite rows immediately before upload.
2. Upload the queued transaction, then count rows again.
3. Count rows after the next checkpoint/hydrate.

Interpretation:

- **Present before upload, missing after upload:** upload path or queue completed without remote write.
- **Present after upload, 0 after hydrate:** authoritative download does not include the row, so sync deletes it locally.
- **Present in SQLite, UI empty:** cache hydration/resolution bug (family ID mismatch, active-family resolution).

Verify remote rows where possible using an authenticated user request. A service-role key may not have table grants; a 403 from `service_role` does not prove the app user's rows are missing.

## Step 2: Fix the Upload Path (Supabase/PostgREST + RLS)

A successful insert checks `WITH CHECK`; returning rows also checks `SELECT`. Upserts/duplicate-ignoring inserts can check `SELECT` too.

Diagnose with direct REST requests against the same table:

- Plain `POST` with no `Prefer` and no `.select()` succeeds (201).
- `POST ...?on_conflict=...` with `Prefer: resolution=ignore-duplicates` or `return=representation` fails (403) when the SELECT policy cannot see the new row.

Fixes:

- Omit `.select()` / representation on writes when the app does not need returned rows.
- For idempotent membership bootstrap, use a plain insert and treat Postgres `23505` duplicate-key as success instead of `ignoreDuplicates` upsert.
- Add a self-visibility SELECT policy for membership rows, e.g.:
  - `user_id = auth.uid()` OR `public.is_family_member(family_id)`
  - Put it in a **new** migration; never edit an applied migration.
- Queue dependent rows in order: `families` → `family_members` → children and chart rows.
- Dead-letter permanent RLS/permission rejections so one bad mutation does not wedge the queue; retry transient/network failures.

## Step 3: Fix the Download Stream

When remote rows exist (or writes return 201) but local rows are deleted at checkpoint, inspect and redeploy the actual PowerSync sync config.

```bash
powersync status --directory powersync
powersync fetch config --directory powersync
powersync deploy sync-config --directory powersync --dry-run
powersync deploy sync-config --directory powersync
```

Confirm the CLI is targeting the same instance used by the client (`cli.yaml` `instance_id` vs the client's `POWERSYNC_URL` host prefix).

Isolation technique:

1. Deploy a temporary stream that selects `*` from the affected tables with no filters and retest.
2. If rows persist, restore the real filters and simplify one piece at a time until rows disappear.
3. If still empty, the write/token/replication side is the problem, not the filter.

### Sync Streams edition 3 pitfalls

- **Boolean JWT-claim filters can yield zero rows.** Filters like `auth.parameter('is_anonymous') = false` evaluated to an empty stream for valid Supabase JWTs. Remove such filters; reject anonymous users in the app/Auth settings and scope data by `auth.user_id()` membership.
- **Deeply nested correlated subqueries/OR chains were unreliable.** Prefer one auto-subscribed stream with a shared CTE and multiple queries:

```yaml
config:
  edition: 3
streams:
  chart_data:
    auto_subscribe: true
    with:
      my_families: |
        SELECT family_id FROM family_members
        WHERE user_id = auth.user_id()
    queries:
      - SELECT * FROM families WHERE id IN my_families
      - SELECT * FROM family_members WHERE family_id IN my_families
      - SELECT * FROM children WHERE family_id IN my_families
      - |
        SELECT prizes.* FROM prizes
        JOIN children ON prizes.child_id = children.id
        WHERE children.family_id IN my_families
```

- The PowerSync replication role typically has `REPLICATION BYPASSRLS` and `SELECT` grants. **RLS is not the sync-download authorization boundary** — the stream query and its `auth.user_id()` predicates are. Do not assume RLS policies filter synced rows.
- A single auto-subscribed multi-query stream avoids separate stream overlap/duplication; make sure every synced table has a query and each query emits the table's columns (use `alias.*` in joins).
- An empty initial checkpoint deletes local rows. Do not treat locally queued rows as durable until the stream returns them.

## Step 4: Verify End to End

- **Browser/app flow:** create an account, add a child, assert the child's name renders (not the welcome screen), then reload and assert it still renders after a fresh sync.
- **Local data:** count affected SQLite tables after sync; they should remain non-zero.
- **Regression tests:**
  - Sync config test asserting the CTE, `auth.user_id()`, all synced tables, and absence of the boolean-claim filter.
  - Migration test asserting the self-select policy (`user_id = auth.uid()` and membership helper).
  - Write executor test asserting no representation / no `ignoreDuplicates` header on membership inserts and duplicate-key handling.
- Run targeted tests, the full test suite, and static analysis. Compare full-suite failures against the pre-existing baseline so unrelated failures are not attributed to the fix.
- Never print `.env` secrets or pass server secrets into client build defines; use a client-only env file.

## Common Mistakes

| Mistake | Fix |
|---|---|
| Treating 201 as "sync will deliver it" | Verify the stream actually selects the row |
| Fixing only RLS and stopping | Also verify PowerSync sync config and local checkpoint behavior |
| Editing an applied migration | Add a new migration with a new timestamp |
| Blaming service-role 403 for missing data | Query as the authenticated user or inspect via replication |
| Leaving temporary debug prints | Remove all instrumentation before final verification |
| Assuming RLS scopes PowerSync downloads | Scope the sync stream query itself |

# Normalized chart records (“New Chart”) — design

## Intent

A child is one lasting person. Their chart is a series of separate chart
periods over time. Each period has its own start date, prize layout, reset
cadence, current state, and X-mark results. This lets us later compare periods
and ask why a child behaved better or worse: was it the prize, the reset
cadence, the time of year, or something else?

Today a child profile owns the prizes, reset cadence, counters, state, and X
marks directly. There is no record of a chart period, so changing prizes or
resetting overwrites the only copy of the configuration.

We will make the chart the owning record for its configuration and results.
The existing “Start Fresh” action stays an in-place reset of the current chart.
A new **“New Chart”** action archives the current chart and starts a newly
configured chart for the same child.

## Goals

- One child profile per child, shown once in the child switcher and Settings.
- A child can have a sequence of chart records over time.
- Each chart record owns its creation/archive dates, prize configuration,
  reset cadence, chart state, and X marks.
- One active chart per child as seen by the app; concurrent offline creations
  preserve both and resolve deterministically (see “Concurrent chart
  creation”).
- Child names are validated before saving, and a parent can remove a child
  profile together with all of its charts and history.
- Starting a new chart opens chart setup prefilled for that child, allows
  editing prizes and reset cadence, and saves a new active chart.
- The previous chart, including its configuration and X marks, is preserved
  read-only and visible in History.
- Sync through Supabase + PowerSync keeps all charts and their history
  available on every family device.
- Offline use and pre-sign-in use continue to work.
- The data model is ready for future analytics that compare behavior across
  chart periods by date and configuration.

## Non-goals

- No analytics dashboards or trend charts in this change.
- No multiple active charts for one child.
- No editing or deleting individual archived charts in this change. Removing
  a child removes all of that child’s charts as a whole.
- “Start Fresh” does not create a new chart record; it resets the current one.
- No change to family membership, invites, PIN, or auth rules.

## Approaches considered

1. **Archived config snapshots on the existing tables** — add a synced table
   storing each chart period and a snapshot of its configuration, while prizes,
   state, and X marks stay attached to the child. Smallest schema change, but
   X marks are not truly owned by a chart and analytics would have to map
   dates back to periods heuristically.
2. **Fully normalized chart entities** *(chosen)* — introduce a `charts`
   table; each `chart` belongs to a child and owns its prizes, chart state,
   and X marks through `chart_id`. Cleanest long-term model and exact period
   boundaries for analytics. Requires a migration, sync-config update, and
   updating local writes/upload paths.
3. **Reconfigure the current chart in place** — “New Chart” only opens setup
   and resets. Smallest change, but overwrites the old configuration and
   defeats the analytics goal.

The user chose approach 2.

## Data model

Canonical storage lives in Supabase Postgres and is mirrored 1:1 into the
PowerSync local SQLite schema. Table and column names below are the contract.

### `children` — child identity only

Keeps: `id`, `family_id`, `name`, `avatar_url`, `created_at`, `avatar_emoji`,
`avatar_color`.

Removed (moved to chart records): `reset_frequency`, `total_xs_placed`,
`prizes_earned`, `prize_claimed_this_cycle`.

### `charts` — one row per configured chart period

- `id uuid primary key default gen_random_uuid()`
- `child_id uuid not null references children(id) on delete cascade`
- `created_at timestamptz not null default now()` — period start
- `archived_at timestamptz null` — period end; `null` means the active chart
- `reset_frequency text not null default 'daily' check (daily/weekly/manual)`
- `total_xs_placed integer not null default 0` — chart-lifetime counter,
  preserved across Start Fresh resets within this chart
- `prizes_earned integer not null default 0` — same scope as above

Constraints and indexes:

- Check `archived_at is null or archived_at >= created_at`.
- Index `(child_id, created_at)` for history/analytics queries.
- No database unique constraint on active charts. Offline devices can create
  a new chart concurrently; a unique constraint would make PowerSync upload
  fail and wedge the queue. Instead the app treats a child’s newest
  non-archived chart (`created_at`, tie-break `id`) as active. Any other
  non-archived chart is shown/treated as archived, ending at the winning
  chart’s `created_at`; every device computes the same winner, and the app
  opportunistically persists that computed `archived_at` on the next write.
  Both charts and their data are preserved.

A chart’s prize layout is its rows in `prizes`. A chart’s cadence is
`charts.reset_frequency`. Archived chart rows are treated as read-only by the
app; the database does not need a trigger for that in this change.

If another device archives a chart while this device is offline, writes this
device already queued for that chart are allowed to land and remain part of
that chart’s history; the UI simply stops offering edits once the archive is
synced. Writes to a superseded chart never affect the new active chart.

### `prizes`

- Add `chart_id uuid not null references charts(id) on delete cascade`.
- Remove `child_id`.
- Keep existing columns (`name`, `image_url`, `theme_color`, `category`,
  `period`, `is_active`, `created_at`, `emoji`).
- Index becomes `(chart_id, is_active)`.

Each chart gets its own prize rows, with new prize IDs when a new chart is
created. Archived charts keep their exact original prize rows.

### `chart_state`

- Add `chart_id uuid not null unique references charts(id) on delete cascade`.
- Remove `child_id`.
- Remove `reset_mode` (cadence now lives only on `charts`).
- Add `prize_claimed_this_cycle boolean not null default false` (moved from
  `children`; reset by Start Fresh).
- Keep `x_count` (0–3) and `last_reset_at`.

One state row per chart.

### `x_marks`

- Add `chart_id uuid not null references charts(id) on delete cascade`.
- Remove `child_id`.
- Keep the prize-at-stake snapshot (`prize_id`, `prize_name`, `prize_emoji`,
  `prize_awarded`), `timestamp`, `note`, `created_by`, `created_at`.
- Index becomes `(chart_id, "timestamp" desc)`.

Every X mark belongs to exactly one chart, so archived chart results never mix
with the active chart.

### Why store counters on `charts`

`total_xs_placed` and `prizes_earned` are chart-level running totals, matching
the current “total” and “earned” displays and surviving Start Fresh. A child’s
lifetime totals are the sum across all their charts. X-mark totals and
per-period behavior can also be derived from `x_marks` by `chart_id` and date.

## Supabase migration and security

Add a new migration; do not edit applied migrations.

1. Create `charts` with constraints and indexes.
2. For every existing child, insert one active chart:
   - `child_id = child.id`
   - `created_at = child.created_at`
   - `archived_at = null`
   - `reset_frequency = child.reset_frequency`
   - `total_xs_placed = child.total_xs_placed`
   - `prizes_earned = child.prizes_earned`
3. Add `chart_id` to `prizes`, `chart_state`, and `x_marks`, backfill from
   each row’s `child_id` to that child’s chart, then set `not null` and add
   foreign keys/cascade.
4. Move `prize_claimed_this_cycle` from `children` into `chart_state`,
   backfilling existing state rows from the child.
5. Set `chart_state` unique on `chart_id`, drop `chart_state.child_id` and
   `reset_mode`.
6. Drop `prizes.child_id` and `x_marks.child_id` and their old indexes; create
   the new chart-based indexes.
7. Drop the moved columns from `children`.
8. Update RLS:
   - Add `private`/public security-definer helper
     `is_chart_family_member(target_chart_id uuid)` checking the chart’s child
     belongs to the caller’s family (mirroring `is_child_family_member`).
   - Add `charts` policies: select/insert/update/delete for family members via
     the chart’s child; mirror the existing permissive policy pattern.
   - Rewrite `prizes`, `chart_state`, and `x_marks` policies to use
     `is_chart_family_member(chart_id)`.
   - Add restrictive `charts_require_permanent_user` policy matching the other
     tables so anonymous accounts cannot access charts.
   - Grant table privileges on `charts` to `authenticated`; keep RLS as the
     authorization boundary.
9. Update the `family_members` self-select migration issue separately; do not
   fold unrelated migration changes into this one.

Deployment order: apply the SQL migration before/with the PowerSync sync-config
redeploy, then ship the app build. Old clients cannot write the removed
columns, so this is a coordinated release.

## PowerSync and sync behavior

Update `powersync/sync-config.yaml` `chart_data` stream:

- Add a `charts` query joining `charts -> children` filtered by `my_families`.
- Change `prizes`, `x_marks`, and `chart_state` queries to join through
  `charts -> children` instead of `child_id -> children`.
- Redeploy the sync config service after the SQL migration.

Update `lib/data/powersync/powersync_schema.dart`:

- Add `charts` to the synced schema and `syncedTableNames`.
- Remove `child_id`/`reset_mode` from the schema definitions as appropriate and
  add `chart_id`, `charts` fields, and `prize_claimed_this_cycle` on
  `chart_state`. Keep the schema in sync with Postgres.

Update write/upload paths:

- `mutation_uploader.dart`: allow `charts`; resolve family ownership for
  chart-dependent rows (`prizes`, `x_marks`, `chart_state`) via
  `chart_id -> charts -> children -> family_id`. Update boolean-column
  handling and guest-family rebasing for the new tables.
- `_mirrorChartData` in `powersync_service.dart`: mirror normalized child,
  chart, prize, chart-state, and X-mark data; preserve archived charts and
  their children instead of deleting rows merely because they are not in the
  active-chart aggregate.
- Direct PowerSync operations:
  - `createChild` inserts child + first active chart + its prizes + state.
  - New `createChart` archives the current active chart and inserts the new
    active chart, its prizes, and state in one exclusive serialized write.
  - `placeX`, `resetChart`, claim, undo, and note edits operate through the
    active chart’s ID.
  - Hydration reads all children and their charts; active profile comes from
    the non-archived chart; archived chart records and their marks are
    available for History.
- Keep the existing chart-cache revision, write-epoch, and exclusive-queue
  race protections; extend them to cover the new chart rows.

## Local/offline storage and domain models

`StorageService` keeps the synchronous cache used by existing UI code, but the
cache is normalized enough to represent multiple charts per child:

- Persist child identity plus chart records (config, state, stats, marks) so
  offline/pre-sign-in mode supports New Chart, History archives, resets, and
  auto-resets without PowerSync.
- Legacy cached profiles migrate on load: each existing profile becomes a
  child plus one active chart whose config/state/marks come from the profile.
- When PowerSync is active, SQLite is the source of truth and the cache is a
  mirror of the active chart aggregate plus archived chart records.
- Keep `ChartProfile`/`ChildProfile` as a UI-facing aggregate for the active
  chart; add a canonical `ChartRecord` model (id, childId, createdAt,
  archivedAt, resetFrequency, prizes, state, stats, marks). `ChildProfile`
  exposes `chartId` and continues to provide the convenience getters used by
  screens. `XMark` gains `chartId` in addition to its existing `childId` view.

## Child profile rules

### Name validation

Apply the same validation when adding a child, renaming a child, or creating a
new chart for a child:

- Required: trimmed name must be non-empty; whitespace-only input is rejected
  with “Please enter a name.”
- Trim leading and trailing whitespace before saving. Internal spaces are
  kept.
- Maximum 40 characters after trimming.
- Reject line breaks and control characters.
- Unique within the family, case-insensitive, compared after trimming:
  “A child named … already exists.” When editing, exclude the child being
  edited from the check. Different families may use the same name.
- Validate in the setup form and again in the domain/controller layer so
  offline and non-form callers cannot bypass it. Existing legacy names are not
  truncated on load; the rules apply the next time the name is edited.

### Removing a child

Parents can remove a child profile from the child list in Settings and from
the child’s edit screen via an explicit **Remove Child** action.

- PIN-gated when a PIN is set, matching edit/reset.
- Confirmation dialog states that this permanently removes the child, all
  active and archived charts, their prizes, state, and X-mark history, and
  that the removal syncs to every family device. Destructive button label:
  “Remove Child”.
- On confirmation, remove the child identity and cascade every chart and its
  prizes, chart state, and X marks, including archived charts. Clear the
  child from the local cache; if it was the selected child, select another
  child or show the empty welcome screen.
- The removal works offline and is queued for sync like other writes. Queued
  writes from another device for a child/chart that no longer exists are
  discarded during upload/reconciliation rather than retried forever, so the
  sync queue does not wedge.

## Chart lifecycle behavior

- **Add child**: validates the name, then creates child identity and first
  active chart with the setup prizes/cadence, 0 Xs, `last_reset_at = now`.
- **Edit chart** (existing setup flow): edits child name/avatar and the active
  chart’s prizes/cadence/state. Archived charts are not editable.
- **Start Fresh / Reset**: resets the active chart state in place to 0 Xs,
  clears `prize_claimed_this_cycle`, sets `last_reset_at = now`; keeps chart
  ID, configuration, chart counters, and all marks in History.
- **New Chart**: PIN-gated if a PIN exists. Opens chart setup in a new-chart
  mode:
  - child name/avatar are shown but locked;
  - active chart’s prizes and reset cadence are prefilled and editable;
  - on save, confirm because the current chart will be archived when it has
    activity. A chart has activity if it has any recorded X marks, a nonzero
    current X count, a claimed prize for the current cycle, or `prizes_earned`
    greater than 0. (Start Fresh does not erase recorded X marks, so a chart
    used earlier still counts as active); then atomically set old chart
    `archived_at = now` and create the new chart with prefilled/edited
    config, new prize IDs, fresh state at 0 Xs, and new `last_reset_at`.
  - cancel changes nothing.

### Concurrent chart creation

Two offline devices can each create a new chart for the same child. Both
charts are kept; the one with the newer `created_at` (tie-break `id`) becomes
the active chart and the other is treated as archived. This rule needs no
database constraint, so uploads succeed and all devices converge. Mutations
queued against a chart that another device archived still land on that chart
and never change the new active chart.
- **Auto-reset (daily/weekly)**: applies only to each child’s active chart,
  using that chart’s reset cadence.
- **Reset All Charts**: resets every active chart in place; archived charts
  stay untouched.
- **Claim prize**: increments the active chart’s `prizes_earned` and sets its
  `prize_claimed_this_cycle`; marks snapshot remains as today.
- **Remove child**: hard-deletes the child and cascades all charts (active and
  archived) and their prizes/state/marks as described under “Removing a
  child”. There is no undo.

## Screens

- **Chart screen**: add a **New Chart** action to the chart actions/menu, PIN
  gated like reset/edit. Start Fresh remains the current reset action. The
  active chart behaves as today. Optionally show chart start date if it fits
  the existing header patterns.
- **Setup screen**: add new-chart mode (`existingProfile` + new-chart flag):
  locked child identity, editable prize layout and reset cadence, title
  “New Chart”, submit label “Start New Chart”.
- **History**: keep existing per-child X-mark history, now spanning all charts
  for that child. Add a chart-period section/list for each child (active and
  archived) showing start/end dates, prize configuration summary, reset
  cadence, and chart totals (X count, prizes earned). Archived charts are
  read-only. This gives immediate visibility into the archived old chart and
  provides the period boundaries analytics will later use.
- **Settings**: child list stays one row per child and edits child/active chart
  as today. Add a **Remove Child** action per child (same PIN gate and
  confirmation as above). Reset All Charts affects active charts only.
- **Setup screen**: show inline field validation for the child name; expose
  Remove Child on the edit screen as well.

## Testing and verification

Follow test-first development for behavior and regression coverage.

- Domain/controller tests: New Chart archives old and starts fresh state;
  Start Fresh does not create a chart; marks/config stay isolated per chart;
  auto-reset and Reset All only touch active charts; legacy profile migration
  creates one active chart; concurrent non-archived charts resolve to the
  newest deterministically and preserve the superseded chart; activity
  confirmation checks marks/current count/claim/prizes earned; child-name
  validation rejects blank/whitespace, over-length, control characters, and
  case-insensitive duplicates (excluding self on edit), and trims names on
  save; removing a child deletes active and archived charts and their rows
  and clears selection.
- PowerSync tests: local schema/read/write mapping for charts, chart-dependent
  uploader family resolution, mirror/hydration preserving archived charts and
  active profile selection, guest rebase with charts, and race guards still
  holding when a New Chart write interleaves with hydration.
- Widget tests: New Chart PIN gate and setup prefill/locking; child-name
  validation messages in setup; Remove Child confirmation/PIN and resulting
  empty/next-child state; History shows archived chart; existing screens still
  work.
- Sync tests: deleting a child removes all chart data locally and remotely;
  stale queued writes for a deleted child/chart are discarded without blocking
  later uploads.
- Verify with targeted tests, full `flutter test`, `flutter analyze`, and web
  build/browser smoke flow (add child, invalid/duplicate name rejection, place
  X, New Chart with changed prize, confirm old chart archived and new chart
  active, reload persists, remove child and confirm it disappears with its
  history).

## Left to the builder

- Exact widget placement/labels for New Chart beyond the behavior above.
- Visual layout of the chart-period list in History, matching current card
  styles.
- Internal file splitting/refactoring to keep `PowerSyncService` and
  `ChartController` manageable.
- Exact local cache JSON shape and legacy migration helper implementation.
- Analytics query/API design (explicitly later work).

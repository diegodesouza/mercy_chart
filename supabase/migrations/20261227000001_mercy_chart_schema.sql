-- Mercy Chart — canonical Postgres schema for Supabase + PowerSync.
--
-- MC-041: schema, constraints, RLS and helper policies.
--
-- The required columns from the product spec are present. A small number of
-- nullable/defaulted columns are added to preserve the existing offline app
-- fields (avatars, prize emoji/colour, reset frequency, award metadata, invite
-- lifecycle) during PowerSync replication. Keep this file in sync with
-- lib/data/powersync/powersync_schema.dart.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------

create table if not exists public.families (
  id uuid primary key default gen_random_uuid(),
  name text,
  owner_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.family_members (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  constraint family_members_family_user_unique unique (family_id, user_id),
  -- A parent belongs to at most one family at a time.
  constraint family_members_user_unique unique (user_id)
);

create table if not exists public.children (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  name text not null,
  avatar_url text,
  created_at timestamptz not null default now(),
  -- Additional local-first fields used by the existing Mercy Chart UI.
  avatar_emoji text not null default '🌟',
  avatar_color bigint not null default 4281171311,
  reset_frequency text not null default 'daily'
    check (reset_frequency in ('daily', 'weekly', 'manual')),
  total_xs_placed integer not null default 0,
  prizes_earned integer not null default 0,
  prize_claimed_this_cycle boolean not null default false
);

create table if not exists public.prizes (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children (id) on delete cascade,
  name text not null,
  image_url text,
  theme_color text,
  category text,
  period text not null default 'daily' check (period in ('daily', 'weekly')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  -- Additional local-first fields used by the existing Mercy Chart UI.
  emoji text not null default '🎁'
);

create table if not exists public.x_marks (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null references public.children (id) on delete cascade,
  "timestamp" timestamptz not null default now(),
  note text check (note is null or char_length(note) <= 200),
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  -- Prize-at-stake snapshot for history analytics.
  prize_id text,
  prize_name text,
  prize_emoji text,
  prize_awarded boolean
);

create table if not exists public.chart_state (
  id uuid primary key default gen_random_uuid(),
  child_id uuid not null unique references public.children (id) on delete cascade,
  x_count integer not null default 0 check (x_count between 0 and 3),
  last_reset_at timestamptz not null default now(),
  reset_mode text not null default 'daily'
    check (reset_mode in ('manual', 'daily', 'weekly'))
);

create table if not exists public.invites (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  code text not null unique check (char_length(code) = 8),
  expires_at timestamptz not null,
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  -- Lifecycle fields mirrored by FamilyInvite; used invites are deleted when
  -- accepted so a code can never be reused.
  used_at timestamptz,
  used_by uuid references auth.users (id) on delete set null,
  cancelled_at timestamptz,
  invalidated_at timestamptz
);

-- ---------------------------------------------------------------------------
-- Indexes
-- ---------------------------------------------------------------------------

create index if not exists family_members_family_idx
  on public.family_members (family_id);
create index if not exists family_members_user_idx
  on public.family_members (user_id);
create index if not exists children_family_idx
  on public.children (family_id, created_at);
create index if not exists prizes_child_active_idx
  on public.prizes (child_id, is_active);
create index if not exists x_marks_child_timestamp_idx
  on public.x_marks (child_id, "timestamp" desc);
create index if not exists invites_family_idx
  on public.invites (family_id);
create index if not exists invites_code_idx
  on public.invites (code);
create index if not exists invites_expiry_idx
  on public.invites (expires_at);

-- ---------------------------------------------------------------------------
-- Membership helper functions
--
-- SECURITY DEFINER avoids recursive RLS evaluation when policies on
-- family_members, children, prizes, x_marks, chart_state and invites need to
-- test membership. search_path is pinned to prevent hijacking.
-- ---------------------------------------------------------------------------

create or replace function public.is_family_member(target_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.family_members fm
    where fm.family_id = target_family_id
      and fm.user_id = auth.uid()
  );
$$;

create or replace function public.is_family_owner(target_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.family_members fm
    where fm.family_id = target_family_id
      and fm.user_id = auth.uid()
      and fm.role = 'owner'
  );
$$;

create or replace function public.is_child_family_member(target_child_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.children c
    join public.family_members fm on fm.family_id = c.family_id
    where c.id = target_child_id
      and fm.user_id = auth.uid()
  );
$$;

revoke all on function public.is_family_member(uuid) from public;
revoke all on function public.is_family_owner(uuid) from public;
revoke all on function public.is_child_family_member(uuid) from public;
grant execute on function public.is_family_member(uuid) to authenticated;
grant execute on function public.is_family_owner(uuid) to authenticated;
grant execute on function public.is_child_family_member(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------

alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.children enable row level security;
alter table public.prizes enable row level security;
alter table public.x_marks enable row level security;
alter table public.chart_state enable row level security;
alter table public.invites enable row level security;

-- families ------------------------------------------------------------------

drop policy if exists "families_select_members" on public.families;
create policy "families_select_members"
  on public.families for select
  to authenticated
  using (owner_id = auth.uid() or public.is_family_member(id));

drop policy if exists "families_insert_owner" on public.families;
create policy "families_insert_owner"
  on public.families for insert
  to authenticated
  with check (owner_id = auth.uid());

drop policy if exists "families_update_owner" on public.families;
create policy "families_update_owner"
  on public.families for update
  to authenticated
  using (public.is_family_owner(id))
  with check (public.is_family_owner(id) and owner_id = auth.uid());

drop policy if exists "families_delete_owner" on public.families;
create policy "families_delete_owner"
  on public.families for delete
  to authenticated
  using (public.is_family_owner(id));

-- family_members -------------------------------------------------------------

drop policy if exists "family_members_select_family" on public.family_members;
create policy "family_members_select_family"
  on public.family_members for select
  to authenticated
  using (public.is_family_member(family_id));

-- Owners may add members. A signed-in user may also add themselves as a
-- 'member' while their family has an active invite. This is the PowerSync
-- upload path for accepting an invite; it is further constrained by the
-- single-family unique constraint above.
drop policy if exists "family_members_insert_owner_or_invited" on public.family_members;
create policy "family_members_insert_owner_or_invited"
  on public.family_members for insert
  to authenticated
  with check (
    public.is_family_owner(family_id)
    -- Bootstrap: a user who just created a family (owner_id = auth.uid())
    -- inserts themselves as its first owner member before any row exists.
    or (
      user_id = auth.uid()
      and role = 'owner'
      and exists (
        select 1
        from public.families f
        where f.id = family_members.family_id
          and f.owner_id = auth.uid()
      )
    )
    or (
      user_id = auth.uid()
      and role = 'member'
      and exists (
        select 1
        from public.invites i
        where i.family_id = family_members.family_id
          and i.expires_at > now()
          and i.used_at is null
          and i.cancelled_at is null
          and i.invalidated_at is null
      )
    )
  );

drop policy if exists "family_members_update_owner" on public.family_members;
create policy "family_members_update_owner"
  on public.family_members for update
  to authenticated
  using (public.is_family_owner(family_id))
  with check (public.is_family_owner(family_id));

drop policy if exists "family_members_delete_owner" on public.family_members;
create policy "family_members_delete_owner"
  on public.family_members for delete
  to authenticated
  using (public.is_family_owner(family_id));

-- children ------------------------------------------------------------------

drop policy if exists "children_select_family" on public.children;
create policy "children_select_family"
  on public.children for select
  to authenticated
  using (public.is_family_member(family_id));

drop policy if exists "children_insert_family" on public.children;
create policy "children_insert_family"
  on public.children for insert
  to authenticated
  with check (public.is_family_member(family_id));

drop policy if exists "children_update_family" on public.children;
create policy "children_update_family"
  on public.children for update
  to authenticated
  using (public.is_family_member(family_id))
  with check (public.is_family_member(family_id));

drop policy if exists "children_delete_family" on public.children;
create policy "children_delete_family"
  on public.children for delete
  to authenticated
  using (public.is_family_member(family_id));

-- prizes --------------------------------------------------------------------

drop policy if exists "prizes_select_family" on public.prizes;
create policy "prizes_select_family"
  on public.prizes for select
  to authenticated
  using (public.is_child_family_member(child_id));

drop policy if exists "prizes_insert_family" on public.prizes;
create policy "prizes_insert_family"
  on public.prizes for insert
  to authenticated
  with check (public.is_child_family_member(child_id));

drop policy if exists "prizes_update_family" on public.prizes;
create policy "prizes_update_family"
  on public.prizes for update
  to authenticated
  using (public.is_child_family_member(child_id))
  with check (public.is_child_family_member(child_id));

drop policy if exists "prizes_delete_family" on public.prizes;
create policy "prizes_delete_family"
  on public.prizes for delete
  to authenticated
  using (public.is_child_family_member(child_id));

-- x_marks -------------------------------------------------------------------

drop policy if exists "x_marks_select_family" on public.x_marks;
create policy "x_marks_select_family"
  on public.x_marks for select
  to authenticated
  using (public.is_child_family_member(child_id));

drop policy if exists "x_marks_insert_family" on public.x_marks;
create policy "x_marks_insert_family"
  on public.x_marks for insert
  to authenticated
  with check (public.is_child_family_member(child_id));

drop policy if exists "x_marks_update_family" on public.x_marks;
create policy "x_marks_update_family"
  on public.x_marks for update
  to authenticated
  using (public.is_child_family_member(child_id))
  with check (public.is_child_family_member(child_id));

drop policy if exists "x_marks_delete_family" on public.x_marks;
create policy "x_marks_delete_family"
  on public.x_marks for delete
  to authenticated
  using (public.is_child_family_member(child_id));

-- chart_state ---------------------------------------------------------------

drop policy if exists "chart_state_select_family" on public.chart_state;
create policy "chart_state_select_family"
  on public.chart_state for select
  to authenticated
  using (public.is_child_family_member(child_id));

drop policy if exists "chart_state_insert_family" on public.chart_state;
create policy "chart_state_insert_family"
  on public.chart_state for insert
  to authenticated
  with check (public.is_child_family_member(child_id));

drop policy if exists "chart_state_update_family" on public.chart_state;
create policy "chart_state_update_family"
  on public.chart_state for update
  to authenticated
  using (public.is_child_family_member(child_id))
  with check (public.is_child_family_member(child_id));

drop policy if exists "chart_state_delete_family" on public.chart_state;
create policy "chart_state_delete_family"
  on public.chart_state for delete
  to authenticated
  using (public.is_child_family_member(child_id));

-- invites -------------------------------------------------------------------

drop policy if exists "invites_select_family" on public.invites;
create policy "invites_select_family"
  on public.invites for select
  to authenticated
  using (public.is_family_member(family_id));

drop policy if exists "invites_insert_owner" on public.invites;
create policy "invites_insert_owner"
  on public.invites for insert
  to authenticated
  with check (public.is_family_owner(family_id) and created_by = auth.uid());

drop policy if exists "invites_update_owner" on public.invites;
create policy "invites_update_owner"
  on public.invites for update
  to authenticated
  using (public.is_family_owner(family_id))
  with check (public.is_family_owner(family_id));

-- Family members may consume (delete) an invite when accepting it. Owners can
-- always cancel/delete. Combined with the insert policy above, this lets the
-- PowerSync upload batch delete an accepted invite without granting invite
-- creation to members.
drop policy if exists "invites_delete_member" on public.invites;
create policy "invites_delete_member"
  on public.invites for delete
  to authenticated
  using (public.is_family_member(family_id));

-- ---------------------------------------------------------------------------
-- Atomic invite acceptance RPC (optional server-side path)
--
-- The PowerSync uploader writes family_members + deletes invites locally. This
-- RPC provides the same invariants atomically for REST/RPC callers and can be
-- used when an invite must be consumed even if RLS restricts direct deletes.
-- ---------------------------------------------------------------------------

create or replace function public.accept_family_invite(invite_code text)
returns public.family_members
language plpgsql
security definer
set search_path = public
as $$
declare
  target_invite public.invites%rowtype;
  new_member public.family_members%rowtype;
  placeholder_family uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  select * into target_invite
  from public.invites
  where code = upper(trim(invite_code));

  if not found then
    raise exception 'Invite code not found.';
  end if;

  if target_invite.expires_at <= now() then
    raise exception 'This invite has expired.';
  end if;

  if exists (
    select 1 from public.family_members
    where family_id = target_invite.family_id and user_id = auth.uid()
  ) then
    raise exception 'You''re already a member of this family.';
  end if;

  -- A brand-new account may have an auto-created solo family. Dissolve it so
  -- the single-family constraint is respected.
  select fm.family_id into placeholder_family
  from public.family_members fm
  where fm.user_id = auth.uid()
  limit 1;

  if placeholder_family is not null then
    if exists (
      select 1 from public.family_members
      where family_id = placeholder_family and user_id <> auth.uid()
    ) then
      raise exception 'You''re already in a family. Remove yourself first.';
    end if;
    if not exists (
      select 1 from public.family_members
      where family_id = placeholder_family and user_id = auth.uid() and role = 'owner'
    ) then
      raise exception 'You''re already in a family. Remove yourself first.';
    end if;
    delete from public.families where id = placeholder_family and owner_id = auth.uid();
  end if;

  insert into public.family_members (family_id, user_id, role)
  values (target_invite.family_id, auth.uid(), 'member')
  returning * into new_member;

  delete from public.invites where id = target_invite.id;

  return new_member;
end;
$$;

revoke all on function public.accept_family_invite(text) from public;
grant execute on function public.accept_family_invite(text) to authenticated;

-- ---------------------------------------------------------------------------
-- Table privileges (RLS still applies)
-- ---------------------------------------------------------------------------

grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;

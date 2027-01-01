-- Require a permanent Supabase Auth account for every client-side data access.
-- The restrictive policies cannot be bypassed by other permissive policies.

create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

create or replace function private.is_permanent_user()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from auth.users
    where id = (select auth.uid())
      and is_anonymous is false
  );
$$;

revoke all on function private.is_permanent_user() from public, anon, authenticated;
grant execute on function private.is_permanent_user() to authenticated;

revoke all on table
  public.families,
  public.family_members,
  public.children,
  public.prizes,
  public.x_marks,
  public.chart_state,
  public.invites
from public, anon;

grant select, insert, update, delete on table
  public.families,
  public.family_members,
  public.children,
  public.prizes,
  public.x_marks,
  public.chart_state,
  public.invites
to authenticated;

alter table public.families enable row level security;
alter table public.family_members enable row level security;
alter table public.children enable row level security;
alter table public.prizes enable row level security;
alter table public.x_marks enable row level security;
alter table public.chart_state enable row level security;
alter table public.invites enable row level security;

drop policy if exists "families_require_permanent_user" on public.families;
create policy "families_require_permanent_user"
  on public.families as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

drop policy if exists "family_members_require_permanent_user" on public.family_members;
create policy "family_members_require_permanent_user"
  on public.family_members as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

drop policy if exists "children_require_permanent_user" on public.children;
create policy "children_require_permanent_user"
  on public.children as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

drop policy if exists "prizes_require_permanent_user" on public.prizes;
create policy "prizes_require_permanent_user"
  on public.prizes as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

drop policy if exists "x_marks_require_permanent_user" on public.x_marks;
create policy "x_marks_require_permanent_user"
  on public.x_marks as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

drop policy if exists "chart_state_require_permanent_user" on public.chart_state;
create policy "chart_state_require_permanent_user"
  on public.chart_state as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

drop policy if exists "invites_require_permanent_user" on public.invites;
create policy "invites_require_permanent_user"
  on public.invites as restrictive for all to authenticated
  using ((select private.is_permanent_user()))
  with check ((select private.is_permanent_user()));

-- This RPC bypasses table RLS, so verify account permanence inside the
-- SECURITY DEFINER function itself.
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
  if not private.is_permanent_user() then
    raise exception 'A registered account is required.'
      using errcode = '28000';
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
      where family_id = placeholder_family
        and user_id = auth.uid()
        and role = 'owner'
    ) then
      raise exception 'You''re already in a family. Remove yourself first.';
    end if;
    delete from public.families
    where id = placeholder_family and owner_id = auth.uid();
  end if;

  insert into public.family_members (family_id, user_id, role)
  values (target_invite.family_id, auth.uid(), 'member')
  returning * into new_member;

  delete from public.invites where id = target_invite.id;
  return new_member;
end;
$$;

revoke all on function public.accept_family_invite(text) from public, anon;
grant execute on function public.accept_family_invite(text) to authenticated;
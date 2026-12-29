-- MC-042 — PowerSync replication role for Supabase.
--
-- Run this once in the Supabase SQL editor as the postgres role, then set the
-- password from the PowerSync Cloud dashboard connection form. Replace
-- <strong-password> before running. The connection URI for PowerSync is:
--
--   postgresql://powersync_role:<password>@db.<project-ref>.supabase.co:5432/postgres

do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'powersync_role') then
    create role powersync_role with login replication bypassrls;
  else
    alter role powersync_role with login replication bypassrls;
  end if;
end
$$;

alter role powersync_role with password '<strong-password>';

grant usage on schema public to powersync_role;
grant select on all tables in schema public to powersync_role;
grant select on all sequences in schema public to powersync_role;

alter default privileges in schema public
  grant select on tables to powersync_role;

alter default privileges in schema public
  grant select on sequences to powersync_role;

-- Logical replication publication required by PowerSync to stream WAL changes.
do $$
begin
  if not exists (select 1 from pg_publication where pubname = 'powersync') then
    create publication powersync for table
      public.families,
      public.family_members,
      public.children,
      public.prizes,
      public.x_marks,
      public.chart_state,
      public.invites;
  end if;
end
$$;

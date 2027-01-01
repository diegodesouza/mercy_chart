-- Allow a signed-in user to select their own family membership row.
--
-- PostgREST/PowerSync writes that request representation evaluate the SELECT
-- policy for the inserted/updated row. During membership bootstrap the first
-- owner row is inserted before any family_members row exists, so
-- is_family_member(family_id) cannot see it yet and INSERT ... RETURNING fails
-- with 42501. Reading one's own membership row is also required for the app to
-- hydrate membership state, while access to other members stays family-scoped.

drop policy if exists "family_members_select_family" on public.family_members;
create policy "family_members_select_family"
  on public.family_members for select
  to authenticated
  using (
    user_id = auth.uid()
    or public.is_family_member(family_id)
  );

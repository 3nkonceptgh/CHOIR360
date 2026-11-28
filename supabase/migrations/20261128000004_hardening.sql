-- Hardening after the Supabase security advisor run.

-- Visitors (anon) may call nothing except what the public-settings policy needs.
revoke execute on all functions in schema public from anon;
grant execute on function public.is_super_admin(), public.my_grants() to anon;

-- Supabase's own default privileges grant EXECUTE to anon on every new function; take that
-- away for functions created from now on (later migrations grant anon explicitly when a
-- public page needs one).
alter default privileges for role postgres in schema public revoke execute on functions from anon;

-- Fixed search_path on the two trigger helpers.
alter function public._audit_immutable() set search_path = '';
alter function public._touch_updated_at() set search_path = '';

-- Evaluate auth.uid() once per query, not once per row.
drop policy profiles_read on public.profiles;
create policy profiles_read on public.profiles for select to authenticated
  using (id = (select auth.uid()) or public.has_platform_perm('users.view'));

drop policy role_assignments_read on public.role_assignments;
create policy role_assignments_read on public.role_assignments for select to authenticated using (
  user_id = (select auth.uid())
  or (scope = 'choir' and public.has_choir_perm(choir_id, 'roles.view'))
  or (scope = 'organisation' and public.has_org_perm(organisation_id, 'roles.view'))
  or (scope = 'platform' and public.is_super_admin())
);

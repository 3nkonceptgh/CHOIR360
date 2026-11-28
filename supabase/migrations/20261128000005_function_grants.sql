-- Functions are executable by PUBLIC by default, which includes visitors. Close that, then
-- open exactly what each audience needs.
revoke execute on all functions in schema public from public, anon;
alter default privileges for role postgres in schema public revoke execute on functions from public;

-- Signed-in users: the access helpers (used by RLS policies) and the actions (RPCs).
grant execute on all functions in schema public to authenticated;
-- ...but never the internal building blocks.
revoke execute on function public._require_user(), public._deny(text), public._invalid(text),
  public._audit(text, text, uuid, uuid, text, text, text, text, text, jsonb, text),
  public._txt(jsonb, text, text, int), public._slugify(text),
  public._handle_new_user(), public._handle_user_email(), public._audit_immutable(), public._touch_updated_at(),
  public._check_org_fields(text, text, text, text), public._perms_in(text, uuid), public._scope_ids(text, uuid)
  from authenticated;

-- Visitors: only what the public-settings policy evaluates.
grant execute on function public.is_super_admin(), public.my_grants() to anon;

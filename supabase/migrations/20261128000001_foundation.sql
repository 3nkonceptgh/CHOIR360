-- CHOIR360 Phase 1: foundation.
--
-- Security model (the Supabase equivalent of the Base44 "single gatekeeper"):
--   * READS go straight from the browser to the tables, filtered by Row Level Security.
--     The policies call the helper functions below, which work out the caller's standing
--     from their own active role assignments. A choir id from the browser proves nothing.
--   * WRITES never touch the tables directly: anon and authenticated hold no INSERT/UPDATE/
--     DELETE privilege on any table. Every change goes through a SECURITY DEFINER function
--     (an "RPC") that checks the permission, validates the input, writes, and audits.
--   * Tenancy: organisation -> choir -> section. Permissions have a level (platform /
--     organisation / choir). Only the Super Administrator reaches down from the platform.

-- ---------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  email text not null,
  full_name text not null default '' check (char_length(full_name) <= 120),
  phone text not null default '' check (char_length(phone) <= 40),
  status text not null default 'active' check (status in ('active', 'suspended')),
  suspended_reason text not null default '' check (char_length(suspended_reason) <= 500),
  last_login_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index profiles_email_key on public.profiles (lower(email));
comment on table public.profiles is 'One per person who signs in. Account data only.';

create table public.organisations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 150),
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) <= 60),
  description text not null default '' check (char_length(description) <= 2000),
  logo_url text not null default '' check (char_length(logo_url) <= 500),
  timezone text not null default 'Africa/Accra' check (char_length(timezone) <= 60),
  default_currency text not null default 'GHS' check (default_currency ~ '^[A-Z]{3}$'),
  contact_email text not null default '' check (char_length(contact_email) <= 150),
  contact_phone text not null default '' check (char_length(contact_phone) <= 40),
  address text not null default '' check (char_length(address) <= 500),
  status text not null default 'active' check (status in ('active', 'suspended', 'archived')),
  status_reason text not null default '' check (char_length(status_reason) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table public.organisations is 'A church, parish, institution or umbrella body that owns one or more choirs.';

create table public.choirs (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null references public.organisations (id) on delete restrict,
  name text not null check (char_length(name) between 2 and 150),
  slug text not null check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) <= 60),
  description text not null default '' check (char_length(description) <= 2000),
  logo_url text not null default '' check (char_length(logo_url) <= 500),
  timezone text not null default 'Africa/Accra' check (char_length(timezone) <= 60),
  currency text not null default 'GHS' check (currency ~ '^[A-Z]{3}$'),
  language text not null default 'en' check (char_length(language) <= 10),
  member_no_prefix text not null default '' check (char_length(member_no_prefix) <= 12),
  member_no_digits int not null default 4 check (member_no_digits between 3 and 8),
  accepting_applications boolean not null default true,
  public_listed boolean not null default true,
  application_note text not null default '' check (char_length(application_note) <= 2000),
  status text not null default 'active' check (status in ('active', 'suspended', 'archived')),
  status_reason text not null default '' check (char_length(status_reason) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organisation_id, slug)
);
create index choirs_org_idx on public.choirs (organisation_id);
comment on table public.choirs is 'An independently managed choir: the tenant boundary for almost every record.';

create table public.sections (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 60),
  section_type text not null default 'voice' check (section_type in ('voice', 'instrument', 'other')),
  sort_order int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index sections_name_key on public.sections (choir_id, lower(name));

-- Permission catalogue (seeded from supabase/catalog.ts by scripts/gen-catalog.ts).
create table public.permissions (
  key text primary key check (key ~ '^[a-z_]+\.[a-z_]+$'),
  level text not null check (level in ('platform', 'organisation', 'choir')),
  module text not null,
  label text not null,
  description text not null default '',
  sort int not null default 0,
  explicit_only boolean not null default false
);
comment on column public.permissions.explicit_only is 'Never part of a built-in role; only a Super Administrator can put it in a custom role.';

create table public.roles (
  id uuid primary key default gen_random_uuid(),
  code text not null check (code ~ '^[a-z0-9_]+$' and char_length(code) <= 60),
  name text not null check (char_length(name) between 2 and 80),
  description text not null default '' check (char_length(description) <= 500),
  scope_level text not null check (scope_level in ('platform', 'organisation', 'choir')),
  organisation_id uuid references public.organisations (id) on delete cascade,
  choir_id uuid references public.choirs (id) on delete cascade,
  is_system boolean not null default false,
  status text not null default 'active' check (status in ('active', 'inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- Built-in roles are shared templates; a custom role belongs to exactly its own scope.
  constraint roles_owner check (
    (is_system and organisation_id is null and choir_id is null)
    or (not is_system and scope_level = 'platform' and organisation_id is null and choir_id is null)
    or (not is_system and scope_level = 'organisation' and organisation_id is not null and choir_id is null)
    or (not is_system and scope_level = 'choir' and organisation_id is not null and choir_id is not null)
  )
);
create unique index roles_system_code_key on public.roles (code) where is_system;
create unique index roles_name_key on public.roles (scope_level, coalesce(organisation_id::text, ''), coalesce(choir_id::text, ''), lower(name)) where not is_system;

create table public.role_permissions (
  role_id uuid not null references public.roles (id) on delete cascade,
  permission_key text not null references public.permissions (key) on delete cascade,
  primary key (role_id, permission_key)
);

create table public.role_assignments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  role_id uuid not null references public.roles (id) on delete restrict,
  scope text not null check (scope in ('platform', 'organisation', 'choir')),
  organisation_id uuid references public.organisations (id) on delete cascade,
  choir_id uuid references public.choirs (id) on delete cascade,
  section_id uuid references public.sections (id) on delete restrict,
  valid_from date,
  valid_until date,
  reason text not null default '' check (char_length(reason) <= 500),
  status text not null default 'active' check (status in ('active', 'revoked')),
  assigned_by uuid references public.profiles (id) on delete set null,
  assigned_at timestamptz not null default now(),
  revoked_by uuid references public.profiles (id) on delete set null,
  revoked_at timestamptz,
  revoked_reason text not null default '' check (char_length(revoked_reason) <= 500),
  constraint ra_scope check (
    (scope = 'platform' and organisation_id is null and choir_id is null and section_id is null)
    or (scope = 'organisation' and organisation_id is not null and choir_id is null and section_id is null)
    or (scope = 'choir' and organisation_id is not null and choir_id is not null)
  ),
  constraint ra_dates check (valid_until is null or valid_from is null or valid_until >= valid_from)
);
create index ra_user_idx on public.role_assignments (user_id) where status = 'active';
create index ra_choir_idx on public.role_assignments (choir_id);
create index ra_org_idx on public.role_assignments (organisation_id);

create table public.settings (
  key text primary key,
  value text not null default '' check (char_length(value) <= 20000),
  label text not null default '',
  grp text not null default '',
  type text not null default 'text' check (type in ('text', 'textarea', 'email', 'url', 'select')),
  options text[] not null default '{}',
  help text not null default '',
  is_public boolean not null default false,
  required boolean not null default false,
  sort int not null default 0
);
comment on table public.settings is 'Platform settings. Public ones are readable by anyone, including visitors.';

create table public.audit_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  actor_id uuid,
  actor_email text not null default '',
  actor_name text not null default '',
  organisation_id uuid,
  choir_id uuid,
  action text not null,
  module text not null,
  outcome text not null default 'success' check (outcome in ('success', 'denied')),
  record_type text not null default '',
  record_id text not null default '',
  record_label text not null default '',
  summary text not null default '',
  reason text not null default '',
  metadata jsonb not null default '{}'
);
create index audit_choir_idx on public.audit_log (choir_id, at desc);
create index audit_org_idx on public.audit_log (organisation_id, at desc);
create index audit_at_idx on public.audit_log (at desc);
comment on table public.audit_log is 'Append-only. Nobody, not even an administrator, can change or delete an entry.';

-- The audit log can never be edited or deleted, whoever asks.
create function public._audit_immutable() returns trigger language plpgsql as $$
begin
  raise exception 'The audit log cannot be changed or deleted.';
end $$;
create trigger audit_log_immutable before update or delete on public.audit_log
  for each row execute function public._audit_immutable();
create trigger audit_log_no_truncate before truncate on public.audit_log
  for each statement execute function public._audit_immutable();

create function public._touch_updated_at() returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;
create trigger organisations_touch before update on public.organisations for each row execute function public._touch_updated_at();
create trigger choirs_touch before update on public.choirs for each row execute function public._touch_updated_at();
create trigger roles_touch before update on public.roles for each row execute function public._touch_updated_at();

-- A profile is created for every new sign-up, and follows email changes.
create function public._handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, lower(new.email), left(coalesce(new.raw_user_meta_data ->> 'full_name', ''), 120))
  on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public._handle_new_user();

create function public._handle_user_email() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update public.profiles set email = lower(new.email) where id = new.id;
  return new;
end $$;
create trigger on_auth_user_email after update of email on auth.users
  for each row when (old.email is distinct from new.email) execute function public._handle_user_email();

-- ---------------------------------------------------------------------------------------
-- Access helpers. SECURITY DEFINER so they can read assignments the caller cannot see;
-- each answers only about the caller (auth.uid()).
-- ---------------------------------------------------------------------------------------

/** The caller's live role assignments (active, in date, role active, account active). */
create function public.my_grants()
returns table (assignment_id uuid, scope text, organisation_id uuid, choir_id uuid, section_id uuid,
               role_id uuid, role_code text, role_name text, is_super boolean)
language sql stable security definer set search_path = '' as $$
  select a.id, a.scope, a.organisation_id, a.choir_id, a.section_id, r.id, r.code, r.name,
         (r.is_system and r.code = 'super_admin' and a.scope = 'platform')
  from public.role_assignments a
  join public.roles r on r.id = a.role_id
  join public.profiles p on p.id = a.user_id
  where a.user_id = auth.uid()
    and p.status = 'active'
    and a.status = 'active'
    and r.status = 'active'
    and r.scope_level = a.scope -- a role never reaches beyond the level it was designed for
    and (a.valid_from is null or a.valid_from <= current_date)
    and (a.valid_until is null or a.valid_until >= current_date)
$$;

create function public.is_super_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.my_grants() g where g.is_super)
$$;

/** Platform-level permissions of the caller. */
create function public.platform_perms() returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct k order by k), '{}') from (
    select p.key as k from public.permissions p where public.is_super_admin()
    union
    select rp.permission_key from public.my_grants() g
    join public.role_permissions rp on rp.role_id = g.role_id
    where g.scope = 'platform'
  ) x
$$;

/** Organisation-level permissions: the Super Administrator, or the organisation's own roles. */
create function public.org_perms(p_org uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct k order by k), '{}') from (
    select p.key as k from public.permissions p
    where public.is_super_admin() and exists (select 1 from public.organisations o where o.id = p_org)
    union
    select rp.permission_key from public.my_grants() g
    join public.role_permissions rp on rp.role_id = g.role_id
    join public.organisations o on o.id = g.organisation_id
    where g.scope = 'organisation' and g.organisation_id = p_org and o.status = 'active'
  ) x
$$;

/**
 * Permissions over a WHOLE choir: Super Administrator, organisation roles of its
 * organisation, and choir roles that are not limited to a section. A suspended or
 * archived choir is reachable only from above (organisation or platform).
 */
create function public.choir_perms(p_choir uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  with c as (
    select ch.id, ch.organisation_id, ch.status, o.status as org_status
    from public.choirs ch join public.organisations o on o.id = ch.organisation_id
    where ch.id = p_choir
  )
  select coalesce(array_agg(distinct k order by k), '{}') from (
    select p.key as k from public.permissions p, c where public.is_super_admin()
    union
    select rp.permission_key from c, public.my_grants() g
    join public.role_permissions rp on rp.role_id = g.role_id
    where c.org_status = 'active' and (
      (g.scope = 'organisation' and g.organisation_id = c.organisation_id)
      or (g.scope = 'choir' and g.choir_id = c.id and g.section_id is null and c.status = 'active')
    )
  ) x
$$;

/** Section-limited permissions in a choir, as {section_id: [keys]}. */
create function public.choir_section_perms(p_choir uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(section_id, keys), '{}') from (
    select g.section_id, jsonb_agg(distinct rp.permission_key) as keys
    from public.my_grants() g
    join public.role_permissions rp on rp.role_id = g.role_id
    join public.choirs ch on ch.id = g.choir_id
    join public.organisations o on o.id = ch.organisation_id
    where g.scope = 'choir' and g.choir_id = p_choir and g.section_id is not null
      and ch.status = 'active' and o.status = 'active'
    group by g.section_id
  ) x
$$;

create function public.has_platform_perm(p_key text) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_key = any (public.platform_perms())
$$;

create function public.has_org_perm(p_org uuid, p_key text) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_key = any (public.org_perms(p_org))
$$;

/** Holds the permission for the whole choir or, when a section is given, for that section. */
create function public.has_choir_perm(p_choir uuid, p_key text, p_section uuid default null) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_key = any (public.choir_perms(p_choir))
      or (p_section is not null and coalesce(public.choir_section_perms(p_choir) -> p_section::text ? p_key, false))
$$;

/** Any standing in the choir at all (a role here or above). Phase 2 adds membership. */
create function public.can_see_choir(p_choir uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select cardinality(public.choir_perms(p_choir)) > 0 or public.choir_section_perms(p_choir) <> '{}'::jsonb
$$;

create function public.can_see_org(p_org uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select cardinality(public.org_perms(p_org)) > 0
      or exists (select 1 from public.choirs c where c.organisation_id = p_org and public.can_see_choir(c.id))
$$;

-- ---------------------------------------------------------------------------------------
-- Row Level Security: reads only. No table grants INSERT/UPDATE/DELETE to the browser.
-- ---------------------------------------------------------------------------------------

alter table public.profiles enable row level security;
alter table public.organisations enable row level security;
alter table public.choirs enable row level security;
alter table public.sections enable row level security;
alter table public.permissions enable row level security;
alter table public.roles enable row level security;
alter table public.role_permissions enable row level security;
alter table public.role_assignments enable row level security;
alter table public.settings enable row level security;
alter table public.audit_log enable row level security;

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
-- Tables created by later migrations start closed too; each one grants SELECT explicitly.
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
-- Functions are not callable by visitors unless a migration says so.
alter default privileges in schema public revoke execute on functions from public, anon;

grant select on public.profiles, public.organisations, public.choirs, public.sections, public.permissions,
  public.roles, public.role_permissions, public.role_assignments, public.settings, public.audit_log to authenticated;
grant select on public.settings to anon;

create policy profiles_read on public.profiles for select to authenticated
  using (id = auth.uid() or public.has_platform_perm('users.view'));

create policy organisations_read on public.organisations for select to authenticated
  using (public.can_see_org(id));

create policy choirs_read on public.choirs for select to authenticated
  using (public.can_see_choir(id));

create policy sections_read on public.sections for select to authenticated
  using (public.can_see_choir(choir_id));

create policy permissions_read on public.permissions for select to authenticated using (true);

create policy roles_read on public.roles for select to authenticated using (
  is_system
  or (scope_level = 'choir' and public.has_choir_perm(choir_id, 'roles.view'))
  or (scope_level = 'organisation' and public.has_org_perm(organisation_id, 'roles.view'))
  or (scope_level = 'platform' and public.is_super_admin())
  or exists (select 1 from public.my_grants() g where g.role_id = roles.id)
);

create policy role_permissions_read on public.role_permissions for select to authenticated
  using (exists (select 1 from public.roles r where r.id = role_id)); -- inherits roles_read

create policy role_assignments_read on public.role_assignments for select to authenticated using (
  user_id = auth.uid()
  or (scope = 'choir' and public.has_choir_perm(choir_id, 'roles.view'))
  or (scope = 'organisation' and public.has_org_perm(organisation_id, 'roles.view'))
  or (scope = 'platform' and public.is_super_admin())
);

create policy settings_read on public.settings for select to anon, authenticated
  using (is_public or public.is_super_admin());

create policy audit_read on public.audit_log for select to authenticated using (
  public.is_super_admin()
  or (choir_id is not null and public.has_choir_perm(choir_id, 'audit.view'))
  or (choir_id is null and organisation_id is not null and public.has_org_perm(organisation_id, 'audit.view'))
);

-- ---------------------------------------------------------------------------------------
-- Internal helpers for the RPCs (not callable from the browser).
-- ---------------------------------------------------------------------------------------

/** Signed in with an active account, or stop. Returns the caller's id. */
create function public._require_user() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v_status text;
begin
  if auth.uid() is null then
    raise exception 'Please sign in to continue.' using errcode = '28000';
  end if;
  select status into v_status from public.profiles where id = auth.uid();
  if v_status is null then
    raise exception 'Your profile is still being set up. Refresh the page and try again.' using errcode = '28000';
  end if;
  if v_status <> 'active' then
    raise exception 'Your account is suspended. Contact your choir administrator.' using errcode = '42501';
  end if;
  return auth.uid();
end $$;

create function public._deny(p_message text default 'You do not have permission to do that.') returns void
language plpgsql security definer set search_path = '' as $$
begin
  raise exception '%', p_message using errcode = '42501';
end $$;

create function public._invalid(p_message text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  raise exception '%', p_message using errcode = '22023';
end $$;

create function public._audit(
  p_action text, p_module text, p_org uuid, p_choir uuid,
  p_record_type text default '', p_record_id text default '', p_label text default '',
  p_summary text default '', p_reason text default '', p_meta jsonb default '{}', p_outcome text default 'success'
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_email text; v_name text;
begin
  select email, full_name into v_email, v_name from public.profiles where id = auth.uid();
  insert into public.audit_log (actor_id, actor_email, actor_name, organisation_id, choir_id, action, module,
    outcome, record_type, record_id, record_label, summary, reason, metadata)
  values (auth.uid(), coalesce(v_email, ''), coalesce(v_name, ''), p_org, p_choir, p_action, p_module,
    p_outcome, coalesce(p_record_type, ''), coalesce(p_record_id, ''), left(coalesce(p_label, ''), 200),
    left(coalesce(p_summary, ''), 1000), left(coalesce(p_reason, ''), 1000), coalesce(p_meta, '{}'));
end $$;

/** Trimmed text from a JSON patch, or the current value when the key is absent. */
create function public._txt(p jsonb, p_key text, p_current text, p_max int) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v text;
begin
  if not (p ? p_key) then return p_current; end if;
  v := btrim(coalesce(p ->> p_key, ''));
  if char_length(v) > p_max then
    raise exception '% is too long (at most % characters).', initcap(replace(p_key, '_', ' ')), p_max using errcode = '22023';
  end if;
  return v;
end $$;

create function public._slugify(p text) returns text
language sql immutable set search_path = '' as $$
  select left(trim(both '-' from regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', '-', 'g')), 60)
$$;

revoke execute on function public._require_user(), public._deny(text), public._invalid(text),
  public._audit(text, text, uuid, uuid, text, text, text, text, text, jsonb, text),
  public._txt(jsonb, text, text, int), public._slugify(text),
  public._handle_new_user(), public._handle_user_email(), public._audit_immutable(), public._touch_updated_at()
  from public, anon, authenticated;

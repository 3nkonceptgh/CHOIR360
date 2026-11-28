-- CHOIR360 Phase 1: the actions (RPCs). Every write in the app goes through one of these.
-- Each: (1) requires an active signed-in account, (2) resolves the scope it acts in from the
-- database, never trusting the browser, (3) checks the permission, (4) validates,
-- (5) writes, (6) audits. Errors carry plain-language messages the app shows as they are.

-- ---------------------------------------------------------------------------------------
-- Session
-- ---------------------------------------------------------------------------------------

/** Who am I and where can I go: profile, platform permissions, organisations and choirs. */
create function public.session_me() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_profile jsonb;
begin
  update public.profiles set last_login_at = now()
  where id = v_uid and (last_login_at is null or last_login_at < now() - interval '30 minutes');

  select to_jsonb(p) - 'suspended_reason' into v_profile from public.profiles p where p.id = v_uid;

  return jsonb_build_object(
    'profile', v_profile,
    'is_super_admin', public.is_super_admin(),
    'platform_perms', to_jsonb(public.platform_perms()),
    'organisations', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'slug', o.slug, 'status', o.status,
                                          'perms', to_jsonb(public.org_perms(o.id))) order by o.name)
      from public.organisations o where cardinality(public.org_perms(o.id)) > 0
    ), '[]'),
    'choirs', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'slug', c.slug, 'status', c.status, 'logo_url', c.logo_url,
        'organisation_id', c.organisation_id, 'organisation_name', o.name,
        'perms', to_jsonb(public.choir_perms(c.id)),
        'section_perms', public.choir_section_perms(c.id),
        'roles', coalesce((
          select jsonb_agg(distinct g.role_name) from public.my_grants() g
          where g.is_super or (g.scope = 'organisation' and g.organisation_id = c.organisation_id)
             or (g.scope = 'choir' and g.choir_id = c.id)
        ), '[]')
      ) order by o.name, c.name)
      from public.choirs c join public.organisations o on o.id = c.organisation_id
      where public.can_see_choir(c.id)
    ), '[]')
  );
end $$;

create function public.profile_update(p_full_name text, p_phone text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_name text := btrim(coalesce(p_full_name, ''));
  v_phone text := btrim(coalesce(p_phone, ''));
begin
  if char_length(v_name) < 2 or char_length(v_name) > 120 then perform public._invalid('Please enter your full name.'); end if;
  if char_length(v_phone) > 40 then perform public._invalid('That phone number is too long.'); end if;
  update public.profiles set full_name = v_name, phone = v_phone where id = v_uid;
  perform public._audit('profile.update', 'account', null, null, 'profile', v_uid::text, v_name, 'Updated own profile');
end $$;

-- ---------------------------------------------------------------------------------------
-- Platform: organisations, users, settings
-- ---------------------------------------------------------------------------------------

create function public._check_org_fields(p_name text, p_slug text, p_tz text, p_cur text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if char_length(coalesce(p_name, '')) < 2 then perform public._invalid('Please give a name (at least 2 characters).'); end if;
  if coalesce(p_slug, '') !~ '^[a-z0-9]+(-[a-z0-9]+)*$' then
    perform public._invalid('The short name may use only lowercase letters, numbers and single hyphens.');
  end if;
  if p_tz is not null and not exists (select 1 from pg_catalog.pg_timezone_names where name = p_tz) then
    perform public._invalid('Unknown timezone.');
  end if;
  if p_cur is not null and p_cur !~ '^[A-Z]{3}$' then perform public._invalid('Currency must be a 3-letter code such as GHS.'); end if;
end $$;

create function public.org_create(p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_name text := public._txt(p, 'name', '', 150);
  v_slug text := coalesce(nullif(public._txt(p, 'slug', '', 60), ''), public._slugify(v_name));
  v_tz text := coalesce(nullif(public._txt(p, 'timezone', '', 60), ''), (select value from public.settings where key = 'timezone'), 'Africa/Accra');
  v_cur text := upper(coalesce(nullif(public._txt(p, 'default_currency', '', 3), ''), (select value from public.settings where key = 'default_currency'), 'GHS'));
  v_id uuid;
begin
  if not public.has_platform_perm('organisations.manage') then perform public._deny(); end if;
  perform public._check_org_fields(v_name, v_slug, v_tz, v_cur);
  if exists (select 1 from public.organisations where slug = v_slug) then
    perform public._invalid('Another organisation already uses that short name.');
  end if;
  insert into public.organisations (name, slug, description, timezone, default_currency, contact_email, contact_phone, address)
  values (v_name, v_slug, public._txt(p, 'description', '', 2000), v_tz, v_cur,
          public._txt(p, 'contact_email', '', 150), public._txt(p, 'contact_phone', '', 40), public._txt(p, 'address', '', 500))
  returning id into v_id;
  perform public._audit('organisation.create', 'organisations', v_id, null, 'organisation', v_id::text, v_name, 'Created organisation');
  return v_id;
end $$;

create function public.org_update(p_org uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  o public.organisations;
  v_slug text;
begin
  select * into o from public.organisations where id = p_org;
  if o.id is null or not public.has_org_perm(p_org, 'organisation.edit') then perform public._deny('You do not have access to this organisation.'); end if;
  v_slug := public._txt(p, 'slug', o.slug, 60);
  if v_slug <> o.slug then
    if not public.has_platform_perm('organisations.manage') then perform public._deny('Only a platform administrator can change the short name.'); end if;
    if exists (select 1 from public.organisations where slug = v_slug and id <> p_org) then perform public._invalid('Another organisation already uses that short name.'); end if;
  end if;
  o.name := public._txt(p, 'name', o.name, 150);
  o.timezone := public._txt(p, 'timezone', o.timezone, 60);
  o.default_currency := upper(public._txt(p, 'default_currency', o.default_currency, 3));
  perform public._check_org_fields(o.name, v_slug, o.timezone, o.default_currency);
  update public.organisations set
    name = o.name, slug = v_slug, timezone = o.timezone, default_currency = o.default_currency,
    description = public._txt(p, 'description', o.description, 2000),
    logo_url = public._txt(p, 'logo_url', o.logo_url, 500),
    contact_email = public._txt(p, 'contact_email', o.contact_email, 150),
    contact_phone = public._txt(p, 'contact_phone', o.contact_phone, 40),
    address = public._txt(p, 'address', o.address, 500)
  where id = p_org;
  perform public._audit('organisation.update', 'organisations', p_org, null, 'organisation', p_org::text, o.name, 'Updated organisation details',
    '', jsonb_build_object('fields', (select jsonb_agg(k) from jsonb_object_keys(p) k)));
end $$;

create function public.org_set_status(p_org uuid, p_status text, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  o public.organisations;
  v_reason text := btrim(coalesce(p_reason, ''));
begin
  if not public.has_platform_perm('organisations.manage') then perform public._deny(); end if;
  select * into o from public.organisations where id = p_org;
  if o.id is null then perform public._invalid('Organisation not found.'); end if;
  if p_status not in ('active', 'suspended', 'archived') then perform public._invalid('Unknown status.'); end if;
  if p_status <> 'active' and char_length(v_reason) < 3 then perform public._invalid('Please give a reason.'); end if;
  update public.organisations set status = p_status, status_reason = case when p_status = 'active' then '' else left(v_reason, 500) end where id = p_org;
  perform public._audit('organisation.status', 'organisations', p_org, null, 'organisation', p_org::text, o.name,
    format('Status %s -> %s', o.status, p_status), v_reason);
end $$;

create function public.user_set_status(p_user uuid, p_status text, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  u public.profiles;
  v_reason text := btrim(coalesce(p_reason, ''));
begin
  if not public.has_platform_perm('users.suspend') then perform public._deny(); end if;
  if p_user = v_uid then perform public._invalid('You cannot suspend your own account.'); end if;
  select * into u from public.profiles where id = p_user;
  if u.id is null then perform public._invalid('User not found.'); end if;
  if p_status not in ('active', 'suspended') then perform public._invalid('Unknown status.'); end if;
  if p_status = 'suspended' and char_length(v_reason) < 3 then perform public._invalid('Please give a reason.'); end if;
  update public.profiles set status = p_status, suspended_reason = case when p_status = 'active' then '' else left(v_reason, 500) end where id = p_user;
  perform public._audit(case when p_status = 'active' then 'user.reactivate' else 'user.suspend' end, 'users', null, null,
    'profile', p_user::text, coalesce(nullif(u.full_name, ''), u.email), format('Account %s', p_status), v_reason);
end $$;

create function public.setting_update(p_key text, p_value text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  s public.settings;
  v text := btrim(coalesce(p_value, ''));
  v_max int;
begin
  if not public.has_platform_perm('platform.settings') then perform public._deny(); end if;
  select * into s from public.settings where key = p_key;
  if s.key is null or left(p_key, 1) = '_' then perform public._invalid('Unknown setting.'); end if;
  if s.required and v = '' then perform public._invalid(format('%s cannot be empty.', s.label)); end if;
  if s.type = 'select' and v <> '' and not (v = any (s.options)) then perform public._invalid(format('Choose one of the options for %s.', s.label)); end if;
  if s.type = 'email' and v <> '' and (v ~ '[[:space:]]' or v !~ '^[^@]+@[^@]+[.][^@]+') then perform public._invalid('Please enter a valid email address.'); end if;
  v_max := 300;
  if s.type = 'textarea' then v_max := 5000; end if;
  if char_length(v) > v_max then perform public._invalid(format('%s is too long.', s.label)); end if;
  if v is distinct from s.value then
    update public.settings set value = v where key = p_key;
    perform public._audit('setting.update', 'platform', null, null, 'setting', p_key, s.label, 'Changed a platform setting');
  end if;
end $$;

-- ---------------------------------------------------------------------------------------
-- Choirs and sections
-- ---------------------------------------------------------------------------------------

create function public.choir_create(p_org uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  o public.organisations;
  v_name text := public._txt(p, 'name', '', 150);
  v_slug text := coalesce(nullif(public._txt(p, 'slug', '', 60), ''), public._slugify(v_name));
  v_id uuid;
begin
  select * into o from public.organisations where id = p_org;
  if o.id is null or not public.has_org_perm(p_org, 'choirs.administer') then perform public._deny('You do not have access to this organisation.'); end if;
  perform public._check_org_fields(v_name, v_slug, null, null);
  if exists (select 1 from public.choirs where organisation_id = p_org and slug = v_slug) then
    perform public._invalid('Another choir in this organisation already uses that short name.');
  end if;
  insert into public.choirs (organisation_id, name, slug, description, timezone, currency, member_no_prefix)
  values (p_org, v_name, v_slug, public._txt(p, 'description', '', 2000), o.timezone, o.default_currency,
          public._txt(p, 'member_no_prefix', '', 12))
  returning id into v_id;
  insert into public.sections (choir_id, name, section_type, sort_order)
  select v_id, s, 'voice', i * 10 from unnest(array['Soprano', 'Alto', 'Tenor', 'Bass']) with ordinality as t(s, i);
  perform public._audit('choir.create', 'choirs', p_org, v_id, 'choir', v_id::text, v_name, 'Created choir');
  return v_id;
end $$;

create function public.choir_update(p_choir uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  v_slug text;
  v_digits int;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'choirs.manage') then perform public._deny('You do not have access to this choir.'); end if;
  v_slug := public._txt(p, 'slug', c.slug, 60);
  c.name := public._txt(p, 'name', c.name, 150);
  c.timezone := public._txt(p, 'timezone', c.timezone, 60);
  c.currency := upper(public._txt(p, 'currency', c.currency, 3));
  perform public._check_org_fields(c.name, v_slug, c.timezone, c.currency);
  if v_slug <> c.slug and exists (select 1 from public.choirs where organisation_id = c.organisation_id and slug = v_slug and id <> p_choir) then
    perform public._invalid('Another choir in this organisation already uses that short name.');
  end if;
  v_digits := case when p ? 'member_no_digits' then (p ->> 'member_no_digits')::int else c.member_no_digits end;
  if v_digits not between 3 and 8 then perform public._invalid('Member numbers need between 3 and 8 digits.'); end if;
  update public.choirs set
    name = c.name, slug = v_slug, timezone = c.timezone, currency = c.currency, member_no_digits = v_digits,
    description = public._txt(p, 'description', c.description, 2000),
    logo_url = public._txt(p, 'logo_url', c.logo_url, 500),
    language = public._txt(p, 'language', c.language, 10),
    member_no_prefix = public._txt(p, 'member_no_prefix', c.member_no_prefix, 12),
    application_note = public._txt(p, 'application_note', c.application_note, 2000),
    accepting_applications = case when p ? 'accepting_applications' then (p ->> 'accepting_applications')::boolean else c.accepting_applications end,
    public_listed = case when p ? 'public_listed' then (p ->> 'public_listed')::boolean else c.public_listed end
  where id = p_choir;
  perform public._audit('choir.update', 'choirs', c.organisation_id, p_choir, 'choir', p_choir::text, c.name, 'Updated choir details',
    '', jsonb_build_object('fields', (select jsonb_agg(k) from jsonb_object_keys(p) k)));
exception when invalid_text_representation then
  perform public._invalid('Please check the values entered.');
end $$;

create function public.choir_set_status(p_choir uuid, p_status text, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  v_reason text := btrim(coalesce(p_reason, ''));
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_org_perm(c.organisation_id, 'choirs.administer') then perform public._deny(); end if;
  if p_status not in ('active', 'suspended', 'archived') then perform public._invalid('Unknown status.'); end if;
  if p_status <> 'active' and char_length(v_reason) < 3 then perform public._invalid('Please give a reason.'); end if;
  update public.choirs set status = p_status, status_reason = case when p_status = 'active' then '' else left(v_reason, 500) end where id = p_choir;
  perform public._audit('choir.status', 'choirs', c.organisation_id, p_choir, 'choir', p_choir::text, c.name,
    format('Status %s -> %s', c.status, p_status), v_reason);
end $$;

/** Create (p_id null) or edit a section. */
create function public.section_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  s public.sections;
  v_name text;
  v_type text;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'sections.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into s from public.sections where id = p_id and choir_id = p_choir;
    if s.id is null then perform public._invalid('Section not found.'); end if;
  end if;
  v_name := public._txt(p, 'name', coalesce(s.name, ''), 60);
  v_type := public._txt(p, 'section_type', coalesce(s.section_type, 'voice'), 20);
  if v_name = '' then perform public._invalid('Please give the section a name.'); end if;
  if v_type not in ('voice', 'instrument', 'other') then perform public._invalid('Unknown section type.'); end if;
  if exists (select 1 from public.sections where choir_id = p_choir and lower(name) = lower(v_name) and id is distinct from p_id) then
    perform public._invalid('This choir already has a section with that name.');
  end if;
  if p_id is null then
    insert into public.sections (choir_id, name, section_type, sort_order, active)
    values (p_choir, v_name, v_type,
            coalesce((p ->> 'sort_order')::int, (select coalesce(max(sort_order), 0) + 10 from public.sections where choir_id = p_choir)),
            coalesce((p ->> 'active')::boolean, true))
    returning * into s;
    perform public._audit('section.create', 'sections', c.organisation_id, p_choir, 'section', s.id::text, v_name, 'Added section');
  else
    update public.sections set name = v_name, section_type = v_type,
      sort_order = coalesce((p ->> 'sort_order')::int, s.sort_order),
      active = coalesce((p ->> 'active')::boolean, s.active)
    where id = p_id;
    perform public._audit('section.update', 'sections', c.organisation_id, p_choir, 'section', p_id::text, v_name, 'Updated section');
  end if;
  return coalesce(p_id, s.id);
exception when invalid_text_representation then
  perform public._invalid('Please check the values entered.');
end $$;

create function public.section_delete(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  s public.sections;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'sections.manage') then perform public._deny(); end if;
  select * into s from public.sections where id = p_id and choir_id = p_choir;
  if s.id is null then perform public._invalid('Section not found.'); end if;
  begin
    delete from public.sections where id = p_id;
  exception when foreign_key_violation then
    perform public._invalid('This section is in use (members or section roles). Make it inactive instead.');
  end;
  perform public._audit('section.delete', 'sections', c.organisation_id, p_choir, 'section', p_id::text, s.name, 'Deleted section');
end $$;

-- ---------------------------------------------------------------------------------------
-- Roles and role assignments
-- ---------------------------------------------------------------------------------------

/** The caller's permissions in a scope (platform: p_id is ignored). */
create function public._perms_in(p_level text, p_id uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select case p_level
    when 'platform' then public.platform_perms()
    when 'organisation' then public.org_perms(p_id)
    when 'choir' then public.choir_perms(p_id)
    else '{}'::text[] end
$$;

/** Resolves {level, id} into the organisation and choir it names, or stops. */
create function public._scope_ids(p_level text, p_id uuid, out o_org uuid, out o_choir uuid)
language plpgsql stable security definer set search_path = '' as $$
begin
  if p_level = 'platform' then return; end if;
  if p_level = 'organisation' then
    select id into o_org from public.organisations where id = p_id;
  elsif p_level = 'choir' then
    select organisation_id, id into o_org, o_choir from public.choirs where id = p_id;
  else
    perform public._invalid('Unknown scope.');
  end if;
  if o_org is null then perform public._deny('You do not have access to this area.'); end if;
end $$;

/**
 * Create (p_id null) or edit a role. A custom role belongs to the scope it is made in; a
 * built-in role can be edited only by a Super Administrator (and never the Super
 * Administrator role itself). You can only put in, or take out, permissions you hold there.
 */
create function public.role_save(p_level text, p_scope_id uuid, p_id uuid, p_name text, p_description text, p_permissions text[])
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_super boolean := public.is_super_admin();
  v_org uuid; v_choir uuid;
  r public.roles;
  v_held text[];
  v_old text[] := '{}';
  v_new text[] := coalesce(p_permissions, '{}');
  v_name text := btrim(coalesce(p_name, ''));
  v_bad text;
  v_allowed_levels text[];
begin
  select o_org, o_choir into v_org, v_choir from public._scope_ids(p_level, p_scope_id);
  v_held := public._perms_in(p_level, p_scope_id);
  if p_level = 'platform' and not v_super then perform public._deny(); end if;
  if not ('roles.manage' = any (v_held)) then perform public._deny(); end if;

  if p_id is not null then
    select * into r from public.roles where id = p_id;
    if r.id is null then perform public._invalid('Role not found.'); end if;
    if r.is_system then
      if not v_super then perform public._deny('Only a Super Administrator can change a built-in role.'); end if;
      if r.code = 'super_admin' then perform public._invalid('The Super Administrator role always holds every permission.'); end if;
    elsif r.scope_level <> p_level or r.organisation_id is distinct from v_org or r.choir_id is distinct from v_choir then
      perform public._deny('That role belongs somewhere else.');
    end if;
    select coalesce(array_agg(permission_key), '{}') into v_old from public.role_permissions where role_id = p_id;
  end if;

  if char_length(v_name) < 2 or char_length(v_name) > 80 then perform public._invalid('Please give the role a name (2 to 80 characters).'); end if;
  if char_length(coalesce(p_description, '')) > 500 then perform public._invalid('The description is too long.'); end if;

  -- Only keys that exist and fit the role's level.
  v_allowed_levels := case coalesce(r.scope_level, p_level)
    when 'platform' then array['platform', 'organisation', 'choir']
    when 'organisation' then array['organisation', 'choir']
    else array['choir'] end;
  select k into v_bad from unnest(v_new) k
  where not exists (select 1 from public.permissions p where p.key = k and p.level = any (v_allowed_levels)) limit 1;
  if v_bad is not null then perform public._invalid(format('Permission %s cannot be part of this kind of role.', v_bad)); end if;

  if not v_super then
    select k into v_bad from unnest(v_new) k where exists (select 1 from public.permissions p where p.key = k and p.explicit_only) limit 1;
    if v_bad is not null and not (v_bad = any (v_old)) then
      perform public._deny(format('Only a Super Administrator can give %s.', v_bad));
    end if;
    -- Every permission added or removed must be one you hold yourself.
    select k into v_bad from (
      (select unnest(v_new) except select unnest(v_old))
      union
      (select unnest(v_old) except select unnest(v_new))
    ) d(k) where not (k = any (v_held)) limit 1;
    if v_bad is not null then perform public._deny(format('You can only add or remove permissions you hold yourself (%s).', v_bad)); end if;
  end if;

  if exists (select 1 from public.roles x where not x.is_system and x.id is distinct from p_id and x.scope_level = coalesce(r.scope_level, p_level)
             and x.organisation_id is not distinct from coalesce(r.organisation_id, v_org) and x.choir_id is not distinct from coalesce(r.choir_id, v_choir)
             and lower(x.name) = lower(v_name)) and not coalesce(r.is_system, false) then
    perform public._invalid('There is already a role with that name here.');
  end if;

  if p_id is null then
    insert into public.roles (code, name, description, scope_level, organisation_id, choir_id, is_system)
    values ('custom_' || replace(gen_random_uuid()::text, '-', ''), v_name, btrim(coalesce(p_description, '')), p_level, v_org, v_choir, false)
    returning * into r;
  else
    update public.roles set name = v_name, description = btrim(coalesce(p_description, '')) where id = p_id;
  end if;

  delete from public.role_permissions where role_id = r.id and not (permission_key = any (v_new));
  insert into public.role_permissions (role_id, permission_key)
  select r.id, k from unnest(v_new) k on conflict do nothing;

  perform public._audit(case when p_id is null then 'role.create' else 'role.update' end, 'roles', v_org, v_choir, 'role', r.id::text, v_name,
    case when p_id is null then 'Created role' else 'Updated role' end, '',
    jsonb_build_object('added', (select coalesce(jsonb_agg(k), '[]') from (select unnest(v_new) except select unnest(v_old)) a(k)),
                       'removed', (select coalesce(jsonb_agg(k), '[]') from (select unnest(v_old) except select unnest(v_new)) b(k))));
  return r.id;
end $$;

create function public.role_set_status(p_id uuid, p_status text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r public.roles;
  v_scope uuid;
begin
  select * into r from public.roles where id = p_id;
  if r.id is null then perform public._invalid('Role not found.'); end if;
  if p_status not in ('active', 'inactive') then perform public._invalid('Unknown status.'); end if;
  if r.is_system then
    if not public.is_super_admin() then perform public._deny('Only a Super Administrator can change a built-in role.'); end if;
    if r.code = 'super_admin' then perform public._invalid('The Super Administrator role cannot be switched off.'); end if;
  else
    v_scope := coalesce(r.choir_id, r.organisation_id);
    if not ('roles.manage' = any (public._perms_in(r.scope_level, v_scope))) or (r.scope_level = 'platform' and not public.is_super_admin()) then
      perform public._deny();
    end if;
  end if;
  update public.roles set status = p_status where id = p_id;
  perform public._audit('role.status', 'roles', r.organisation_id, r.choir_id, 'role', p_id::text, r.name, format('Role %s', p_status));
end $$;

/** Gives a role to the person with this email, in one scope (optionally one section). */
create function public.role_assign(p_role uuid, p_level text, p_scope_id uuid, p_email text, p_section uuid,
                                   p_valid_from date, p_valid_until date, p_reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_super boolean := public.is_super_admin();
  v_org uuid; v_choir uuid;
  r public.roles;
  u public.profiles;
  v_held text[];
  v_bad text;
  v_id uuid;
  v_section_name text;
begin
  select o_org, o_choir into v_org, v_choir from public._scope_ids(p_level, p_scope_id);
  v_held := public._perms_in(p_level, p_scope_id);
  if p_level = 'platform' and not v_super then perform public._deny(); end if;
  if not ('permissions.assign' = any (v_held)) then perform public._deny(); end if;

  select * into r from public.roles where id = p_role;
  if r.id is null or r.status <> 'active' then perform public._invalid('Choose an active role.'); end if;
  if r.scope_level <> p_level then perform public._invalid(format('That role is for the %s level.', r.scope_level)); end if;
  if not r.is_system and (r.organisation_id is distinct from v_org or r.choir_id is distinct from v_choir) then
    perform public._deny('That role belongs somewhere else.');
  end if;
  if r.code = 'super_admin' and not v_super then perform public._deny(); end if;
  if not v_super then
    select rp.permission_key into v_bad from public.role_permissions rp
    where rp.role_id = p_role and not (rp.permission_key = any (v_held)) limit 1;
    if v_bad is not null then perform public._deny('You can only give roles whose permissions you hold yourself.'); end if;
  end if;

  if p_section is not null then
    if p_level <> 'choir' then perform public._invalid('Only a choir role can be limited to a section.'); end if;
    select name into v_section_name from public.sections where id = p_section and choir_id = v_choir;
    if v_section_name is null then perform public._invalid('Section not found.'); end if;
  end if;
  if p_valid_until is not null and p_valid_from is not null and p_valid_until < p_valid_from then
    perform public._invalid('The end date is before the start date.');
  end if;
  if p_valid_until is not null and p_valid_until < current_date then perform public._invalid('The end date has already passed.'); end if;

  select * into u from public.profiles where lower(email) = lower(btrim(coalesce(p_email, '')));
  if u.id is null then perform public._invalid('No account uses that email yet. Ask the person to sign up first, then try again.'); end if;
  if u.status <> 'active' then perform public._invalid('That account is suspended.'); end if;

  if exists (select 1 from public.role_assignments a where a.user_id = u.id and a.role_id = p_role and a.status = 'active'
             and a.scope = p_level and a.organisation_id is not distinct from v_org and a.choir_id is not distinct from v_choir
             and a.section_id is not distinct from p_section) then
    perform public._invalid('This person already holds that role here.');
  end if;

  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id, section_id, valid_from, valid_until, reason, assigned_by)
  values (u.id, p_role, p_level, v_org, v_choir, p_section, p_valid_from, p_valid_until, left(btrim(coalesce(p_reason, '')), 500), v_uid)
  returning id into v_id;
  perform public._audit('role.assign', 'permissions', v_org, v_choir, 'role_assignment', v_id::text,
    format('%s: %s', coalesce(nullif(u.full_name, ''), u.email), r.name),
    format('Gave %s to %s%s', r.name, coalesce(nullif(u.full_name, ''), u.email), coalesce(' (section ' || v_section_name || ')', '')),
    coalesce(p_reason, ''));
  return v_id;
end $$;

create function public.role_revoke(p_assignment uuid, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_super boolean := public.is_super_admin();
  a public.role_assignments;
  r public.roles;
  v_held text[];
  v_bad text;
  v_who text;
begin
  select * into a from public.role_assignments where id = p_assignment;
  if a.id is null or a.status <> 'active' then perform public._invalid('That role assignment is not active.'); end if;
  select * into r from public.roles where id = a.role_id;
  v_held := public._perms_in(a.scope, coalesce(a.choir_id, a.organisation_id));
  if a.scope = 'platform' and not v_super then perform public._deny(); end if;
  if not ('permissions.assign' = any (v_held)) then perform public._deny(); end if;
  if not v_super then
    select rp.permission_key into v_bad from public.role_permissions rp
    where rp.role_id = r.id and not (rp.permission_key = any (v_held)) limit 1;
    if v_bad is not null then perform public._deny('You can only take away roles whose permissions you hold yourself.'); end if;
  end if;
  if r.code = 'super_admin' and (select count(*) from public.role_assignments x where x.role_id = r.id and x.status = 'active') <= 1 then
    perform public._invalid('This is the last Super Administrator. Give the role to someone else first.');
  end if;
  update public.role_assignments set status = 'revoked', revoked_by = v_uid, revoked_at = now(),
    revoked_reason = left(btrim(coalesce(p_reason, '')), 500) where id = p_assignment;
  select coalesce(nullif(full_name, ''), email) into v_who from public.profiles where id = a.user_id;
  perform public._audit('role.revoke', 'permissions', a.organisation_id, a.choir_id, 'role_assignment', a.id::text,
    format('%s: %s', v_who, r.name), format('Took %s away from %s', r.name, v_who), coalesce(p_reason, ''));
end $$;

/** Role assignments in a scope with names (needs roles.view there). */
create function public.assignments_list(p_level text, p_scope_id uuid, p_include_revoked boolean default false) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
begin
  select o_org, o_choir into v_org, v_choir from public._scope_ids(p_level, p_scope_id);
  if p_level = 'platform' and not public.is_super_admin() then perform public._deny(); end if;
  if not ('roles.view' = any (public._perms_in(p_level, p_scope_id))) then perform public._deny(); end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', a.id, 'user_id', a.user_id, 'user_name', u.full_name, 'user_email', u.email, 'user_status', u.status,
      'role_id', r.id, 'role_name', r.name, 'role_is_system', r.is_system,
      'section_id', a.section_id, 'section_name', s.name,
      'valid_from', a.valid_from, 'valid_until', a.valid_until, 'reason', a.reason, 'status', a.status,
      'assigned_at', a.assigned_at, 'assigned_by_name', coalesce(nullif(b.full_name, ''), b.email),
      'revoked_at', a.revoked_at, 'revoked_reason', a.revoked_reason
    ) order by a.status, u.full_name, r.name)
    from public.role_assignments a
    join public.profiles u on u.id = a.user_id
    join public.roles r on r.id = a.role_id
    left join public.sections s on s.id = a.section_id
    left join public.profiles b on b.id = a.assigned_by
    where a.scope = p_level and a.organisation_id is not distinct from v_org and a.choir_id is not distinct from v_choir
      and (p_include_revoked or a.status = 'active')
  ), '[]');
end $$;

-- Browser-callable actions (signed-in users only; each checks permissions itself).
revoke execute on function public._check_org_fields(text, text, text, text), public._perms_in(text, uuid),
  public._scope_ids(text, uuid) from public, anon, authenticated;
grant execute on function public.session_me(), public.profile_update(text, text),
  public.org_create(jsonb), public.org_update(uuid, jsonb), public.org_set_status(uuid, text, text),
  public.user_set_status(uuid, text, text), public.setting_update(text, text),
  public.choir_create(uuid, jsonb), public.choir_update(uuid, jsonb), public.choir_set_status(uuid, text, text),
  public.section_save(uuid, uuid, jsonb), public.section_delete(uuid, uuid),
  public.role_save(text, uuid, uuid, text, text, text[]), public.role_set_status(uuid, text),
  public.role_assign(uuid, text, uuid, text, uuid, date, date, text), public.role_revoke(uuid, text),
  public.assignments_list(text, uuid, boolean)
  to authenticated;

-- CHOIR360 Phase 2b: leadership (executive positions and terms), committees, and the
-- patrons directory (CR-001).
--
-- Leadership: everyone in the choir's workspace sees who holds office NOW and who sits on the
-- active committees (names and titles only, through leadership_get). leadership.view adds
-- past terms, notes and inactive positions; leadership.manage edits positions and terms;
-- committees.manage edits committees. Holding an office gives no permission by itself.
--
-- Patrons: one record per patron inside an organisation, linked by affiliations to each choir
-- it supports (or to the organisation itself). Phone numbers live in patron_phones and need
-- patrons.view_phone. Consent changes need patrons.manage_consent. Exports need
-- patrons.export (in no built-in role), are always audited, also when refused, and the
-- outreach list never contains a Do Not Contact patron.

-- ---------------------------------------------------------------------------------------
-- Leadership tables (no direct browser access: read through leadership_get)
-- ---------------------------------------------------------------------------------------

create table public.executive_positions (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  title text not null check (char_length(title) between 2 and 80),
  description text not null default '' check (char_length(description) <= 300),
  seats int not null default 1 check (seats between 1 and 20),
  sort_order int not null default 0,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index executive_positions_title_key on public.executive_positions (choir_id, lower(title));

create table public.executive_terms (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  position_id uuid not null references public.executive_positions (id) on delete restrict,
  membership_id uuid not null references public.memberships (id) on delete restrict,
  position_title text not null,
  member_name text not null,
  start_date date not null,
  end_date date,
  appointment_method text not null default 'elected' check (appointment_method in ('elected', 'appointed', 'acting', 'other')),
  status text not null default 'serving' check (status in ('serving', 'ended')),
  end_reason text not null default '' check (char_length(end_reason) <= 500),
  notes text not null default '' check (char_length(notes) <= 1000),
  created_by uuid references public.profiles (id) on delete set null,
  ended_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  constraint terms_dates check (end_date is null or end_date >= start_date)
);
create index executive_terms_choir_idx on public.executive_terms (choir_id);

create table public.committees (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 100),
  description text not null default '' check (char_length(description) <= 1000),
  status text not null default 'active' check (status in ('active', 'dissolved')),
  created_at timestamptz not null default now()
);
create unique index committees_name_key on public.committees (choir_id, lower(name));

create table public.committee_members (
  id uuid primary key default gen_random_uuid(),
  committee_id uuid not null references public.committees (id) on delete restrict,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete restrict,
  member_name text not null,
  role_title text not null default '' check (char_length(role_title) <= 80),
  start_date date not null default current_date,
  end_date date,
  status text not null default 'serving' check (status in ('serving', 'ended')),
  created_at timestamptz not null default now()
);
create index committee_members_c_idx on public.committee_members (committee_id);

alter table public.executive_positions enable row level security;
alter table public.executive_terms enable row level security;
alter table public.committees enable row level security;
alter table public.committee_members enable row level security;

-- Every choir starts with the standard offices; the list is the choir's to edit.
create function public._seed_positions(p_choir uuid) returns void
language sql security definer set search_path = '' as $$
  insert into public.executive_positions (choir_id, title, sort_order)
  select p_choir, t, i * 10
  from unnest(array['President', 'Vice President', 'Secretary', 'Assistant Secretary', 'Treasurer', 'Financial Secretary', 'Music Director', 'Organiser'])
       with ordinality as x(t, i)
  where not exists (select 1 from public.executive_positions where choir_id = p_choir)
$$;
select public._seed_positions(id) from public.choirs;

create or replace function public.choir_create(p_org uuid, p jsonb) returns uuid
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
  perform public._seed_positions(v_id);
  perform public._audit('choir.create', 'choirs', p_org, v_id, 'choir', v_id::text, v_name, 'Created choir');
  return v_id;
end $$;

-- ---------------------------------------------------------------------------------------
-- Leadership actions
-- ---------------------------------------------------------------------------------------

/** Positions with current holders (everyone in the workspace); history for officers. */
create function public.leadership_get(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_full boolean;
begin
  if not public.can_see_choir(p_choir) then perform public._deny('You do not have access to this choir.'); end if;
  v_full := public.has_choir_perm(p_choir, 'leadership.view') or public.has_choir_perm(p_choir, 'leadership.manage') or public.has_choir_perm(p_choir, 'committees.manage');
  return jsonb_build_object(
    'can', jsonb_build_object('view_history', v_full, 'manage', public.has_choir_perm(p_choir, 'leadership.manage'), 'committees', public.has_choir_perm(p_choir, 'committees.manage')),
    'positions', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'title', p.title, 'description', p.description, 'seats', p.seats, 'active', p.active,
        'sort_order', p.sort_order,
        'holders', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'member_name', t.member_name, 'start_date', t.start_date, 'end_date', t.end_date,
              'appointment_method', t.appointment_method, 'upcoming', t.start_date > current_date)
            || case when v_full then jsonb_build_object('membership_id', t.membership_id, 'notes', t.notes) else '{}'::jsonb end order by t.start_date)
          from public.executive_terms t where t.position_id = p.id and t.status = 'serving' and (t.end_date is null or t.end_date >= current_date)), '[]'))
        order by p.sort_order, p.title)
      from public.executive_positions p where p.choir_id = p_choir and (v_full or p.active)), '[]'),
    'history', case when v_full then coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'position_title', t.position_title, 'member_name', t.member_name,
        'start_date', t.start_date, 'end_date', t.end_date, 'appointment_method', t.appointment_method, 'status', t.status, 'end_reason', t.end_reason, 'notes', t.notes)
        order by coalesce(t.end_date, t.start_date) desc)
      from public.executive_terms t where t.choir_id = p_choir and not (t.status = 'serving' and (t.end_date is null or t.end_date >= current_date))), '[]') else '[]'::jsonb end,
    'committees', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description, 'status', c.status,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'member_name', s.member_name, 'role_title', s.role_title, 'start_date', s.start_date)
            || case when v_full then jsonb_build_object('membership_id', s.membership_id, 'end_date', s.end_date, 'status', s.status) else '{}'::jsonb end
            order by s.role_title desc, s.member_name)
          from public.committee_members s where s.committee_id = c.id and (s.status = 'serving' or v_full)), '[]'))
        order by c.status, c.name)
      from public.committees c where c.choir_id = p_choir and (c.status = 'active' or v_full)), '[]'));
end $$;

/** Members to choose from when appointing (managers only). */
create function public.leadership_members(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not (public.has_choir_perm(p_choir, 'leadership.manage') or public.has_choir_perm(p_choir, 'committees.manage')) then perform public._deny(); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'full_name', m.full_name, 'member_number', m.member_number) order by m.full_name)
    from public.memberships m where m.choir_id = p_choir and not m.archived and m.status in ('active', 'on_leave', 'inactive')), '[]');
end $$;

create function public.position_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  x public.executive_positions;
  v_title text; v_seats int;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'leadership.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into x from public.executive_positions where id = p_id and choir_id = p_choir;
    if x.id is null then perform public._invalid('Position not found.'); end if;
  end if;
  v_title := public._txt(p, 'title', coalesce(x.title, ''), 80);
  v_seats := coalesce((p ->> 'seats')::int, x.seats, 1);
  if char_length(v_title) < 2 then perform public._invalid('Please give the position a title.'); end if;
  if v_seats not between 1 and 20 then perform public._invalid('Seats must be between 1 and 20.'); end if;
  if exists (select 1 from public.executive_positions where choir_id = p_choir and lower(title) = lower(v_title) and id is distinct from p_id) then
    perform public._invalid('This choir already has a position with that title.');
  end if;
  if p_id is null then
    insert into public.executive_positions (choir_id, title, description, seats, sort_order, active)
    values (p_choir, v_title, public._txt(p, 'description', '', 300), v_seats,
            coalesce((p ->> 'sort_order')::int, (select coalesce(max(sort_order), 0) + 10 from public.executive_positions where choir_id = p_choir)),
            coalesce((p ->> 'active')::boolean, true))
    returning * into x;
  else
    update public.executive_positions set title = v_title, description = public._txt(p, 'description', x.description, 300), seats = v_seats,
      sort_order = coalesce((p ->> 'sort_order')::int, x.sort_order), active = coalesce((p ->> 'active')::boolean, x.active)
    where id = p_id;
    -- Terms keep the title they were held under; new terms use the new title.
  end if;
  perform public._audit(case when p_id is null then 'position.create' else 'position.update' end, 'leadership', c.organisation_id, p_choir,
    'position', coalesce(p_id, x.id)::text, v_title, case when p_id is null then 'Added executive position' else 'Updated executive position' end);
  return coalesce(p_id, x.id);
exception when invalid_text_representation then
  perform public._invalid('Please check the values entered.');
end $$;

create function public.position_delete(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  x public.executive_positions;
begin
  if not public.has_choir_perm(p_choir, 'leadership.manage') then perform public._deny(); end if;
  select * into x from public.executive_positions where id = p_id and choir_id = p_choir;
  if x.id is null then perform public._invalid('Position not found.'); end if;
  if exists (select 1 from public.executive_terms where position_id = p_id) then
    perform public._invalid('This position has a history of office holders. Make it inactive instead, so the history is kept.');
  end if;
  delete from public.executive_positions where id = p_id;
  perform public._audit('position.delete', 'leadership', (select organisation_id from public.choirs where id = p_choir), p_choir, 'position', p_id::text, x.title, 'Deleted executive position');
end $$;

/** Appoint (p_id null) or correct a term of office. */
create function public.term_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  t public.executive_terms;
  pos public.executive_positions;
  m public.memberships;
  v_start date; v_end date; v_method text;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'leadership.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into t from public.executive_terms where id = p_id and choir_id = p_choir;
    if t.id is null then perform public._invalid('Term not found.'); end if;
  end if;
  select * into pos from public.executive_positions where choir_id = p_choir and id::text = coalesce(p ->> 'position_id', t.position_id::text);
  if pos.id is null then perform public._invalid('Choose one of this choir''s positions.'); end if;
  if not pos.active and p_id is null then perform public._invalid('This position is inactive.'); end if;
  select * into m from public.memberships where choir_id = p_choir and id::text = coalesce(p ->> 'membership_id', t.membership_id::text);
  if m.id is null or m.archived then perform public._invalid('Choose a member of this choir.'); end if;
  if p_id is null and m.status not in ('active', 'on_leave', 'inactive') then perform public._invalid('Only current members can be appointed.'); end if;
  v_start := public._date(p, 'start_date', t.start_date, 'Start date', false);
  v_end := public._date(p, 'end_date', t.end_date, 'End date', false);
  v_method := public._txt(p, 'appointment_method', coalesce(t.appointment_method, 'elected'), 20);
  if v_start is null then perform public._invalid('Give the start date.'); end if;
  if v_end is not null and v_end < v_start then perform public._invalid('The end date is before the start date.'); end if;
  if v_method not in ('elected', 'appointed', 'acting', 'other') then perform public._invalid('Unknown appointment method.'); end if;
  if exists (select 1 from public.executive_terms o where o.position_id = pos.id and o.id is distinct from p_id and o.status = 'serving'
             and o.membership_id = m.id and daterange(o.start_date, o.end_date, '[]') && daterange(v_start, v_end, '[]')) then
    perform public._invalid(format('%s already holds this position in that period.', m.full_name));
  end if;
  if (select count(*) from public.executive_terms o where o.position_id = pos.id and o.id is distinct from p_id and o.status = 'serving'
      and daterange(o.start_date, o.end_date, '[]') && daterange(v_start, v_end, '[]')) >= pos.seats then
    perform public._invalid(format('%s is already filled for that period. End the current term first, or give the position more seats.', pos.title));
  end if;
  if p_id is null then
    insert into public.executive_terms (choir_id, position_id, membership_id, position_title, member_name, start_date, end_date, appointment_method, notes, created_by)
    values (p_choir, pos.id, m.id, pos.title, m.full_name, v_start, v_end, v_method, public._txt(p, 'notes', '', 1000), v_uid)
    returning * into t;
  else
    update public.executive_terms set position_id = pos.id, membership_id = m.id, position_title = pos.title, member_name = m.full_name,
      start_date = v_start, end_date = v_end, appointment_method = v_method, notes = public._txt(p, 'notes', t.notes, 1000)
    where id = p_id;
  end if;
  perform public._audit(case when p_id is null then 'term.create' else 'term.update' end, 'leadership', c.organisation_id, p_choir, 'term', coalesce(p_id, t.id)::text,
    format('%s: %s', pos.title, m.full_name), case when p_id is null then format('Appointed %s as %s', m.full_name, pos.title) else 'Corrected a term of office' end);
  return coalesce(p_id, t.id);
end $$;

create function public.term_end(p_choir uuid, p_id uuid, p_end date, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.executive_terms;
  v_end date := coalesce(p_end, current_date);
begin
  if not public.has_choir_perm(p_choir, 'leadership.manage') then perform public._deny(); end if;
  select * into t from public.executive_terms where id = p_id and choir_id = p_choir;
  if t.id is null then perform public._invalid('Term not found.'); end if;
  if t.status <> 'serving' then perform public._invalid('This term has already ended.'); end if;
  if v_end < t.start_date then perform public._invalid('The end date is before the start date.'); end if;
  update public.executive_terms set status = 'ended', end_date = v_end, end_reason = left(btrim(coalesce(p_reason, '')), 500), ended_by = v_uid where id = p_id;
  perform public._audit('term.end', 'leadership', (select organisation_id from public.choirs where id = p_choir), p_choir, 'term', p_id::text,
    format('%s: %s', t.position_title, t.member_name), 'Ended a term of office', coalesce(p_reason, ''));
end $$;

/** Removes a term recorded by mistake (a reason is required and audited). */
create function public.term_delete(p_choir uuid, p_id uuid, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.executive_terms;
begin
  if not public.has_choir_perm(p_choir, 'leadership.manage') then perform public._deny(); end if;
  select * into t from public.executive_terms where id = p_id and choir_id = p_choir;
  if t.id is null then perform public._invalid('Term not found.'); end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then perform public._invalid('Say why this record is being removed.'); end if;
  delete from public.executive_terms where id = p_id;
  perform public._audit('term.delete', 'leadership', (select organisation_id from public.choirs where id = p_choir), p_choir, 'term', p_id::text,
    format('%s: %s', t.position_title, t.member_name), 'Removed a term recorded by mistake', p_reason,
    jsonb_build_object('start_date', t.start_date, 'end_date', t.end_date));
end $$;

create function public.committee_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  x public.committees;
  v_name text; v_status text;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'committees.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into x from public.committees where id = p_id and choir_id = p_choir;
    if x.id is null then perform public._invalid('Committee not found.'); end if;
  end if;
  v_name := public._txt(p, 'name', coalesce(x.name, ''), 100);
  v_status := public._txt(p, 'status', coalesce(x.status, 'active'), 20);
  if char_length(v_name) < 2 then perform public._invalid('Please give the committee a name.'); end if;
  if v_status not in ('active', 'dissolved') then perform public._invalid('Unknown status.'); end if;
  if exists (select 1 from public.committees where choir_id = p_choir and lower(name) = lower(v_name) and id is distinct from p_id) then
    perform public._invalid('This choir already has a committee with that name.');
  end if;
  if p_id is null then
    insert into public.committees (choir_id, name, description, status) values (p_choir, v_name, public._txt(p, 'description', '', 1000), v_status) returning * into x;
  else
    update public.committees set name = v_name, description = public._txt(p, 'description', x.description, 1000), status = v_status where id = p_id;
    if v_status = 'dissolved' and x.status = 'active' then
      update public.committee_members set status = 'ended', end_date = coalesce(end_date, current_date) where committee_id = p_id and status = 'serving';
    end if;
  end if;
  perform public._audit(case when p_id is null then 'committee.create' else 'committee.update' end, 'leadership', c.organisation_id, p_choir, 'committee',
    coalesce(p_id, x.id)::text, v_name, case when p_id is null then 'Added committee' when v_status = 'dissolved' and x.status = 'active' then 'Dissolved committee' else 'Updated committee' end);
  return coalesce(p_id, x.id);
end $$;

create function public.committee_delete(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  x public.committees;
begin
  if not public.has_choir_perm(p_choir, 'committees.manage') then perform public._deny(); end if;
  select * into x from public.committees where id = p_id and choir_id = p_choir;
  if x.id is null then perform public._invalid('Committee not found.'); end if;
  if exists (select 1 from public.committee_members where committee_id = p_id) then
    perform public._invalid('This committee has had members. Dissolve it instead, so its history is kept.');
  end if;
  delete from public.committees where id = p_id;
  perform public._audit('committee.delete', 'leadership', (select organisation_id from public.choirs where id = p_choir), p_choir, 'committee', p_id::text, x.name, 'Deleted committee');
end $$;

create function public.seat_save(p_choir uuid, p_committee uuid, p_membership uuid, p_role_title text, p_start date) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  x public.committees;
  m public.memberships;
  v_id uuid;
begin
  if not public.has_choir_perm(p_choir, 'committees.manage') then perform public._deny(); end if;
  select * into x from public.committees where id = p_committee and choir_id = p_choir;
  if x.id is null then perform public._invalid('Committee not found.'); end if;
  if x.status <> 'active' then perform public._invalid('This committee has been dissolved.'); end if;
  select * into m from public.memberships where id = p_membership and choir_id = p_choir and not archived and status in ('active', 'on_leave', 'inactive');
  if m.id is null then perform public._invalid('Choose a current member of this choir.'); end if;
  if exists (select 1 from public.committee_members where committee_id = p_committee and membership_id = m.id and status = 'serving') then
    perform public._invalid(format('%s is already on this committee.', m.full_name));
  end if;
  if char_length(coalesce(p_role_title, '')) > 80 then perform public._invalid('The role title is too long.'); end if;
  insert into public.committee_members (committee_id, choir_id, membership_id, member_name, role_title, start_date)
  values (p_committee, p_choir, m.id, m.full_name, btrim(coalesce(p_role_title, '')), coalesce(p_start, current_date)) returning id into v_id;
  perform public._audit('committee.seat_add', 'leadership', m.organisation_id, p_choir, 'committee_member', v_id::text, format('%s: %s', x.name, m.full_name),
    format('Added %s to %s', m.full_name, x.name));
  return v_id;
end $$;

create function public.seat_end(p_choir uuid, p_id uuid, p_end date) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  s public.committee_members;
begin
  if not public.has_choir_perm(p_choir, 'committees.manage') then perform public._deny(); end if;
  select * into s from public.committee_members where id = p_id and choir_id = p_choir;
  if s.id is null then perform public._invalid('Not found.'); end if;
  if s.status <> 'serving' then perform public._invalid('This person has already left the committee.'); end if;
  update public.committee_members set status = 'ended', end_date = greatest(coalesce(p_end, current_date), s.start_date) where id = p_id;
  perform public._audit('committee.seat_end', 'leadership', (select organisation_id from public.choirs where id = p_choir), p_choir, 'committee_member', p_id::text,
    s.member_name, format('%s left the committee', s.member_name));
end $$;

-- ---------------------------------------------------------------------------------------
-- Patrons
-- ---------------------------------------------------------------------------------------

create table public.patrons (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  patron_type text not null default 'individual' check (patron_type in ('individual', 'family', 'business', 'institution', 'foundation', 'other')),
  display_name text not null check (char_length(display_name) between 2 and 150),
  name_key text not null default '',
  email text not null default '' check (char_length(email) <= 150),
  contact_person text not null default '' check (char_length(contact_person) <= 120),
  address_text text not null default '' check (char_length(address_text) <= 500),
  preferred_contact_method text not null default 'unspecified' check (preferred_contact_method in ('unspecified', 'phone', 'sms', 'whatsapp', 'email', 'none')),
  consent_status text not null default 'not_recorded' check (consent_status in ('not_recorded', 'given', 'other_basis', 'withdrawn')),
  consent_source text not null default '' check (char_length(consent_source) <= 300),
  consent_recorded_at date,
  do_not_contact boolean not null default false,
  status text not null default 'active' check (status in ('active', 'inactive', 'archived')),
  archived_reason text not null default '' check (char_length(archived_reason) <= 500),
  notes text not null default '' check (char_length(notes) <= 2000),
  created_by uuid references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index patrons_org_idx on public.patrons (organisation_id);
create trigger patrons_touch before update on public.patrons for each row execute function public._touch_updated_at();

create table public.patron_phones (
  patron_id uuid primary key references public.patrons (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  primary_phone text not null default '' check (char_length(primary_phone) <= 40),
  phone_key text not null default '',
  alternative_phone text not null default '' check (char_length(alternative_phone) <= 40),
  alt_phone_key text not null default ''
);

create table public.patron_affiliations (
  id uuid primary key default gen_random_uuid(),
  patron_id uuid not null references public.patrons (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  choir_id uuid references public.choirs (id) on delete cascade,
  relationship_category text not null default '' check (char_length(relationship_category) <= 60),
  relationship_start date,
  relationship_end date,
  status text not null default 'active' check (status in ('active', 'ended')),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
create unique index patron_affiliations_active_key on public.patron_affiliations (patron_id, coalesce(choir_id::text, '')) where status = 'active';

/** Holds the permission over this patron: organisation-wide, or in a choir it is affiliated with. */
create function public.can_on_patron(p_patron uuid, p_key text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.patrons p where p.id = p_patron and public.has_org_perm(p.organisation_id, p_key))
      or exists (select 1 from public.patron_affiliations a where a.patron_id = p_patron and a.status = 'active' and a.choir_id is not null
                 and public.has_choir_perm(a.choir_id, p_key))
$$;

alter table public.patrons enable row level security;
alter table public.patron_phones enable row level security;
alter table public.patron_affiliations enable row level security;
grant select on public.patrons, public.patron_phones, public.patron_affiliations to authenticated;

create policy patrons_read on public.patrons for select to authenticated using (public.can_on_patron(id, 'patrons.view'));
create policy patron_phones_read on public.patron_phones for select to authenticated using (public.can_on_patron(patron_id, 'patrons.view_phone'));
create policy patron_affiliations_read on public.patron_affiliations for select to authenticated using (
  public.has_org_perm(organisation_id, 'patrons.view') or (choir_id is not null and public.has_choir_perm(choir_id, 'patrons.view'))
);

/** Resolves a patron scope ({organisation|choir, id}) and requires a permission there. */
create function public._patron_scope(p_level text, p_scope uuid, p_key text, out o_org uuid, out o_choir uuid)
language plpgsql stable security definer set search_path = '' as $$
begin
  if p_level = 'organisation' then
    select id into o_org from public.organisations where id = p_scope;
    if o_org is null or not public.has_org_perm(o_org, p_key) then raise exception 'You do not have permission to do that.' using errcode = '42501'; end if;
  elsif p_level = 'choir' then
    select organisation_id, id into o_org, o_choir from public.choirs where id = p_scope;
    if o_choir is null or not public.has_choir_perm(o_choir, p_key) then raise exception 'You do not have permission to do that.' using errcode = '42501'; end if;
  else
    raise exception 'Unknown scope.' using errcode = '22023';
  end if;
end $$;

/** The patron, if it is reachable from this scope (choir: affiliated with that choir). */
create function public._patron_in_scope(p_patron uuid, p_org uuid, p_choir uuid) returns public.patrons
language plpgsql stable security definer set search_path = '' as $$
declare
  x public.patrons;
begin
  select * into x from public.patrons where id = p_patron and organisation_id = p_org;
  if x.id is null or (p_choir is not null and not exists (select 1 from public.patron_affiliations a where a.patron_id = x.id and a.choir_id = p_choir and a.status = 'active')) then
    raise exception 'Patron not found.' using errcode = '22023';
  end if;
  return x;
end $$;

/** Same name or phone inside the organisation: names only, never contact details. */
create function public._patron_matches(p_org uuid, p_choir uuid, p_name text, p_phone text, p_ignore uuid default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'display_name', p.display_name, 'status', p.status,
    'linked_here', exists (select 1 from public.patron_affiliations a where a.patron_id = p.id and a.status = 'active' and a.choir_id is not distinct from p_choir))), '[]')
  from public.patrons p left join public.patron_phones ph on ph.patron_id = p.id
  where p.organisation_id = p_org and p.id is distinct from p_ignore and p.status <> 'archived' and (
    (public._name_key(p_name) <> '' and p.name_key = public._name_key(p_name))
    or (char_length(public._phone_key(p_phone)) >= 9 and public._phone_key(p_phone) in (ph.phone_key, ph.alt_phone_key)))
$$;

/** Ghanaian numbers are stored in international form; others as typed. */
create function public._norm_phone(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  d text := regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g');
begin
  if btrim(coalesce(p, '')) = '' then return ''; end if;
  if d ~ '^0[0-9]{9}' and char_length(d) = 10 then return '+233' || substr(d, 2); end if;
  if d ~ '^233[0-9]{9}' and char_length(d) = 12 then return '+' || d; end if;
  return btrim(p);
end $$;

/**
 * Create (p_id null) or edit a patron. Created from a choir, it is affiliated with that choir.
 * A likely duplicate in the organisation returns {created:false, matches:[...]} unless
 * p_confirm_duplicate. Phones are saved only by someone holding patrons.view_phone.
 */
create function public.patron_save(p_level text, p_scope uuid, p_id uuid, p jsonb, p_confirm_duplicate boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
  x public.patrons;
  ph public.patron_phones;
  v_phones boolean;
  v_name text; v_type text; v_email text; v_p1 text; v_p2 text;
  v_matches jsonb;
begin
  select o_org, o_choir into v_org, v_choir from public._patron_scope(p_level, p_scope, case when p_id is null then 'patrons.create' else 'patrons.edit' end);
  v_phones := case when v_choir is null then public.has_org_perm(v_org, 'patrons.view_phone') else public.has_choir_perm(v_choir, 'patrons.view_phone') end;
  if p_id is not null then
    x := public._patron_in_scope(p_id, v_org, v_choir);
    if x.status = 'archived' then perform public._invalid('This record is archived. Restore it before editing.'); end if;
    select * into ph from public.patron_phones where patron_id = p_id;
  end if;
  if not v_phones and p ?| array['primary_phone', 'alternative_phone'] then
    perform public._deny('You need permission to see phone numbers before you can change them.');
  end if;
  v_name := public._txt(p, 'display_name', coalesce(x.display_name, ''), 150);
  v_type := public._txt(p, 'patron_type', coalesce(x.patron_type, 'individual'), 20);
  v_email := lower(public._txt(p, 'email', coalesce(x.email, ''), 150));
  v_p1 := public._norm_phone(public._txt(p, 'primary_phone', coalesce(ph.primary_phone, ''), 40));
  v_p2 := public._norm_phone(public._txt(p, 'alternative_phone', coalesce(ph.alternative_phone, ''), 40));
  if char_length(v_name) < 2 then perform public._invalid('Please enter the patron''s name.'); end if;
  if v_type not in ('individual', 'family', 'business', 'institution', 'foundation', 'other') then perform public._invalid('Unknown patron type.'); end if;
  perform public._check_email(v_email);
  perform public._check_phone(v_p1, 'phone number');
  perform public._check_phone(v_p2, 'alternative phone number');

  if p_id is null then
    v_matches := public._patron_matches(v_org, v_choir, v_name, v_p1);
    if jsonb_array_length(v_matches) > 0 and not p_confirm_duplicate then
      return jsonb_build_object('created', false, 'matches', v_matches);
    end if;
    insert into public.patrons (organisation_id, patron_type, display_name, name_key, email, contact_person, address_text, notes, created_by, updated_by)
    values (v_org, v_type, v_name, public._name_key(v_name), v_email, public._txt(p, 'contact_person', '', 120), public._txt(p, 'address_text', '', 500),
            public._txt(p, 'notes', '', 2000), v_uid, v_uid)
    returning * into x;
    insert into public.patron_affiliations (patron_id, organisation_id, choir_id, relationship_category, relationship_start, created_by)
    values (x.id, v_org, v_choir, public._txt(p, 'relationship_category', '', 60), public._date(p, 'relationship_start', null, 'Start of relationship'), v_uid);
  else
    update public.patrons set patron_type = v_type, display_name = v_name, name_key = public._name_key(v_name), email = v_email,
      contact_person = public._txt(p, 'contact_person', x.contact_person, 120), address_text = public._txt(p, 'address_text', x.address_text, 500),
      notes = public._txt(p, 'notes', x.notes, 2000), updated_by = v_uid
    where id = x.id;
  end if;
  if v_phones then
    insert into public.patron_phones (patron_id, organisation_id, primary_phone, phone_key, alternative_phone, alt_phone_key)
    values (x.id, v_org, v_p1, public._phone_key(v_p1), v_p2, public._phone_key(v_p2))
    on conflict (patron_id) do update set primary_phone = excluded.primary_phone, phone_key = excluded.phone_key,
      alternative_phone = excluded.alternative_phone, alt_phone_key = excluded.alt_phone_key;
  end if;
  -- Contact values are named in the audit log but never copied into it.
  perform public._audit(case when p_id is null then 'patron.create' else 'patron.update' end, 'patrons', v_org, v_choir, 'patron', x.id::text, v_name,
    case when p_id is null then 'Added patron' else 'Updated patron details' end, '',
    case when p_id is null and jsonb_array_length(v_matches) > 0 then jsonb_build_object('duplicate_warning', true) else '{}'::jsonb end);
  return jsonb_build_object('created', p_id is null, 'id', x.id);
end $$;

/**
 * A choir links a patron the organisation already has. The caller must show they know the
 * patron (the same name or phone number), so ids alone cannot be used to fish for records.
 */
create function public.patron_link(p_choir uuid, p_patron uuid, p_name text, p_phone text, p_category text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_dummy uuid;
  x public.patrons;
begin
  select o_org, o_choir into v_org, v_dummy from public._patron_scope('choir', p_choir, 'patrons.manage_affiliations');
  select * into x from public.patrons where id = p_patron and organisation_id = v_org and status <> 'archived';
  if x.id is null or not exists (select 1 from jsonb_array_elements(public._patron_matches(v_org, p_choir, p_name, p_phone)) e where (e ->> 'id')::uuid = x.id) then
    perform public._invalid('That record does not match the name or phone number you entered.');
  end if;
  if exists (select 1 from public.patron_affiliations where patron_id = x.id and choir_id = p_choir and status = 'active') then
    perform public._invalid('This patron is already in your directory.');
  end if;
  insert into public.patron_affiliations (patron_id, organisation_id, choir_id, relationship_category, relationship_start, created_by)
  values (x.id, v_org, p_choir, left(btrim(coalesce(p_category, '')), 60), current_date, v_uid);
  perform public._audit('patron.link', 'patrons', v_org, p_choir, 'patron', x.id::text, x.display_name, 'Linked an existing patron to the choir');
end $$;

/** Organisation administrators affiliate a patron with any of their choirs, or the organisation. */
create function public.patron_affiliate(p_level text, p_scope uuid, p_patron uuid, p_target_choir uuid, p_category text, p_start date) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
  x public.patrons;
begin
  select o_org, o_choir into v_org, v_choir from public._patron_scope(p_level, p_scope, 'patrons.manage_affiliations');
  x := public._patron_in_scope(p_patron, v_org, v_choir);
  if v_choir is not null and p_target_choir is distinct from v_choir then perform public._deny('From a choir you can only link patrons to that choir.'); end if;
  if p_target_choir is not null and not exists (select 1 from public.choirs where id = p_target_choir and organisation_id = v_org) then
    perform public._invalid('Choose one of this organisation''s choirs.');
  end if;
  if char_length(coalesce(p_category, '')) > 60 then perform public._invalid('The category is too long.'); end if;
  insert into public.patron_affiliations (patron_id, organisation_id, choir_id, relationship_category, relationship_start, created_by)
  values (x.id, v_org, p_target_choir, btrim(coalesce(p_category, '')), p_start, v_uid)
  on conflict (patron_id, coalesce(choir_id::text, '')) where status = 'active'
  do update set relationship_category = excluded.relationship_category, relationship_start = coalesce(excluded.relationship_start, patron_affiliations.relationship_start);
  perform public._audit('patron.affiliate', 'patrons', v_org, v_choir, 'patron', x.id::text, x.display_name,
    format('Affiliated with %s', coalesce((select name from public.choirs where id = p_target_choir), 'the organisation')));
end $$;

create function public.patron_unaffiliate(p_level text, p_scope uuid, p_affiliation uuid, p_end date) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
  a public.patron_affiliations;
begin
  select o_org, o_choir into v_org, v_choir from public._patron_scope(p_level, p_scope, 'patrons.manage_affiliations');
  select * into a from public.patron_affiliations where id = p_affiliation and organisation_id = v_org;
  if a.id is null or (v_choir is not null and a.choir_id is distinct from v_choir) then perform public._invalid('Not found.'); end if;
  if a.status <> 'active' then perform public._invalid('This relationship has already ended.'); end if;
  update public.patron_affiliations set status = 'ended', relationship_end = coalesce(p_end, current_date) where id = a.id;
  perform public._audit('patron.unaffiliate', 'patrons', v_org, v_choir, 'patron', a.patron_id::text, (select display_name from public.patrons where id = a.patron_id),
    format('Ended relationship with %s', coalesce((select name from public.choirs where id = a.choir_id), 'the organisation')));
end $$;

create function public.patron_set_consent(p_level text, p_scope uuid, p_patron uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
  x public.patrons;
  v_status text; v_method text; v_dnc boolean;
begin
  select o_org, o_choir into v_org, v_choir from public._patron_scope(p_level, p_scope, 'patrons.manage_consent');
  x := public._patron_in_scope(p_patron, v_org, v_choir);
  v_status := public._txt(p, 'consent_status', x.consent_status, 20);
  v_method := public._txt(p, 'preferred_contact_method', x.preferred_contact_method, 20);
  v_dnc := coalesce((p ->> 'do_not_contact')::boolean, x.do_not_contact);
  if v_status not in ('not_recorded', 'given', 'other_basis', 'withdrawn') then perform public._invalid('Unknown consent status.'); end if;
  if v_method not in ('unspecified', 'phone', 'sms', 'whatsapp', 'email', 'none') then perform public._invalid('Unknown contact method.'); end if;
  if v_status in ('given', 'other_basis') and public._txt(p, 'consent_source', x.consent_source, 300) = '' then
    perform public._invalid('Say how consent was given (for example "signed form, March 2026").');
  end if;
  update public.patrons set consent_status = v_status, preferred_contact_method = v_method, do_not_contact = v_dnc or v_status = 'withdrawn',
    consent_source = public._txt(p, 'consent_source', x.consent_source, 300),
    consent_recorded_at = case when v_status is distinct from x.consent_status then current_date else x.consent_recorded_at end, updated_by = v_uid
  where id = x.id;
  perform public._audit('patron.consent', 'patrons', v_org, v_choir, 'patron', x.id::text, x.display_name,
    format('Consent %s -> %s%s', x.consent_status, v_status, case when v_dnc or v_status = 'withdrawn' then '; Do Not Contact' else '' end));
end $$;

create function public.patron_archive(p_level text, p_scope uuid, p_patron uuid, p_archived boolean, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
  x public.patrons;
begin
  select o_org, o_choir into v_org, v_choir from public._patron_scope(p_level, p_scope, 'patrons.archive');
  x := public._patron_in_scope(p_patron, v_org, v_choir);
  if p_archived and char_length(btrim(coalesce(p_reason, ''))) < 3 then perform public._invalid('Give a reason for archiving this record.'); end if;
  update public.patrons set status = case when p_archived then 'archived' else 'active' end,
    archived_reason = case when p_archived then left(btrim(p_reason), 500) else '' end, updated_by = v_uid
  where id = x.id;
  perform public._audit(case when p_archived then 'patron.archive' else 'patron.restore' end, 'patrons', v_org, v_choir, 'patron', x.id::text, x.display_name,
    case when p_archived then 'Archived patron' else 'Restored patron' end, coalesce(p_reason, ''));
end $$;

/**
 * Export the directory ('directory') or a contact list ('outreach', which leaves out Do Not
 * Contact and withdrawn consent). Needs patrons.export; refusals are audited and return
 * {denied:true}. Phones only for holders of patrons.view_phone.
 */
create function public.patron_export(p_level text, p_scope uuid, p_purpose text default 'directory') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_choir uuid;
  v_phones boolean;
  v_rows jsonb;
begin
  if p_level = 'organisation' then
    select id into v_org from public.organisations where id = p_scope;
  elsif p_level = 'choir' then
    select organisation_id, id into v_org, v_choir from public.choirs where id = p_scope;
  end if;
  if v_org is null or not public.can_see_org(v_org) then perform public._deny(); end if;
  if not (case when v_choir is null then public.has_org_perm(v_org, 'patrons.export') else public.has_choir_perm(v_choir, 'patrons.export') end) then
    perform public._audit('patron.export', 'patrons', v_org, v_choir, 'patron', '', '', 'Export refused: no permission', '', jsonb_build_object('purpose', p_purpose), 'denied');
    return jsonb_build_object('denied', true);
  end if;
  if p_purpose not in ('directory', 'outreach') then perform public._invalid('Unknown export.'); end if;
  v_phones := case when v_choir is null then public.has_org_perm(v_org, 'patrons.view_phone') else public.has_choir_perm(v_choir, 'patrons.view_phone') end;
  select coalesce(jsonb_agg(jsonb_build_object('display_name', p.display_name, 'patron_type', p.patron_type, 'contact_person', p.contact_person,
      'email', p.email, 'preferred_contact_method', p.preferred_contact_method, 'consent_status', p.consent_status, 'do_not_contact', p.do_not_contact,
      'status', p.status, 'address', p.address_text)
      || case when v_phones then jsonb_build_object('primary_phone', coalesce(ph.primary_phone, ''), 'alternative_phone', coalesce(ph.alternative_phone, '')) else '{}'::jsonb end
      order by p.display_name), '[]')
  into v_rows
  from public.patrons p left join public.patron_phones ph on ph.patron_id = p.id
  where p.organisation_id = v_org and p.status <> 'archived'
    and (v_choir is null or exists (select 1 from public.patron_affiliations a where a.patron_id = p.id and a.choir_id = v_choir and a.status = 'active'))
    and (p_purpose = 'directory' or (not p.do_not_contact and p.consent_status <> 'withdrawn'));
  perform public._audit('patron.export', 'patrons', v_org, v_choir, 'patron', '', '',
    format('Exported %s patrons (%s)%s', jsonb_array_length(v_rows), p_purpose, case when v_phones then ' with phone numbers' else '' end), '',
    jsonb_build_object('count', jsonb_array_length(v_rows), 'purpose', p_purpose, 'phones', v_phones));
  return jsonb_build_object('rows', v_rows, 'phones', v_phones);
end $$;

-- ---------------------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------------------

revoke execute on function public._seed_positions(uuid), public._patron_scope(text, uuid, text), public._patron_in_scope(uuid, uuid, uuid),
  public._patron_matches(uuid, uuid, text, text, uuid), public._norm_phone(text) from public, anon, authenticated;
revoke execute on function public.can_on_patron(uuid, text) from public, anon;
grant execute on function public.can_on_patron(uuid, text),
  public.leadership_get(uuid), public.leadership_members(uuid), public.position_save(uuid, uuid, jsonb), public.position_delete(uuid, uuid),
  public.term_save(uuid, uuid, jsonb), public.term_end(uuid, uuid, date, text), public.term_delete(uuid, uuid, text),
  public.committee_save(uuid, uuid, jsonb), public.committee_delete(uuid, uuid), public.seat_save(uuid, uuid, uuid, text, date), public.seat_end(uuid, uuid, date),
  public.patron_save(text, uuid, uuid, jsonb, boolean), public.patron_link(uuid, uuid, text, text, text),
  public.patron_affiliate(text, uuid, uuid, uuid, text, date), public.patron_unaffiliate(text, uuid, uuid, date),
  public.patron_set_consent(text, uuid, uuid, jsonb), public.patron_archive(text, uuid, uuid, boolean, text), public.patron_export(text, uuid, text)
  to authenticated;

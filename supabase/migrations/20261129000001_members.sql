-- CHOIR360 Phase 2a: the member register and applications to join.
--
-- Who sees what (enforced by RLS on reads, by the RPCs on writes):
--   members.view            the register: name, number, section, status, contact details.
--                           A section-limited role sees only its own section.
--   members.view_sensitive  date of birth, address, occupation, emergency contact (table
--                           member_private) and officers' notes (table member_notes).
--   the member themselves   their own membership and own private details, never the notes.
--   archived records        only with members.archive.
-- Status, section and number changes always write membership_history and the audit log.

-- ---------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------

create table public.memberships (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete set null,
  member_number text not null default '' check (char_length(member_number) <= 30),
  status text not null default 'active' check (status in ('applicant', 'pending', 'active', 'inactive', 'on_leave', 'alumni', 'exited')),
  section_id uuid references public.sections (id) on delete restrict,
  full_name text not null check (char_length(full_name) between 2 and 120),
  name_key text not null default '',
  email text not null default '' check (char_length(email) <= 150),
  phone text not null default '' check (char_length(phone) <= 40),
  phone_key text not null default '',
  gender text not null default 'unspecified' check (gender in ('male', 'female', 'unspecified')),
  voice_part text not null default '' check (char_length(voice_part) <= 40),
  joined_on date,
  left_on date,
  archived boolean not null default false,
  archived_reason text not null default '' check (char_length(archived_reason) <= 500),
  created_by uuid references public.profiles (id) on delete set null,
  updated_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index memberships_choir_idx on public.memberships (choir_id);
create index memberships_user_idx on public.memberships (user_id) where user_id is not null;
create unique index memberships_number_key on public.memberships (choir_id, member_number) where member_number <> '';
create unique index memberships_email_key on public.memberships (choir_id, lower(email)) where email <> '' and not archived;
create trigger memberships_touch before update on public.memberships for each row execute function public._touch_updated_at();

create table public.member_private (
  membership_id uuid primary key references public.memberships (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  date_of_birth date,
  address text not null default '' check (char_length(address) <= 500),
  occupation text not null default '' check (char_length(occupation) <= 120),
  emergency_contact_name text not null default '' check (char_length(emergency_contact_name) <= 120),
  emergency_contact_phone text not null default '' check (char_length(emergency_contact_phone) <= 40)
);

create table public.member_notes (
  membership_id uuid primary key references public.memberships (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  notes text not null default '' check (char_length(notes) <= 2000)
);

create table public.membership_history (
  id bigint generated always as identity primary key,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  kind text not null check (kind in ('created', 'status', 'section', 'number', 'linked', 'archived', 'restored')),
  from_value text not null default '',
  to_value text not null default '',
  reason text not null default '',
  effective_date date not null default current_date,
  changed_by uuid,
  changed_by_name text not null default '',
  at timestamptz not null default now()
);
create index membership_history_m_idx on public.membership_history (membership_id);
create trigger membership_history_immutable before update or delete on public.membership_history
  for each row when (pg_trigger_depth() = 0) execute function public._audit_immutable();

create table public.counters (
  key text primary key,
  value bigint not null default 0
);

create table public.membership_applications (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  full_name text not null check (char_length(full_name) between 2 and 120),
  name_key text not null default '',
  email text not null default '',
  phone text not null default '' check (char_length(phone) <= 40),
  phone_key text not null default '',
  gender text not null default 'unspecified' check (gender in ('male', 'female', 'unspecified')),
  date_of_birth date,
  preferred_section_id uuid references public.sections (id) on delete set null,
  experience text not null default '' check (char_length(experience) <= 2000),
  message text not null default '' check (char_length(message) <= 2000),
  consent boolean not null default false,
  status text not null default 'submitted' check (status in ('submitted', 'changes_requested', 'approved', 'rejected', 'withdrawn')),
  submitted_at timestamptz not null default now(),
  review_note text not null default '' check (char_length(review_note) <= 1000),
  reviewed_by uuid references public.profiles (id) on delete set null,
  reviewed_by_name text not null default '',
  reviewed_at timestamptz,
  membership_id uuid references public.memberships (id) on delete set null,
  created_at timestamptz not null default now()
);
create index applications_choir_idx on public.membership_applications (choir_id, status);
create index applications_user_idx on public.membership_applications (user_id);

-- ---------------------------------------------------------------------------------------
-- Access helpers: membership now gives standing in a choir.
-- ---------------------------------------------------------------------------------------

/** The caller's own membership in a choir that lets them into its workspace, if any. */
create function public.my_membership(p_choir uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select m.id from public.memberships m
  join public.choirs c on c.id = m.choir_id
  join public.organisations o on o.id = c.organisation_id
  join public.profiles p on p.id = m.user_id
  where m.choir_id = p_choir and m.user_id = auth.uid() and p.status = 'active'
    and not m.archived and m.status in ('active', 'on_leave', 'inactive')
    and c.status = 'active' and o.status = 'active'
  order by m.created_at limit 1
$$;

create or replace function public.can_see_choir(p_choir uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select cardinality(public.choir_perms(p_choir)) > 0
      or public.choir_section_perms(p_choir) <> '{}'::jsonb
      or public.my_membership(p_choir) is not null
$$;

/** Members visible: whole-choir members.view, or members.view for that member's section. */
create function public.can_view_member(p_choir uuid, p_section uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.has_choir_perm(p_choir, 'members.view', p_section)
$$;

-- ---------------------------------------------------------------------------------------
-- RLS (reads only)
-- ---------------------------------------------------------------------------------------

alter table public.memberships enable row level security;
alter table public.member_private enable row level security;
alter table public.member_notes enable row level security;
alter table public.membership_history enable row level security;
alter table public.counters enable row level security;
alter table public.membership_applications enable row level security;
grant select on public.memberships, public.member_private, public.member_notes, public.membership_history, public.membership_applications to authenticated;

create policy memberships_read on public.memberships for select to authenticated using (
  user_id = (select auth.uid())
  or (public.can_view_member(choir_id, section_id) and (not archived or public.has_choir_perm(choir_id, 'members.archive')))
);

create policy member_private_read on public.member_private for select to authenticated using (
  exists (select 1 from public.memberships m where m.id = membership_id and m.user_id = (select auth.uid()))
  or public.has_choir_perm(choir_id, 'members.view_sensitive')
);

create policy member_notes_read on public.member_notes for select to authenticated
  using (public.has_choir_perm(choir_id, 'members.view_sensitive'));

create policy membership_history_read on public.membership_history for select to authenticated using (
  exists (select 1 from public.memberships m where m.id = membership_id and public.can_view_member(m.choir_id, m.section_id))
);

create policy applications_read on public.membership_applications for select to authenticated using (
  user_id = (select auth.uid()) or public.has_choir_perm(choir_id, 'members.approve')
);

-- ---------------------------------------------------------------------------------------
-- Internal helpers
-- ---------------------------------------------------------------------------------------

create function public._name_key(p text) returns text
language sql immutable set search_path = '' as $$
  select coalesce(string_agg(w, ' ' order by w), '')
  from unnest(regexp_split_to_array(btrim(regexp_replace(lower(coalesce(p, '')), '[^a-z0-9]+', ' ', 'g')), ' ')) w
  where w <> ''
$$;

/** Last 9 digits, so 024 123 4567 and +233 24 123 4567 match. */
create function public._phone_key(p text) returns text
language sql immutable set search_path = '' as $$
  select right(regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g'), 9)
$$;

create function public._check_phone(p text, p_label text) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if coalesce(p, '') <> '' and (char_length(p) < 9 or char_length(p) > 40 or p ~ '[^-+0-9 ()]') then
    raise exception 'Enter a valid % (for example 024 123 4567).', p_label using errcode = '22023';
  end if;
end $$;

create function public._check_email(p text) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if coalesce(p, '') <> '' and (p ~ '[[:space:]]' or p !~ '^[^@]+@[^@]+[.][^@]+') then
    raise exception 'Enter a valid email address.' using errcode = '22023';
  end if;
end $$;

/** A date from JSON: empty means null; never in the future when p_not_future. */
create function public._date(p jsonb, p_key text, p_current date, p_label text, p_not_future boolean default true) returns date
language plpgsql stable set search_path = '' as $$
declare
  v date;
begin
  if not (p ? p_key) then return p_current; end if;
  if coalesce(p ->> p_key, '') = '' then return null; end if;
  begin
    v := (p ->> p_key)::date;
  exception when others then
    raise exception '% is not a valid date.', p_label using errcode = '22023';
  end;
  if p_not_future and v > current_date then
    raise exception '% cannot be in the future.', p_label using errcode = '22023';
  end if;
  if v < date '1900-01-01' then
    raise exception '% is too far in the past.', p_label using errcode = '22023';
  end if;
  return v;
end $$;

/** Next free member number for a choir, e.g. AC-0001 (locks the choir's counter row). */
create function public._next_member_number(p_choir uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  c public.choirs;
  v_key text := 'member:' || p_choir;
  n bigint;
  v_num text;
begin
  select * into c from public.choirs where id = p_choir;
  insert into public.counters (key, value) values (v_key, 0) on conflict (key) do nothing;
  select value into n from public.counters where key = v_key for update;
  loop
    n := n + 1;
    v_num := c.member_no_prefix || lpad(n::text, c.member_no_digits, '0');
    exit when not exists (select 1 from public.memberships where choir_id = p_choir and member_number = v_num);
  end loop;
  update public.counters set value = n where key = v_key;
  return v_num;
end $$;

create function public._member_history(p_m public.memberships, p_kind text, p_from text, p_to text, p_reason text default '', p_effective date default current_date)
returns void language plpgsql security definer set search_path = '' as $$
begin
  insert into public.membership_history (membership_id, choir_id, kind, from_value, to_value, reason, effective_date, changed_by, changed_by_name)
  values (p_m.id, p_m.choir_id, p_kind, coalesce(p_from, ''), coalesce(p_to, ''), left(coalesce(p_reason, ''), 500), coalesce(p_effective, current_date),
          auth.uid(), coalesce((select coalesce(nullif(full_name, ''), email) from public.profiles where id = auth.uid()), 'System'));
end $$;

/** Likely duplicates inside one choir: same name (any word order), phone or email. */
create function public._member_duplicates(p_choir uuid, p_name text, p_phone text, p_email text, p_ignore uuid default null) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'full_name', m.full_name, 'member_number', m.member_number, 'status', m.status,
    'match', array_remove(array[
      case when public._name_key(p_name) <> '' and m.name_key = public._name_key(p_name) then 'name' end,
      case when char_length(public._phone_key(p_phone)) >= 9 and m.phone_key = public._phone_key(p_phone) then 'phone' end,
      case when coalesce(p_email, '') <> '' and lower(m.email) = lower(p_email) then 'email' end], null))), '[]')
  from public.memberships m
  where m.choir_id = p_choir and not m.archived and m.id is distinct from p_ignore and (
    (public._name_key(p_name) <> '' and m.name_key = public._name_key(p_name))
    or (char_length(public._phone_key(p_phone)) >= 9 and m.phone_key = public._phone_key(p_phone))
    or (coalesce(p_email, '') <> '' and lower(m.email) = lower(p_email)))
$$;

/** Section of this choir (or null), or stop. */
create function public._choir_section(p_choir uuid, p_section text) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v uuid;
begin
  if coalesce(p_section, '') = '' then return null; end if;
  select id into v from public.sections where choir_id = p_choir and id::text = p_section;
  if v is null then raise exception 'Choose one of this choir''s sections.' using errcode = '22023'; end if;
  return v;
end $$;

/** The account with this email that is not already on the choir's register, if any. */
create function public._account_for(p_choir uuid, p_email text) returns uuid
language sql stable security definer set search_path = '' as $$
  select p.id from public.profiles p
  where coalesce(p_email, '') <> '' and lower(p.email) = lower(p_email)
    and not exists (select 1 from public.memberships m where m.choir_id = p_choir and m.user_id = p.id and not m.archived)
$$;

-- ---------------------------------------------------------------------------------------
-- Officer actions on the register
-- ---------------------------------------------------------------------------------------

/**
 * Adds a member. Returns {created:false, duplicates:[...]} when the person looks like someone
 * already on the register, unless p_confirm_duplicate.
 */
create function public.member_create(p_choir uuid, p jsonb, p_confirm_duplicate boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  m public.memberships;
  v_status text := coalesce(nullif(p ->> 'status', ''), 'active');
  v_dups jsonb;
  v_sensitive boolean;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'members.create') then perform public._deny(); end if;
  v_sensitive := public.has_choir_perm(p_choir, 'members.view_sensitive');

  m.full_name := public._txt(p, 'full_name', '', 120);
  m.email := lower(public._txt(p, 'email', '', 150));
  m.phone := public._txt(p, 'phone', '', 40);
  m.gender := coalesce(nullif(public._txt(p, 'gender', '', 20), ''), 'unspecified');
  m.voice_part := public._txt(p, 'voice_part', '', 40);
  m.joined_on := public._date(p, 'joined_on', null, 'Date joined');
  m.section_id := public._choir_section(p_choir, p ->> 'section_id');
  if char_length(m.full_name) < 2 then perform public._invalid('Please enter the member''s full name.'); end if;
  perform public._check_email(m.email);
  perform public._check_phone(m.phone, 'phone number');
  if m.gender not in ('male', 'female', 'unspecified') then perform public._invalid('Unknown gender value.'); end if;
  if v_status not in ('applicant', 'pending', 'active', 'inactive', 'on_leave', 'alumni', 'exited') then perform public._invalid('Unknown status.'); end if;
  if m.email <> '' and exists (select 1 from public.memberships x where x.choir_id = p_choir and not x.archived and lower(x.email) = m.email) then
    perform public._invalid('Another member of this choir already has this email.');
  end if;

  v_dups := public._member_duplicates(p_choir, m.full_name, m.phone, m.email);
  if jsonb_array_length(v_dups) > 0 and not p_confirm_duplicate then
    return jsonb_build_object('created', false, 'duplicates', v_dups);
  end if;

  insert into public.memberships (choir_id, organisation_id, user_id, member_number, status, section_id, full_name, name_key, email, phone, phone_key,
    gender, voice_part, joined_on, left_on, created_by, updated_by)
  values (p_choir, c.organisation_id, public._account_for(p_choir, m.email),
    case when v_status in ('active', 'inactive', 'on_leave', 'alumni', 'exited') then public._next_member_number(p_choir) else '' end,
    v_status, m.section_id, m.full_name, public._name_key(m.full_name), m.email, m.phone, public._phone_key(m.phone),
    m.gender, m.voice_part, m.joined_on, case when v_status in ('alumni', 'exited') then current_date end, v_uid, v_uid)
  returning * into m;

  if v_sensitive then
    insert into public.member_private (membership_id, choir_id, date_of_birth, address, occupation, emergency_contact_name, emergency_contact_phone)
    values (m.id, p_choir, public._date(p, 'date_of_birth', null, 'Date of birth'), public._txt(p, 'address', '', 500), public._txt(p, 'occupation', '', 120),
            public._txt(p, 'emergency_contact_name', '', 120), public._txt(p, 'emergency_contact_phone', '', 40));
    perform public._check_phone(p ->> 'emergency_contact_phone', 'emergency contact phone');
    if public._txt(p, 'notes', '', 2000) <> '' then
      insert into public.member_notes (membership_id, choir_id, notes) values (m.id, p_choir, public._txt(p, 'notes', '', 2000));
    end if;
  end if;

  perform public._member_history(m, 'created', '', v_status,
    case when jsonb_array_length(v_dups) > 0 then 'Added after a possible-duplicate warning.' else 'Added by an officer.' end, coalesce(m.joined_on, current_date));
  perform public._audit('member.create', 'members', c.organisation_id, p_choir, 'membership', m.id::text,
    m.full_name || case when m.member_number <> '' then ' (' || m.member_number || ')' else '' end, format('Added as %s', v_status), '',
    case when jsonb_array_length(v_dups) > 0 then jsonb_build_object('duplicate_warning', v_dups) else '{}'::jsonb end);
  return jsonb_build_object('created', true, 'id', m.id, 'member_number', m.member_number);
end $$;

/**
 * Edits a member's details. Whole-choir editors change everything (sensitive details too if
 * they hold members.view_sensitive); a section-limited editor changes contact fields only.
 */
create function public.member_update(p_choir uuid, p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.memberships;
  n public.memberships;
  v_full boolean;
  v_sensitive boolean;
  v_changed text[] := '{}';
  v_num text;
  pr public.member_private;
begin
  select * into m from public.memberships where id = p_id and choir_id = p_choir;
  if m.id is null or not public.can_view_member(p_choir, m.section_id) then perform public._invalid('Member not found.'); end if;
  if not public.has_choir_perm(p_choir, 'members.edit', m.section_id) then perform public._deny(); end if;
  if m.archived then perform public._invalid('This record is archived. Restore it before editing.'); end if;
  v_full := public.has_choir_perm(p_choir, 'members.edit');
  v_sensitive := v_full and public.has_choir_perm(p_choir, 'members.view_sensitive');
  n := m;
  n.phone := public._txt(p, 'phone', m.phone, 40);
  n.voice_part := public._txt(p, 'voice_part', m.voice_part, 40);
  perform public._check_phone(n.phone, 'phone number');
  if v_full then
    n.full_name := public._txt(p, 'full_name', m.full_name, 120);
    n.email := lower(public._txt(p, 'email', m.email, 150));
    n.gender := public._txt(p, 'gender', m.gender, 20);
    n.joined_on := public._date(p, 'joined_on', m.joined_on, 'Date joined');
    if char_length(n.full_name) < 2 then perform public._invalid('Please enter the member''s full name.'); end if;
    if n.gender not in ('male', 'female', 'unspecified') then perform public._invalid('Unknown gender value.'); end if;
    perform public._check_email(n.email);
    if n.email <> '' and n.email <> m.email and exists (select 1 from public.memberships x where x.choir_id = p_choir and x.id <> m.id and not x.archived and lower(x.email) = n.email) then
      perform public._invalid('Another member of this choir already has this email.');
    end if;
    v_num := upper(public._txt(p, 'member_number', m.member_number, 30));
    if v_num <> m.member_number then
      if v_num = '' then perform public._invalid('A member number can be changed but not removed.'); end if;
      if exists (select 1 from public.memberships x where x.choir_id = p_choir and x.id <> m.id and x.member_number = v_num) then
        perform public._invalid('Another member of this choir already has this number.');
      end if;
      n.member_number := v_num;
    end if;
    if m.user_id is null and n.email <> m.email then n.user_id := public._account_for(p_choir, n.email); end if;
  elsif p ?| array['full_name', 'email', 'gender', 'joined_on', 'member_number'] then
    perform public._deny('Your role lets you change contact details only.');
  end if;

  if n.full_name is distinct from m.full_name then v_changed := v_changed || 'full_name'; end if;
  if n.email is distinct from m.email then v_changed := v_changed || 'email'; end if;
  if n.phone is distinct from m.phone then v_changed := v_changed || 'phone'; end if;
  if n.gender is distinct from m.gender then v_changed := v_changed || 'gender'; end if;
  if n.voice_part is distinct from m.voice_part then v_changed := v_changed || 'voice_part'; end if;
  if n.joined_on is distinct from m.joined_on then v_changed := v_changed || 'joined_on'; end if;
  if n.member_number is distinct from m.member_number then v_changed := v_changed || 'member_number'; end if;

  update public.memberships set full_name = n.full_name, name_key = public._name_key(n.full_name), email = n.email, phone = n.phone,
    phone_key = public._phone_key(n.phone), gender = n.gender, voice_part = n.voice_part, joined_on = n.joined_on,
    member_number = n.member_number, user_id = n.user_id, updated_by = v_uid
  where id = m.id;
  if n.member_number is distinct from m.member_number then
    perform public._member_history(m, 'number', m.member_number, n.member_number, public._txt(p, 'reason', '', 500));
  end if;

  if v_sensitive and p ?| array['date_of_birth', 'address', 'occupation', 'emergency_contact_name', 'emergency_contact_phone', 'notes'] then
    select * into pr from public.member_private where membership_id = m.id;
    perform public._check_phone(p ->> 'emergency_contact_phone', 'emergency contact phone');
    insert into public.member_private (membership_id, choir_id, date_of_birth, address, occupation, emergency_contact_name, emergency_contact_phone)
    values (m.id, p_choir, public._date(p, 'date_of_birth', pr.date_of_birth, 'Date of birth'), public._txt(p, 'address', coalesce(pr.address, ''), 500),
            public._txt(p, 'occupation', coalesce(pr.occupation, ''), 120), public._txt(p, 'emergency_contact_name', coalesce(pr.emergency_contact_name, ''), 120),
            public._txt(p, 'emergency_contact_phone', coalesce(pr.emergency_contact_phone, ''), 40))
    on conflict (membership_id) do update set date_of_birth = excluded.date_of_birth, address = excluded.address, occupation = excluded.occupation,
      emergency_contact_name = excluded.emergency_contact_name, emergency_contact_phone = excluded.emergency_contact_phone;
    if p ? 'notes' then
      insert into public.member_notes (membership_id, choir_id, notes) values (m.id, p_choir, public._txt(p, 'notes', '', 2000))
      on conflict (membership_id) do update set notes = excluded.notes;
    end if;
    v_changed := v_changed || 'sensitive details';
  end if;

  if cardinality(v_changed) > 0 then
    -- Sensitive values are named but never copied into the audit log.
    perform public._audit('member.update', 'members', m.organisation_id, p_choir, 'membership', m.id::text, n.full_name,
      'Changed: ' || array_to_string(v_changed, ', '));
  end if;
  return jsonb_build_object('changed', cardinality(v_changed) > 0);
end $$;

create function public.member_set_status(p_choir uuid, p_id uuid, p_status text, p_effective date, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.memberships;
  v_eff date := coalesce(p_effective, current_date);
  v_reason text := btrim(coalesce(p_reason, ''));
  v_num text;
begin
  if not public.has_choir_perm(p_choir, 'members.edit') then perform public._deny(); end if;
  select * into m from public.memberships where id = p_id and choir_id = p_choir;
  if m.id is null then perform public._invalid('Member not found.'); end if;
  if m.archived then perform public._invalid('This record is archived. Restore it first.'); end if;
  if p_status not in ('applicant', 'pending', 'active', 'inactive', 'on_leave', 'alumni', 'exited') then perform public._invalid('Choose a status.'); end if;
  if p_status = m.status then perform public._invalid('The member already has this status.'); end if;
  if v_eff > current_date then perform public._invalid('The effective date cannot be in the future.'); end if;
  if p_status in ('exited', 'alumni', 'inactive') and v_reason = '' then perform public._invalid('Give a reason for this change.'); end if;
  v_num := m.member_number;
  if p_status in ('active', 'inactive', 'on_leave', 'alumni', 'exited') and m.member_number = '' then v_num := public._next_member_number(p_choir); end if;
  update public.memberships set status = p_status, member_number = v_num, updated_by = v_uid,
    left_on = case when p_status in ('exited', 'alumni') then v_eff else null end,
    joined_on = case when p_status = 'active' and m.joined_on is null then v_eff else m.joined_on end
  where id = m.id;
  perform public._member_history(m, 'status', m.status, p_status, v_reason, v_eff);
  if v_num <> m.member_number then perform public._member_history(m, 'number', '', v_num, 'Issued on admission.', v_eff); end if;
  perform public._audit('member.status', 'members', m.organisation_id, p_choir, 'membership', m.id::text, m.full_name,
    format('%s -> %s', m.status, p_status), v_reason);
  return jsonb_build_object('member_number', v_num);
end $$;

create function public.member_set_section(p_choir uuid, p_id uuid, p_section uuid, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.memberships;
  v_from text; v_to text;
begin
  if not public.has_choir_perm(p_choir, 'members.edit') then perform public._deny(); end if;
  select * into m from public.memberships where id = p_id and choir_id = p_choir;
  if m.id is null then perform public._invalid('Member not found.'); end if;
  if m.archived then perform public._invalid('This record is archived. Restore it first.'); end if;
  perform public._choir_section(p_choir, p_section::text);
  if p_section is not distinct from m.section_id then perform public._invalid('The member is already in that section.'); end if;
  select coalesce((select name from public.sections where id = m.section_id), 'No section'),
         coalesce((select name from public.sections where id = p_section), 'No section') into v_from, v_to;
  update public.memberships set section_id = p_section, updated_by = v_uid where id = m.id;
  perform public._member_history(m, 'section', v_from, v_to, p_reason);
  perform public._audit('member.section', 'members', m.organisation_id, p_choir, 'membership', m.id::text, m.full_name,
    format('%s -> %s', v_from, v_to), coalesce(p_reason, ''));
end $$;

create function public.member_archive(p_choir uuid, p_id uuid, p_archived boolean, p_reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.memberships;
  v_reason text := btrim(coalesce(p_reason, ''));
begin
  if not public.has_choir_perm(p_choir, 'members.archive') then perform public._deny(); end if;
  select * into m from public.memberships where id = p_id and choir_id = p_choir;
  if m.id is null then perform public._invalid('Member not found.'); end if;
  if p_archived and v_reason = '' then perform public._invalid('Give a reason for archiving this record.'); end if;
  if m.archived = p_archived then return; end if;
  if not p_archived and m.email <> '' and exists (select 1 from public.memberships x where x.choir_id = p_choir and x.id <> m.id and not x.archived and lower(x.email) = lower(m.email)) then
    perform public._invalid('Another member record now uses this email. Change one of them before restoring.');
  end if;
  update public.memberships set archived = p_archived, archived_reason = case when p_archived then left(v_reason, 500) else '' end, updated_by = v_uid where id = m.id;
  perform public._member_history(m, case when p_archived then 'archived' else 'restored' end, '', '', v_reason);
  perform public._audit(case when p_archived then 'member.archive' else 'member.restore' end, 'members', m.organisation_id, p_choir,
    'membership', m.id::text, m.full_name, case when p_archived then 'Archived member record' else 'Restored member record' end, v_reason);
end $$;

/**
 * The register for export. Every export is audited, and so is a refused one: a refusal
 * returns {denied:true} instead of raising, so the audit entry is not rolled back.
 */
create function public.member_export(p_choir uuid, p_status text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  v_sensitive boolean;
  v_rows jsonb;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null then perform public._deny(); end if;
  if not public.has_choir_perm(p_choir, 'members.export') then
    perform public._audit('member.export', 'members', c.organisation_id, p_choir, 'membership', '', '', 'Export refused: no permission', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  v_sensitive := public.has_choir_perm(p_choir, 'members.view_sensitive');
  select coalesce(jsonb_agg(jsonb_build_object(
      'member_number', m.member_number, 'full_name', m.full_name, 'status', m.status, 'section', coalesce(s.name, ''),
      'email', m.email, 'phone', m.phone, 'gender', m.gender, 'voice_part', m.voice_part, 'joined_on', m.joined_on, 'left_on', m.left_on)
      || case when v_sensitive then jsonb_build_object('date_of_birth', pr.date_of_birth, 'address', coalesce(pr.address, ''), 'occupation', coalesce(pr.occupation, ''),
           'emergency_contact_name', coalesce(pr.emergency_contact_name, ''), 'emergency_contact_phone', coalesce(pr.emergency_contact_phone, '')) else '{}'::jsonb end
      order by m.full_name), '[]')
  into v_rows
  from public.memberships m
  left join public.sections s on s.id = m.section_id
  left join public.member_private pr on pr.membership_id = m.id
  where m.choir_id = p_choir and not m.archived and (p_status is null or p_status = '' or m.status = p_status);
  perform public._audit('member.export', 'members', c.organisation_id, p_choir, 'membership', '', '',
    format('Exported %s member records%s', jsonb_array_length(v_rows), case when v_sensitive then ', including sensitive details' else '' end), '',
    jsonb_build_object('count', jsonb_array_length(v_rows), 'status', coalesce(nullif(p_status, ''), 'all'), 'sensitive', v_sensitive));
  return jsonb_build_object('choir', c.name, 'sensitive', v_sensitive, 'rows', v_rows);
end $$;

/**
 * Bulk import (dry run or save). Rows arrive already mapped to fields by the browser and are
 * all checked again here. Likely duplicates are saved only when listed in p_confirm (row
 * numbers). At most 500 rows.
 */
create function public.member_import(p_choir uuid, p_rows jsonb, p_dry_run boolean, p_confirm int[] default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  r jsonb;
  i int := 0;
  v_report jsonb := '[]';
  v_errors text[];
  v_status text; v_section uuid; v_num text; v_email text; v_phone text; v_name text; v_gender text; v_joined date; v_dob date;
  v_dups jsonb;
  v_seen_emails text[] := '{}'; v_seen_nums text[] := '{}';
  v_saved int := 0; v_skipped int := 0;
  m public.memberships;
  v_sensitive boolean;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'members.import') or not public.has_choir_perm(p_choir, 'members.create') then perform public._deny(); end if;
  if jsonb_typeof(p_rows) <> 'array' then perform public._invalid('No rows to import.'); end if;
  if jsonb_array_length(p_rows) > 500 then perform public._invalid('At most 500 rows can be imported at a time.'); end if;
  v_sensitive := public.has_choir_perm(p_choir, 'members.view_sensitive');

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
    v_errors := '{}';
    v_name := btrim(coalesce(r ->> 'full_name', ''));
    v_email := lower(btrim(coalesce(r ->> 'email', '')));
    v_phone := btrim(coalesce(r ->> 'phone', ''));
    v_status := coalesce(nullif(lower(btrim(coalesce(r ->> 'status', ''))), ''), 'active');
    v_gender := coalesce(nullif(lower(btrim(coalesce(r ->> 'gender', ''))), ''), 'unspecified');
    v_num := upper(btrim(coalesce(r ->> 'member_number', '')));
    v_section := null; v_joined := null; v_dob := null;
    if char_length(v_name) < 2 or char_length(v_name) > 120 then v_errors := v_errors || 'Full name is missing or too long'; end if;
    if v_email <> '' and (v_email ~ '[[:space:]]' or v_email !~ '^[^@]+@[^@]+[.][^@]+') then v_errors := v_errors || 'Email is not valid'; end if;
    if v_phone <> '' and (char_length(v_phone) < 9 or char_length(v_phone) > 40 or v_phone ~ '[^-+0-9 ()]') then v_errors := v_errors || 'Phone number is not valid'; end if;
    if v_status not in ('applicant', 'pending', 'active', 'inactive', 'on_leave', 'alumni', 'exited') then v_errors := v_errors || 'Unknown status'; end if;
    if v_gender not in ('male', 'female', 'unspecified') then v_errors := v_errors || 'Unknown gender'; end if;
    if coalesce(r ->> 'section', '') <> '' then
      select id into v_section from public.sections where choir_id = p_choir and lower(name) = lower(btrim(r ->> 'section'));
      if v_section is null then v_errors := v_errors || ('No section called ' || (r ->> 'section')); end if;
    end if;
    begin
      v_joined := nullif(r ->> 'joined_on', '')::date;
      if v_joined > current_date then v_errors := v_errors || 'Date joined is in the future'; end if;
    exception when others then v_errors := v_errors || 'Date joined is not a date';
    end;
    begin
      v_dob := nullif(r ->> 'date_of_birth', '')::date;
      if v_dob > current_date then v_errors := v_errors || 'Date of birth is in the future'; end if;
    exception when others then v_errors := v_errors || 'Date of birth is not a date';
    end;
    if v_email <> '' and (v_email = any (v_seen_emails) or exists (select 1 from public.memberships x where x.choir_id = p_choir and not x.archived and lower(x.email) = v_email)) then
      v_errors := v_errors || 'Email already used by another member';
    end if;
    if v_num <> '' and (v_num = any (v_seen_nums) or exists (select 1 from public.memberships x where x.choir_id = p_choir and x.member_number = v_num)) then
      v_errors := v_errors || 'Member number already used';
    end if;
    if char_length(coalesce(r ->> 'address', '')) > 500 or char_length(coalesce(r ->> 'occupation', '')) > 120 or char_length(coalesce(r ->> 'voice_part', '')) > 40 then
      v_errors := v_errors || 'A field is too long';
    end if;
    v_dups := case when cardinality(v_errors) = 0 then public._member_duplicates(p_choir, v_name, v_phone, v_email) else '[]'::jsonb end;

    if cardinality(v_errors) > 0 then
      v_skipped := v_skipped + 1;
      v_report := v_report || jsonb_build_object('row', i, 'name', v_name, 'result', 'error', 'errors', to_jsonb(v_errors));
    elsif jsonb_array_length(v_dups) > 0 and not (i = any (coalesce(p_confirm, '{}'))) then
      v_skipped := v_skipped + 1;
      v_report := v_report || jsonb_build_object('row', i, 'name', v_name, 'result', 'duplicate', 'duplicates', v_dups);
    else
      if v_email <> '' then v_seen_emails := v_seen_emails || v_email; end if;
      if v_num <> '' then v_seen_nums := v_seen_nums || v_num; end if;
      if not p_dry_run then
        if v_num = '' and v_status in ('active', 'inactive', 'on_leave', 'alumni', 'exited') then v_num := public._next_member_number(p_choir); end if;
        insert into public.memberships (choir_id, organisation_id, user_id, member_number, status, section_id, full_name, name_key, email, phone, phone_key,
          gender, voice_part, joined_on, left_on, created_by, updated_by)
        values (p_choir, c.organisation_id, public._account_for(p_choir, v_email), v_num, v_status, v_section, v_name, public._name_key(v_name), v_email, v_phone,
          public._phone_key(v_phone), v_gender, left(coalesce(r ->> 'voice_part', ''), 40), v_joined,
          case when v_status in ('alumni', 'exited') then current_date end, v_uid, v_uid)
        returning * into m;
        if v_sensitive and (v_dob is not null or coalesce(r ->> 'address', '') <> '' or coalesce(r ->> 'occupation', '') <> ''
                            or coalesce(r ->> 'emergency_contact_name', '') <> '' or coalesce(r ->> 'emergency_contact_phone', '') <> '') then
          insert into public.member_private (membership_id, choir_id, date_of_birth, address, occupation, emergency_contact_name, emergency_contact_phone)
          values (m.id, p_choir, v_dob, left(coalesce(r ->> 'address', ''), 500), left(coalesce(r ->> 'occupation', ''), 120),
                  left(coalesce(r ->> 'emergency_contact_name', ''), 120), left(coalesce(r ->> 'emergency_contact_phone', ''), 40));
        end if;
        perform public._member_history(m, 'created', '', v_status, 'Imported from a spreadsheet.', coalesce(v_joined, current_date));
      end if;
      v_saved := v_saved + 1;
      v_report := v_report || jsonb_build_object('row', i, 'name', v_name, 'result', case when p_dry_run then 'ok' else 'saved' end,
        'member_number', case when p_dry_run then '' else v_num end, 'duplicates', v_dups);
    end if;
  end loop;

  if not p_dry_run then
    perform public._audit('member.import', 'members', c.organisation_id, p_choir, 'membership', '', '',
      format('Imported %s members (%s rows left out)', v_saved, v_skipped), '', jsonb_build_object('saved', v_saved, 'skipped', v_skipped));
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'ok', v_saved, 'left_out', v_skipped, 'rows', v_report);
end $$;

-- ---------------------------------------------------------------------------------------
-- The member themselves
-- ---------------------------------------------------------------------------------------

/** A member keeps their own phone and private details up to date; nothing else. */
create function public.member_update_mine(p_choir uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_mid uuid := public.my_membership(p_choir);
  m public.memberships;
  pr public.member_private;
  v_phone text;
begin
  if v_mid is null then perform public._deny('You are not a member of this choir.'); end if;
  select * into m from public.memberships where id = v_mid;
  select * into pr from public.member_private where membership_id = v_mid;
  v_phone := public._txt(p, 'phone', m.phone, 40);
  if v_phone = '' then perform public._invalid('Please give a phone number.'); end if;
  perform public._check_phone(v_phone, 'phone number');
  perform public._check_phone(p ->> 'emergency_contact_phone', 'emergency contact phone');
  update public.memberships set phone = v_phone, phone_key = public._phone_key(v_phone), updated_by = v_uid where id = v_mid;
  insert into public.member_private (membership_id, choir_id, date_of_birth, address, occupation, emergency_contact_name, emergency_contact_phone)
  values (v_mid, p_choir, public._date(p, 'date_of_birth', pr.date_of_birth, 'Date of birth'), public._txt(p, 'address', coalesce(pr.address, ''), 500),
          public._txt(p, 'occupation', coalesce(pr.occupation, ''), 120), public._txt(p, 'emergency_contact_name', coalesce(pr.emergency_contact_name, ''), 120),
          public._txt(p, 'emergency_contact_phone', coalesce(pr.emergency_contact_phone, ''), 40))
  on conflict (membership_id) do update set date_of_birth = excluded.date_of_birth, address = excluded.address, occupation = excluded.occupation,
    emergency_contact_name = excluded.emergency_contact_name, emergency_contact_phone = excluded.emergency_contact_phone;
  perform public._audit('member.self_update', 'members', m.organisation_id, p_choir, 'membership', v_mid::text, m.full_name, 'Member updated own details');
end $$;

-- ---------------------------------------------------------------------------------------
-- Applications to join
-- ---------------------------------------------------------------------------------------

/** Choirs a signed-in person can apply to: active, listed, in an active organisation. */
create function public.join_choirs() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description, 'organisation_name', o.name,
      'accepting_applications', c.accepting_applications,
      'is_member', exists (select 1 from public.memberships m where m.choir_id = c.id and m.user_id = v_uid and not m.archived and m.status not in ('exited', 'alumni')),
      'application_status', (select a.status from public.membership_applications a where a.choir_id = c.id and a.user_id = v_uid order by a.created_at desc limit 1))
      order by o.name, c.name)
    from public.choirs c join public.organisations o on o.id = c.organisation_id
    where c.status = 'active' and o.status = 'active' and c.public_listed), '[]');
end $$;

create function public._open_choir(p_choir uuid) returns public.choirs
language plpgsql stable security definer set search_path = '' as $$
declare
  c public.choirs;
begin
  select ch.* into c from public.choirs ch join public.organisations o on o.id = ch.organisation_id
  where ch.id = p_choir and ch.status = 'active' and o.status = 'active' and ch.public_listed;
  if c.id is null then raise exception 'Choir not found.' using errcode = '22023'; end if;
  return c;
end $$;

/** What the application form needs: the choir, its sections, and where the person stands. */
create function public.join_options(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs := public._open_choir(p_choir);
  pr public.profiles;
begin
  select * into pr from public.profiles where id = v_uid;
  return jsonb_build_object(
    'choir', jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description, 'accepting_applications', c.accepting_applications,
      'application_note', c.application_note, 'organisation_name', (select name from public.organisations where id = c.organisation_id)),
    'sections', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.sort_order) from public.sections s where s.choir_id = c.id and s.active), '[]'),
    'already_member', exists (select 1 from public.memberships m where m.choir_id = c.id and m.user_id = v_uid and not m.archived and m.status not in ('exited', 'alumni')),
    'open_application', (select to_jsonb(a) from public.membership_applications a where a.choir_id = c.id and a.user_id = v_uid and a.status in ('submitted', 'changes_requested') limit 1),
    'privacy_notice', (select value from public.settings where key = 'privacy_notice'),
    'defaults', jsonb_build_object('full_name', pr.full_name, 'phone', pr.phone, 'email', pr.email));
end $$;

create function public._application_fields(p_choir uuid, p jsonb, out o_name text, out o_phone text, out o_gender text, out o_dob date,
  out o_section uuid, out o_experience text, out o_message text)
language plpgsql stable security definer set search_path = '' as $$
begin
  o_name := public._txt(p, 'full_name', '', 120);
  o_phone := public._txt(p, 'phone', '', 40);
  o_gender := coalesce(nullif(public._txt(p, 'gender', '', 20), ''), 'unspecified');
  o_dob := public._date(p, 'date_of_birth', null, 'Date of birth');
  o_section := public._choir_section(p_choir, p ->> 'preferred_section_id');
  o_experience := public._txt(p, 'experience', '', 2000);
  o_message := public._txt(p, 'message', '', 2000);
  if char_length(o_name) < 2 then raise exception 'Please enter your full name.' using errcode = '22023'; end if;
  if o_phone = '' then raise exception 'Please give a phone number.' using errcode = '22023'; end if;
  perform public._check_phone(o_phone, 'phone number');
  if o_gender not in ('male', 'female', 'unspecified') then raise exception 'Unknown gender value.' using errcode = '22023'; end if;
  if coalesce((p ->> 'consent')::boolean, false) is not true then
    raise exception 'Please confirm that the choir may keep these details.' using errcode = '22023';
  end if;
end $$;

create function public.application_submit(p_choir uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs := public._open_choir(p_choir);
  f record;
  v_id uuid;
  v_email text;
begin
  if not c.accepting_applications then perform public._invalid('This choir is not taking applications at the moment.'); end if;
  if exists (select 1 from public.memberships m where m.choir_id = c.id and m.user_id = v_uid and not m.archived and m.status not in ('exited', 'alumni')) then
    perform public._invalid('You are already on this choir''s member register.');
  end if;
  if exists (select 1 from public.membership_applications a where a.choir_id = c.id and a.user_id = v_uid and a.status in ('submitted', 'changes_requested')) then
    perform public._invalid('You already have an application with this choir.');
  end if;
  select * into f from public._application_fields(c.id, p);
  select email into v_email from public.profiles where id = v_uid;
  insert into public.membership_applications (choir_id, organisation_id, user_id, full_name, name_key, email, phone, phone_key, gender, date_of_birth,
    preferred_section_id, experience, message, consent)
  values (c.id, c.organisation_id, v_uid, f.o_name, public._name_key(f.o_name), v_email, f.o_phone, public._phone_key(f.o_phone), f.o_gender, f.o_dob,
    f.o_section, f.o_experience, f.o_message, true)
  returning id into v_id;
  update public.profiles set full_name = case when full_name = '' then f.o_name else full_name end,
    phone = case when phone = '' then f.o_phone else phone end where id = v_uid;
  perform public._audit('application.submit', 'applications', c.organisation_id, c.id, 'application', v_id::text, f.o_name, 'Membership application submitted');
  return v_id;
end $$;

create function public.application_resubmit(p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.membership_applications;
  f record;
begin
  select * into a from public.membership_applications where id = p_id and user_id = v_uid;
  if a.id is null then perform public._invalid('Application not found.'); end if;
  if a.status <> 'changes_requested' then perform public._invalid('This application can''t be edited now.'); end if;
  perform public._open_choir(a.choir_id);
  select * into f from public._application_fields(a.choir_id, p);
  update public.membership_applications set full_name = f.o_name, name_key = public._name_key(f.o_name), phone = f.o_phone, phone_key = public._phone_key(f.o_phone),
    gender = f.o_gender, date_of_birth = f.o_dob, preferred_section_id = f.o_section, experience = f.o_experience, message = f.o_message,
    status = 'submitted', submitted_at = now()
  where id = a.id;
  perform public._audit('application.resubmit', 'applications', a.organisation_id, a.choir_id, 'application', a.id::text, f.o_name, 'Application sent back for review');
end $$;

create function public.application_withdraw(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.membership_applications;
begin
  select * into a from public.membership_applications where id = p_id and user_id = v_uid;
  if a.id is null then perform public._invalid('Application not found.'); end if;
  if a.status not in ('submitted', 'changes_requested') then perform public._invalid('This application has already been decided.'); end if;
  update public.membership_applications set status = 'withdrawn' where id = a.id;
  perform public._audit('application.withdraw', 'applications', a.organisation_id, a.choir_id, 'application', a.id::text, a.full_name, 'Application withdrawn by the applicant');
end $$;

/** Likely duplicates of an application on the choir's register (reviewers only). */
create function public.application_duplicates(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.membership_applications;
begin
  if not public.has_choir_perm(p_choir, 'members.approve') then perform public._deny(); end if;
  select * into a from public.membership_applications where id = p_id and choir_id = p_choir;
  if a.id is null then perform public._invalid('Application not found.'); end if;
  return public._member_duplicates(p_choir, a.full_name, a.phone, a.email);
end $$;

/**
 * approve | reject | request_changes. Approval creates the membership (or links an existing
 * record) and issues a member number. Nobody decides their own application.
 */
create function public.application_decide(p_choir uuid, p_id uuid, p_decision text, p_note text, p_section uuid default null,
  p_link_membership uuid default null, p_confirm_duplicate boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.membership_applications;
  m public.memberships;
  v_note text := left(btrim(coalesce(p_note, '')), 1000);
  v_name text;
  v_dups jsonb;
  v_section uuid;
  v_status text;
begin
  if not public.has_choir_perm(p_choir, 'members.approve') then perform public._deny(); end if;
  select * into a from public.membership_applications where id = p_id and choir_id = p_choir for update;
  if a.id is null then perform public._invalid('Application not found.'); end if;
  if a.status <> 'submitted' then perform public._invalid('This application is not waiting for a decision.'); end if;
  if a.user_id = v_uid then perform public._deny('You cannot decide your own application.'); end if;
  if p_decision not in ('approve', 'reject', 'request_changes') then perform public._invalid('Choose a decision.'); end if;
  if p_decision <> 'approve' and v_note = '' then perform public._invalid('Tell the applicant why.'); end if;
  select coalesce(nullif(full_name, ''), email) into v_name from public.profiles where id = v_uid;

  if p_decision <> 'approve' then
    v_status := case when p_decision = 'reject' then 'rejected' else 'changes_requested' end;
    update public.membership_applications set status = v_status, review_note = v_note, reviewed_by = v_uid, reviewed_by_name = v_name, reviewed_at = now() where id = a.id;
    perform public._audit('application.' || p_decision, 'applications', a.organisation_id, p_choir, 'application', a.id::text, a.full_name,
      case when p_decision = 'reject' then 'Application rejected' else 'Changes requested' end, v_note);
    return jsonb_build_object('status', v_status);
  end if;

  v_section := public._choir_section(p_choir, coalesce(p_section, a.preferred_section_id)::text);
  if p_link_membership is not null then
    -- Already on the register (added earlier by an officer): attach, don't duplicate.
    select * into m from public.memberships where id = p_link_membership and choir_id = p_choir;
    if m.id is null then perform public._invalid('Member not found.'); end if;
    if m.archived then perform public._invalid('That member record is archived.'); end if;
    if m.user_id is not null and m.user_id <> a.user_id then perform public._invalid('That member record already belongs to another login.'); end if;
    update public.memberships set user_id = a.user_id, email = case when email = '' then a.email else email end,
      status = case when status in ('applicant', 'pending') then 'active' else status end,
      member_number = case when member_number = '' then public._next_member_number(p_choir) else member_number end, updated_by = v_uid
    where id = m.id;
    perform public._member_history(m, 'linked', '', a.email, 'Linked on approving an online application.');
    if m.status in ('applicant', 'pending') then perform public._member_history(m, 'status', m.status, 'active', 'Application approved.'); end if;
    select * into m from public.memberships where id = m.id;
  else
    if exists (select 1 from public.memberships x where x.choir_id = p_choir and x.user_id = a.user_id and not x.archived and x.status not in ('exited', 'alumni')) then
      perform public._invalid('This person is already on the member register.');
    end if;
    v_dups := public._member_duplicates(p_choir, a.full_name, a.phone, a.email);
    if jsonb_array_length(v_dups) > 0 and not p_confirm_duplicate then
      return jsonb_build_object('status', 'submitted', 'duplicates', v_dups);
    end if;
    -- An exited member's old record keeps their email; the new record takes over the login.
    insert into public.memberships (choir_id, organisation_id, user_id, member_number, status, section_id, full_name, name_key, email, phone, phone_key,
      gender, joined_on, created_by, updated_by)
    values (p_choir, a.organisation_id, a.user_id, public._next_member_number(p_choir), 'active', v_section, a.full_name, a.name_key,
      case when exists (select 1 from public.memberships x where x.choir_id = p_choir and not x.archived and lower(x.email) = lower(a.email)) then '' else a.email end,
      a.phone, a.phone_key, a.gender, current_date, v_uid, v_uid)
    returning * into m;
    if a.date_of_birth is not null then
      insert into public.member_private (membership_id, choir_id, date_of_birth) values (m.id, p_choir, a.date_of_birth);
    end if;
    perform public._member_history(m, 'created', '', 'active', 'Online application approved.');
  end if;

  update public.membership_applications set status = 'approved', review_note = v_note, reviewed_by = v_uid, reviewed_by_name = v_name,
    reviewed_at = now(), membership_id = m.id where id = a.id;
  perform public._audit('application.approve', 'applications', a.organisation_id, p_choir, 'application', a.id::text, a.full_name,
    format('Approved; member number %s', m.member_number), v_note, jsonb_build_object('membership_id', m.id));
  return jsonb_build_object('status', 'approved', 'membership_id', m.id, 'member_number', m.member_number);
end $$;

-- ---------------------------------------------------------------------------------------
-- Session: choirs where the person is a member also appear, labelled "Member".
-- ---------------------------------------------------------------------------------------

create or replace function public.session_me() returns jsonb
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
        'membership_id', public.my_membership(c.id),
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

-- ---------------------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------------------

revoke execute on function public._name_key(text), public._phone_key(text), public._check_phone(text, text), public._check_email(text),
  public._date(jsonb, text, date, text, boolean), public._next_member_number(uuid),
  public._member_history(public.memberships, text, text, text, text, date), public._member_duplicates(uuid, text, text, text, uuid),
  public._choir_section(uuid, text), public._account_for(uuid, text), public._open_choir(uuid), public._application_fields(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.my_membership(uuid), public.can_view_member(uuid, uuid),
  public.member_create(uuid, jsonb, boolean), public.member_update(uuid, uuid, jsonb), public.member_set_status(uuid, uuid, text, date, text),
  public.member_set_section(uuid, uuid, uuid, text), public.member_archive(uuid, uuid, boolean, text), public.member_export(uuid, text),
  public.member_import(uuid, jsonb, boolean, int[]), public.member_update_mine(uuid, jsonb),
  public.join_choirs(), public.join_options(uuid), public.application_submit(uuid, jsonb), public.application_resubmit(uuid, jsonb),
  public.application_withdraw(uuid), public.application_duplicates(uuid, uuid),
  public.application_decide(uuid, uuid, text, text, uuid, uuid, boolean)
  to authenticated;
revoke execute on function public.my_membership(uuid), public.can_view_member(uuid, uuid) from public, anon;

-- CHOIR360 Phase 6c: asset register and training.
--
-- Assets: codes AST-0001 (or the choir's own), issue to a member and receive back (with
-- condition), maintenance log (optionally raising a DRAFT finance expense when the person also
-- holds finance.record), retire / lost / restore. Members see what is issued to them.
-- Training: courses (optionally for some sections), sessions (choir local time), attendance
-- marks after the session, completions. Members see active courses and their own records.

create table public.assets (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  asset_code text not null check (char_length(asset_code) between 1 and 30),
  name text not null check (char_length(name) between 2 and 150),
  category text not null,
  serial_number text not null default '' check (char_length(serial_number) <= 100),
  condition text not null default 'good' check (condition in ('new', 'good', 'fair', 'poor', 'damaged')),
  acquired_on date,
  value_minor bigint not null default 0 check (value_minor >= 0),
  currency text not null,
  location text not null default '' check (char_length(location) <= 150),
  notes text not null default '' check (char_length(notes) <= 1000),
  status text not null default 'available' check (status in ('available', 'assigned', 'maintenance', 'retired', 'lost')),
  status_reason text not null default '' check (char_length(status_reason) <= 500),
  created_by_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index assets_code_key on public.assets (choir_id, asset_code);
create trigger assets_touch before update on public.assets for each row execute function public._touch_updated_at();

create table public.asset_assignments (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid not null references public.assets (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  membership_id uuid references public.memberships (id) on delete set null,
  member_name text not null default '',
  asset_name text not null default '',
  assigned_on date not null default current_date,
  due_on date,
  returned_on date,
  condition_out text not null default '',
  condition_in text not null default '',
  status text not null default 'out' check (status in ('out', 'returned')),
  note text not null default '' check (char_length(note) <= 500),
  assigned_by_name text not null default '',
  returned_by_name text not null default '',
  created_at timestamptz not null default now()
);
create unique index asset_assignments_one_out on public.asset_assignments (asset_id) where status = 'out';

create table public.asset_maintenance (
  id uuid primary key default gen_random_uuid(),
  asset_id uuid not null references public.assets (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  done_on date not null,
  description text not null check (char_length(description) between 3 and 500),
  cost_minor bigint not null default 0 check (cost_minor >= 0),
  finance_transaction_id uuid references public.finance_transactions (id) on delete set null,
  by_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.training_courses (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  title text not null check (char_length(title) between 2 and 150),
  category text not null,
  description text not null default '' check (char_length(description) <= 3000),
  resources text not null default '' check (char_length(resources) <= 5000),
  status text not null default 'draft' check (status in ('draft', 'active', 'archived')),
  target_section_ids uuid[] not null default '{}',
  created_by_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.training_sessions (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.training_courses (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  title text not null default '' check (char_length(title) <= 150),
  starts_at timestamptz not null,
  timezone text not null,
  location text not null default '' check (char_length(location) <= 150),
  facilitator text not null default '' check (char_length(facilitator) <= 120),
  notes text not null default '' check (char_length(notes) <= 1000),
  status text not null default 'scheduled' check (status in ('scheduled', 'held', 'cancelled')),
  created_at timestamptz not null default now()
);

create table public.training_marks (
  session_id uuid not null references public.training_sessions (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  mark text not null check (mark in ('present', 'absent', 'excused')),
  primary key (session_id, membership_id)
);

create table public.training_completions (
  id uuid primary key default gen_random_uuid(),
  course_id uuid not null references public.training_courses (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  member_name text not null default '',
  completed_on date not null,
  recorded_by_name text not null default '',
  created_at timestamptz not null default now(),
  unique (course_id, membership_id)
);

-- ---------------------------------------------------------------------------------------
-- Reads
-- ---------------------------------------------------------------------------------------

alter table public.assets enable row level security;
alter table public.asset_assignments enable row level security;
alter table public.asset_maintenance enable row level security;
alter table public.training_courses enable row level security;
alter table public.training_sessions enable row level security;
alter table public.training_marks enable row level security;
alter table public.training_completions enable row level security;
grant select on public.assets, public.asset_assignments, public.asset_maintenance, public.training_courses, public.training_sessions,
  public.training_marks, public.training_completions to authenticated;

create policy assets_read on public.assets for select to authenticated
  using (public.choir_perms(choir_id) && array['assets.view', 'assets.manage']);
create policy asset_assignments_read on public.asset_assignments for select to authenticated
  using (public.choir_perms(choir_id) && array['assets.view', 'assets.manage'] or membership_id = public.my_membership(choir_id));
create policy asset_maintenance_read on public.asset_maintenance for select to authenticated
  using (public.choir_perms(choir_id) && array['assets.view', 'assets.manage']);
create policy training_courses_read on public.training_courses for select to authenticated
  using (public.has_choir_perm(choir_id, 'training.manage') or (status = 'active' and public.can_see_choir(choir_id)));
create policy training_sessions_read on public.training_sessions for select to authenticated
  using (exists (select 1 from public.training_courses c where c.id = course_id));
create policy training_marks_read on public.training_marks for select to authenticated
  using (public.has_choir_perm(choir_id, 'training.manage') or membership_id = public.my_membership(choir_id));
create policy training_completions_read on public.training_completions for select to authenticated
  using (public.has_choir_perm(choir_id, 'training.manage') or membership_id = public.my_membership(choir_id));

create function public._asset_categories() returns text[] language sql immutable set search_path = '' as $$
  select array['Robes and uniforms', 'Instruments', 'Sound equipment', 'Music stands', 'Folders and scores', 'Furniture', 'Other']
$$;
create function public._training_categories() returns text[] language sql immutable set search_path = '' as $$
  select array['Vocal technique', 'Sight-reading', 'Music theory', 'Liturgy', 'Conducting', 'Leadership', 'Other']
$$;

-- ---------------------------------------------------------------------------------------
-- Assets
-- ---------------------------------------------------------------------------------------

create function public.asset_save(p_choir uuid, p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  a public.assets;
  v_code text := upper(btrim(coalesce(p ->> 'asset_code', '')));
  v_name text; v_cat text; v_cond text; v_value bigint;
  n bigint;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'assets.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into a from public.assets where id = p_id and choir_id = p_choir;
    if a.id is null then perform public._invalid('Item not found.'); end if;
  end if;
  v_name := public._txt(p, 'name', coalesce(a.name, ''), 150);
  v_cat := coalesce(nullif(p ->> 'category', ''), a.category, '');
  v_cond := coalesce(nullif(p ->> 'condition', ''), a.condition, 'good');
  v_value := coalesce((p ->> 'value_minor')::bigint, a.value_minor, 0);
  if char_length(v_name) < 2 then perform public._invalid('Give the item a name.'); end if;
  if not (v_cat = any (public._asset_categories())) then perform public._invalid('Choose a category from the list.'); end if;
  if v_cond not in ('new', 'good', 'fair', 'poor', 'damaged') then perform public._invalid('Choose a condition.'); end if;
  if v_value < 0 then perform public._invalid('The value cannot be negative.'); end if;
  if v_code <> '' then
    if char_length(v_code) > 30 or v_code ~ '[^A-Z0-9/_-]' or left(v_code, 1) ~ '[/_-]' then perform public._invalid('Use letters, numbers and dashes only in the code.'); end if;
    if exists (select 1 from public.assets where choir_id = p_choir and asset_code = v_code and id is distinct from p_id) then perform public._invalid('Another item already has this code.'); end if;
  end if;
  if p_id is null then
    if v_code = '' then
      loop
        insert into public.counters (key, value) values ('asset:' || p_choir, 0) on conflict (key) do nothing;
        update public.counters set value = value + 1 where key = 'asset:' || p_choir returning value into n;
        v_code := 'AST-' || lpad(n::text, 4, '0');
        exit when not exists (select 1 from public.assets where choir_id = p_choir and asset_code = v_code);
      end loop;
    end if;
    insert into public.assets (choir_id, asset_code, name, category, serial_number, condition, acquired_on, value_minor, currency, location, notes, created_by_name)
    values (p_choir, v_code, v_name, v_cat, public._txt(p, 'serial_number', '', 100), v_cond, public._date(p, 'acquired_on', null, 'Acquired on'), v_value, c.currency,
            public._txt(p, 'location', '', 150), public._txt(p, 'notes', '', 1000), public._me_name())
    returning * into a;
  else
    update public.assets set asset_code = coalesce(nullif(v_code, ''), asset_code), name = v_name, category = v_cat,
      serial_number = public._txt(p, 'serial_number', a.serial_number, 100), condition = v_cond,
      acquired_on = public._date(p, 'acquired_on', a.acquired_on, 'Acquired on'), value_minor = v_value,
      location = public._txt(p, 'location', a.location, 150), notes = public._txt(p, 'notes', a.notes, 1000)
    where id = a.id returning * into a;
  end if;
  perform public._audit(case when p_id is null then 'asset.create' else 'asset.update' end, 'assets', c.organisation_id, p_choir, 'asset', a.id::text, a.asset_code || ' ' || a.name, '');
  return jsonb_build_object('id', a.id, 'asset_code', a.asset_code);
exception when invalid_text_representation then
  perform public._invalid('Please check the value entered.');
end $$;

create function public.asset_issue(p_choir uuid, p_id uuid, p_membership uuid, p_due date default null, p_note text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.assets;
  m public.memberships;
begin
  if not public.has_choir_perm(p_choir, 'assets.manage') then perform public._deny(); end if;
  select * into a from public.assets where id = p_id and choir_id = p_choir for update;
  if a.id is null then perform public._invalid('Item not found.'); end if;
  if a.status <> 'available' then perform public._invalid(format('This item is %s and can''t be issued.', a.status)); end if;
  select * into m from public.memberships where id = p_membership and choir_id = p_choir and not archived and status in ('active', 'on_leave', 'inactive');
  if m.id is null then perform public._invalid('Choose a current member of this choir.'); end if;
  if p_due is not null and p_due < current_date then perform public._invalid('Choose a due date from today on.'); end if;
  insert into public.asset_assignments (asset_id, choir_id, membership_id, member_name, asset_name, due_on, condition_out, note, assigned_by_name)
  values (a.id, p_choir, m.id, m.full_name, a.asset_code || ' ' || a.name, p_due, a.condition, left(btrim(coalesce(p_note, '')), 500), public._me_name());
  update public.assets set status = 'assigned' where id = a.id;
  perform public._audit('asset.issue', 'assets', (select organisation_id from public.choirs where id = p_choir), p_choir, 'asset', a.id::text, a.asset_code || ' ' || a.name,
    'Issued to ' || m.full_name || coalesce(', due back ' || p_due, ''));
  if m.user_id is not null then
    perform public._notify(array[m.user_id], p_choir, 'items', format('%s (%s) was issued to you', a.name, a.asset_code),
      coalesce('Please return it by ' || to_char(p_due, 'DD Mon YYYY') || '.', ''), format('/app/c/%s/me', p_choir));
  end if;
end $$;

create function public.asset_receive(p_choir uuid, p_id uuid, p_condition text, p_note text default '') returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.assets;
  o public.asset_assignments;
  v_status text;
begin
  if not public.has_choir_perm(p_choir, 'assets.manage') then perform public._deny(); end if;
  select * into a from public.assets where id = p_id and choir_id = p_choir for update;
  if a.id is null then perform public._invalid('Item not found.'); end if;
  select * into o from public.asset_assignments where asset_id = a.id and status = 'out';
  if o.id is null then perform public._invalid('This item is not issued to anyone.'); end if;
  if coalesce(p_condition, '') not in ('new', 'good', 'fair', 'poor', 'damaged') then perform public._invalid('Choose the condition on return.'); end if;
  v_status := case when p_condition = 'damaged' then 'maintenance' else 'available' end;
  update public.asset_assignments set status = 'returned', returned_on = current_date, condition_in = p_condition, returned_by_name = public._me_name(),
    note = left(concat_ws(' · ', nullif(note, ''), nullif(btrim(coalesce(p_note, '')), '')), 500) where id = o.id;
  update public.assets set status = v_status, condition = p_condition where id = a.id;
  perform public._audit('asset.receive', 'assets', (select organisation_id from public.choirs where id = p_choir), p_choir, 'asset', a.id::text, a.asset_code || ' ' || a.name,
    format('Returned by %s, %s', o.member_name, p_condition));
  return v_status;
end $$;

/** Logs maintenance; optionally raises a DRAFT expense (needs finance.record too). */
create function public.asset_maintain(p_choir uuid, p_id uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.assets;
  c public.choirs;
  v_desc text := btrim(coalesce(p ->> 'description', ''));
  v_cost bigint := coalesce((p ->> 'cost_minor')::bigint, 0);
  v_status text;
  v_cond text;
  v_tx uuid;
begin
  if not public.has_choir_perm(p_choir, 'assets.manage') then perform public._deny(); end if;
  select * into c from public.choirs where id = p_choir;
  select * into a from public.assets where id = p_id and choir_id = p_choir for update;
  if a.id is null then perform public._invalid('Item not found.'); end if;
  if a.status in ('retired', 'lost') then perform public._invalid('This item is no longer in use.'); end if;
  if char_length(v_desc) < 3 or char_length(v_desc) > 500 then perform public._invalid('Say what was done (3 to 500 characters).'); end if;
  if v_cost < 0 then perform public._invalid('The cost cannot be negative.'); end if;
  v_status := case p ->> 'status' when 'maintenance' then 'maintenance' when 'available' then 'available' else a.status end;
  if v_status = 'maintenance' and a.status = 'assigned' then perform public._invalid('Receive the item back before sending it for maintenance.'); end if;
  if v_status = 'available' and a.status = 'assigned' then v_status := 'assigned'; end if;
  v_cond := coalesce(nullif(p ->> 'condition', ''), a.condition);
  if v_cond not in ('new', 'good', 'fair', 'poor', 'damaged') then perform public._invalid('Choose a condition.'); end if;
  if coalesce((p ->> 'record_expense')::boolean, false) and v_cost > 0 then
    if not public.has_choir_perm(p_choir, 'finance.record') then
      perform public._deny('Recording the cost as an expense needs permission to record finance entries.');
    end if;
    insert into public.finance_transactions (choir_id, organisation_id, transaction_type, category, amount_minor, currency, transaction_date, description, source, source_ref,
      created_by, created_by_name)
    values (p_choir, c.organisation_id, 'expense', 'Maintenance and repairs', v_cost, c.currency, current_date, left(format('%s (%s %s)', v_desc, a.asset_code, a.name), 1000),
      'asset', a.asset_code, v_uid, public._me_name())
    returning id into v_tx;
  end if;
  insert into public.asset_maintenance (asset_id, choir_id, done_on, description, cost_minor, finance_transaction_id, by_name)
  values (a.id, p_choir, coalesce(public._date(p, 'done_on', null, 'Date'), current_date), v_desc, v_cost, v_tx, public._me_name());
  update public.assets set status = v_status, condition = v_cond where id = a.id;
  perform public._audit('asset.maintenance', 'assets', c.organisation_id, p_choir, 'asset', a.id::text, a.asset_code || ' ' || a.name,
    v_desc || case when v_cost > 0 then ', ' || v_cost else '' end || case when v_tx is not null then ' (draft expense raised)' else '' end);
  return jsonb_build_object('expense_id', v_tx);
exception when invalid_text_representation then
  perform public._invalid('Please check the cost entered.');
end $$;

/** retire | lost | restore */
create function public.asset_set_status(p_choir uuid, p_id uuid, p_action text, p_reason text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.assets;
  o public.asset_assignments;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
begin
  if not public.has_choir_perm(p_choir, 'assets.manage') then perform public._deny(); end if;
  select * into a from public.assets where id = p_id and choir_id = p_choir for update;
  if a.id is null then perform public._invalid('Item not found.'); end if;
  select * into o from public.asset_assignments where asset_id = a.id and status = 'out';
  if p_action in ('retire', 'lost') then
    if v_reason = '' then perform public._invalid('Give a reason.'); end if;
    if a.status in ('retired', 'lost') then perform public._invalid('This item is already out of use.'); end if;
    if p_action = 'retire' and o.id is not null then perform public._invalid('Receive the item back before retiring it.'); end if;
    if o.id is not null then
      update public.asset_assignments set status = 'returned', returned_on = current_date, condition_in = 'lost', returned_by_name = public._me_name(),
        note = left('Reported lost: ' || v_reason, 500) where id = o.id;
    end if;
    update public.assets set status = case when p_action = 'retire' then 'retired' else 'lost' end, status_reason = v_reason where id = a.id;
  elsif p_action = 'restore' then
    if a.status not in ('retired', 'lost') then perform public._invalid('This item is in use.'); end if;
    update public.assets set status = 'available', status_reason = '' where id = a.id;
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('asset.' || p_action, 'assets', (select organisation_id from public.choirs where id = p_choir), p_choir, 'asset', a.id::text, a.asset_code || ' ' || a.name, '', v_reason);
end $$;

-- ---------------------------------------------------------------------------------------
-- Training
-- ---------------------------------------------------------------------------------------

create function public.training_course_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.training_courses;
  v_title text; v_cat text; v_status text;
  v_sections uuid[];
begin
  if not public.has_choir_perm(p_choir, 'training.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into t from public.training_courses where id = p_id and choir_id = p_choir;
    if t.id is null then perform public._invalid('Course not found.'); end if;
  end if;
  v_title := public._txt(p, 'title', coalesce(t.title, ''), 150);
  v_cat := coalesce(nullif(p ->> 'category', ''), t.category, '');
  v_status := coalesce(nullif(p ->> 'status', ''), t.status, 'draft');
  if char_length(v_title) < 2 then perform public._invalid('Give the course a title.'); end if;
  if not (v_cat = any (public._training_categories())) then perform public._invalid('Choose a category from the list.'); end if;
  if v_status not in ('draft', 'active', 'archived') then perform public._invalid('Unknown status.'); end if;
  if p ? 'target_section_ids' then
    select coalesce(array_agg(distinct x::uuid), '{}') into v_sections from jsonb_array_elements_text(p -> 'target_section_ids') x;
    if exists (select 1 from unnest(v_sections) s where not exists (select 1 from public.sections se where se.id = s and se.choir_id = p_choir)) then
      perform public._invalid('Choose sections of this choir.');
    end if;
  else
    v_sections := coalesce(t.target_section_ids, '{}');
  end if;
  if p_id is null then
    insert into public.training_courses (choir_id, title, category, description, resources, status, target_section_ids, created_by_name)
    values (p_choir, v_title, v_cat, public._txt(p, 'description', '', 3000), public._txt(p, 'resources', '', 5000), v_status, v_sections, public._me_name())
    returning * into t;
  else
    update public.training_courses set title = v_title, category = v_cat, description = public._txt(p, 'description', t.description, 3000),
      resources = public._txt(p, 'resources', t.resources, 5000), status = v_status, target_section_ids = v_sections where id = t.id;
  end if;
  perform public._audit(case when p_id is null then 'training.create_course' else 'training.update_course' end, 'training',
    (select organisation_id from public.choirs where id = p_choir), p_choir, 'training_course', t.id::text, v_title, '');
  return t.id;
exception when invalid_text_representation then
  perform public._invalid('Choose sections of this choir.');
end $$;

create function public.training_session_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  x public.training_sessions;
  t public.training_courses;
  c public.choirs;
  v_date date;
  v_at timestamptz;
begin
  if not public.has_choir_perm(p_choir, 'training.manage') then perform public._deny(); end if;
  select * into c from public.choirs where id = p_choir;
  if p_id is not null then
    select * into x from public.training_sessions where id = p_id and choir_id = p_choir;
    if x.id is null then perform public._invalid('Session not found.'); end if;
    if x.status <> 'scheduled' then perform public._invalid('Only a scheduled session can be changed.'); end if;
  end if;
  select * into t from public.training_courses where id::text = coalesce(x.course_id::text, p ->> 'course_id') and choir_id = p_choir;
  if t.id is null then perform public._invalid('Course not found.'); end if;
  if t.status = 'archived' then perform public._invalid('This course is archived.'); end if;
  v_date := public._date(p, 'date', null, 'Date', false);
  if v_date is null then perform public._invalid('Choose the date.'); end if;
  v_at := public._local_ts(v_date, p ->> 'time', c.timezone);
  if p_id is null then
    insert into public.training_sessions (course_id, choir_id, title, starts_at, timezone, location, facilitator, notes)
    values (t.id, p_choir, public._txt(p, 'title', '', 150), v_at, c.timezone, public._txt(p, 'location', '', 150), public._txt(p, 'facilitator', '', 120), public._txt(p, 'notes', '', 1000))
    returning * into x;
    if t.status = 'active' then
      perform public._notify(public._audience(p_choir, t.target_section_ids), p_choir, 'items', 'Training: ' || t.title,
        concat_ws(', ', nullif(x.title, ''), to_char(v_date, 'DD Mon YYYY') || ' at ' || (p ->> 'time'), nullif(x.location, '')), format('/app/c/%s/training', p_choir));
    end if;
  else
    update public.training_sessions set title = public._txt(p, 'title', x.title, 150), starts_at = v_at, timezone = c.timezone,
      location = public._txt(p, 'location', x.location, 150), facilitator = public._txt(p, 'facilitator', x.facilitator, 120), notes = public._txt(p, 'notes', x.notes, 1000)
    where id = x.id;
  end if;
  perform public._audit(case when p_id is null then 'training.schedule' else 'training.update_session' end, 'training', c.organisation_id, p_choir, 'training_session', x.id::text, t.title,
    v_date || ' ' || (p ->> 'time'));
  return x.id;
end $$;

/** attendance (marks [{membership_id, mark}]) after the session | cancel */
create function public.training_session_record(p_choir uuid, p_id uuid, p_action text, p_marks jsonb default '[]') returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  x public.training_sessions;
  m jsonb;
begin
  if not public.has_choir_perm(p_choir, 'training.manage') then perform public._deny(); end if;
  select * into x from public.training_sessions where id = p_id and choir_id = p_choir for update;
  if x.id is null then perform public._invalid('Session not found.'); end if;
  if p_action = 'cancel' then
    if x.status = 'held' then perform public._invalid('This session has already been held.'); end if;
    update public.training_sessions set status = 'cancelled' where id = x.id;
    return 'cancelled';
  elsif p_action <> 'attendance' then
    perform public._invalid('Unknown action.');
  end if;
  if x.status = 'cancelled' then perform public._invalid('This session was cancelled.'); end if;
  if x.starts_at > now() then perform public._invalid('This session has not taken place yet.'); end if;
  for m in select * from jsonb_array_elements(coalesce(p_marks, '[]')) loop
    if not exists (select 1 from public.memberships where id::text = m ->> 'membership_id' and choir_id = p_choir and not archived) then
      perform public._invalid('Someone marked is not a member of this choir.');
    end if;
    if coalesce(m ->> 'mark', '') not in ('present', 'absent', 'excused') then perform public._invalid('Choose present, absent or excused.'); end if;
    insert into public.training_marks (session_id, membership_id, choir_id, mark) values (x.id, (m ->> 'membership_id')::uuid, p_choir, m ->> 'mark')
    on conflict (session_id, membership_id) do update set mark = excluded.mark;
  end loop;
  update public.training_sessions set status = 'held' where id = x.id;
  perform public._audit('training.attendance', 'training', (select organisation_id from public.choirs where id = p_choir), p_choir, 'training_session', x.id::text,
    coalesce(nullif(x.title, ''), 'Session'), format('%s present', (select count(*) from public.training_marks where session_id = x.id and mark = 'present')));
  return 'held';
end $$;

/** Records completions for several members (p_remove: one completion id to remove instead). */
create function public.training_complete(p_choir uuid, p_course uuid, p_memberships uuid[], p_on date default null, p_remove uuid default null) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.training_courses;
  d public.training_completions;
  v_on date := coalesce(p_on, current_date);
  v_added int;
  v_users uuid[];
begin
  if not public.has_choir_perm(p_choir, 'training.manage') then perform public._deny(); end if;
  select * into t from public.training_courses where id = p_course and choir_id = p_choir;
  if t.id is null then perform public._invalid('Course not found.'); end if;
  if p_remove is not null then
    delete from public.training_completions where id = p_remove and course_id = t.id returning * into d;
    if d.id is null then perform public._invalid('Completion not found.'); end if;
    perform public._audit('training.remove_completion', 'training', (select organisation_id from public.choirs where id = p_choir), p_choir, 'training_course', t.id::text, t.title, d.member_name);
    return 1;
  end if;
  if v_on > current_date then perform public._invalid('The completion date cannot be in the future.'); end if;
  if coalesce(cardinality(p_memberships), 0) = 0 then perform public._invalid('Choose who completed the course.'); end if;
  if exists (select 1 from unnest(p_memberships) x where not exists (select 1 from public.memberships m where m.id = x and m.choir_id = p_choir and not m.archived)) then
    perform public._invalid('Someone chosen is not a member of this choir.');
  end if;
  with ins as (
    insert into public.training_completions (course_id, choir_id, membership_id, member_name, completed_on, recorded_by_name)
    select t.id, p_choir, m.id, m.full_name, v_on, public._me_name() from public.memberships m where m.id = any (p_memberships)
    on conflict (course_id, membership_id) do nothing
    returning membership_id
  )
  select count(*), array_agg(m.user_id) filter (where m.user_id is not null) into v_added, v_users from ins join public.memberships m on m.id = ins.membership_id;
  perform public._audit('training.record_completion', 'training', (select organisation_id from public.choirs where id = p_choir), p_choir, 'training_course', t.id::text, t.title,
    format('%s completion(s) recorded', v_added));
  perform public._notify(coalesce(v_users, '{}'), p_choir, 'items', 'You completed ' || t.title, '', format('/app/c/%s/training', p_choir));
  return v_added;
end $$;

-- ---------------------------------------------------------------------------------------
-- Standard function access (see 20261129000004_function_grants.sql)
-- ---------------------------------------------------------------------------------------
do $$
declare
  f record;
begin
  for f in
    select p.oid::regprocedure as sig, p.proname
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind = 'f'
  loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    if left(f.proname, 1) = '_' then
      execute format('revoke execute on function %s from authenticated', f.sig);
    else
      execute format('grant execute on function %s to authenticated', f.sig);
    end if;
  end loop;
end $$;
grant execute on function public.is_super_admin(), public.my_grants() to anon;

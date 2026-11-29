-- CHOIR360 Phase 5b: attendance registers and absence requests.
--
-- One register per event:  open -> closed -> locked
--   open    people who mark attendance change marks freely (a section-limited role: its
--           own section's rows only)
--   closed  a change needs attendance.edit and a recorded reason
--   locked  nothing changes
-- Marks: pending, present, late, absent, excused. Closing marks everyone still pending absent.
-- A register opens from three hours before a published event starts.
-- roster = who was expected (name and section as they were that day); marks =
-- {membership_id: {status, at, by, reason}}. One write saves a batch.
-- Who sees what: attendance.view / attendance.mark choir-wide: whole registers; the same
-- limited to a section: that section's rows; an ordinary member: their own marks only.
-- An absence request's reason is seen only by the member and by those who decide; an
-- approved request marks the member excused for events in its dates.

create table public.attendance_sessions (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  event_id uuid not null unique references public.events (id) on delete restrict,
  event_title text not null,
  event_date date not null,
  event_category text not null default '',
  status text not null default 'open' check (status in ('open', 'closed', 'locked')),
  roster jsonb not null default '[]',
  marks jsonb not null default '{}',
  opened_at timestamptz not null default now(),
  opened_by_name text not null default '',
  closed_at timestamptz,
  closed_by_name text not null default ''
);
create index attendance_sessions_choir_idx on public.attendance_sessions (choir_id, event_date desc);

create table public.absence_requests (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  member_name text not null default '',
  section_id uuid,
  start_date date not null,
  end_date date not null,
  reason text not null default '' check (char_length(reason) <= 1000),
  status text not null default 'pending' check (status in ('pending', 'approved', 'declined', 'withdrawn')),
  reviewed_by_name text not null default '',
  reviewed_at timestamptz,
  review_note text not null default '' check (char_length(review_note) <= 500),
  created_at timestamptz not null default now(),
  constraint absence_dates check (end_date >= start_date and end_date <= start_date + 366)
);
create index absence_requests_choir_idx on public.absence_requests (choir_id, status);

alter table public.attendance_sessions enable row level security; -- read through attendance_* functions only
alter table public.absence_requests enable row level security;
grant select on public.absence_requests to authenticated;
create policy absence_requests_read on public.absence_requests for select to authenticated using (
  exists (select 1 from public.memberships m where m.id = membership_id and m.user_id = (select auth.uid()))
  or public.has_choir_perm(choir_id, 'attendance.approve_absence')
);

/** Sections the caller may see for a permission: null = whole choir, else the list (maybe empty). */
create function public._att_sections(p_choir uuid, p_key text) returns uuid[]
language sql stable security definer set search_path = '' as $$
  select case when public.has_choir_perm(p_choir, p_key) then null
    else coalesce((select array_agg(sec::uuid) from jsonb_each(public.choir_section_perms(p_choir)) sp(sec, keys) where keys ? p_key), '{}') end
$$;

create function public._att_reader_sections(p_choir uuid) returns uuid[]
language sql stable security definer set search_path = '' as $$
  select case when public._att_sections(p_choir, 'attendance.view') is null or public._att_sections(p_choir, 'attendance.mark') is null then null
    else (select coalesce(array_agg(distinct x), '{}') from unnest(public._att_sections(p_choir, 'attendance.view') || public._att_sections(p_choir, 'attendance.mark')) x) end
$$;

/** Registers of the choir with counts (attendance.view / .mark, whole choir or section). */
create function public.attendance_list(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_secs uuid[] := public._att_reader_sections(p_choir);
begin
  if v_secs is not null and cardinality(v_secs) = 0 then perform public._deny(); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'event_id', s.event_id, 'event_title', s.event_title, 'event_date', s.event_date,
      'event_category', s.event_category, 'status', s.status,
      'counts', (select jsonb_object_agg(st, n) from (select coalesce(s.marks -> (r ->> 'membership_id') ->> 'status', 'pending') st, count(*) n
                 from jsonb_array_elements(s.roster) r where v_secs is null or (r ->> 'section_id')::uuid = any (v_secs) group by 1) c)) order by s.event_date desc)
    from public.attendance_sessions s where s.choir_id = p_choir), '[]');
end $$;

/** One register, limited to the caller's sections when their role is section-limited. */
create function public.attendance_get(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_secs uuid[] := public._att_reader_sections(p_choir);
  s public.attendance_sessions;
begin
  if v_secs is not null and cardinality(v_secs) = 0 then perform public._invalid('Register not found.'); end if;
  select * into s from public.attendance_sessions where id = p_id and choir_id = p_choir;
  if s.id is null then perform public._invalid('Register not found.'); end if;
  return to_jsonb(s) - 'roster' - 'marks' || jsonb_build_object(
    'rows', coalesce((select jsonb_agg(r || jsonb_build_object('mark', coalesce(s.marks -> (r ->> 'membership_id'), '{"status":"pending"}'::jsonb),
        'can_mark', public.has_choir_perm(p_choir, 'attendance.mark', (r ->> 'section_id')::uuid)) order by r ->> 'section_name', r ->> 'name')
      from jsonb_array_elements(s.roster) r where v_secs is null or (r ->> 'section_id')::uuid = any (v_secs)), '[]'),
    'limited_to_sections', to_jsonb(v_secs),
    'can', jsonb_build_object('edit', public.has_choir_perm(p_choir, 'attendance.edit'), 'close', public.has_choir_perm(p_choir, 'attendance.mark')));
end $$;

/** Opens the register of a published event (from three hours before it starts). */
create function public.attendance_open(p_choir uuid, p_event uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  e public.events;
  v_id uuid;
  v_roster jsonb;
  v_marks jsonb;
begin
  if public._att_sections(p_choir, 'attendance.mark') is not null and cardinality(public._att_sections(p_choir, 'attendance.mark')) = 0 then perform public._deny(); end if;
  select * into e from public.events where id = p_event and choir_id = p_choir;
  if e.id is null then perform public._invalid('Event not found.'); end if;
  if e.status not in ('published', 'completed') then perform public._invalid('A register can be opened only for a published event.'); end if;
  if e.starts_at > now() + interval '3 hours' then perform public._invalid('This event is still to come. The register opens three hours before it starts.'); end if;
  if exists (select 1 from public.attendance_sessions where event_id = e.id) then perform public._invalid('This event already has a register.'); end if;
  select coalesce(jsonb_agg(jsonb_build_object('membership_id', m.id, 'name', m.full_name, 'section_id', m.section_id, 'section_name', coalesce(sc.name, '')) order by m.full_name), '[]')
  into v_roster
  from public.memberships m left join public.sections sc on sc.id = m.section_id
  where m.choir_id = p_choir and not m.archived and m.status = 'active'
    and (cardinality(e.target_section_ids) = 0 or m.section_id = any (e.target_section_ids));
  -- Members with an approved absence covering the day are excused from the start.
  select coalesce(jsonb_object_agg(a.membership_id, jsonb_build_object('status', 'excused', 'at', now(), 'by', 'Absence request', 'reason', '')), '{}')
  into v_marks
  from public.absence_requests a
  where a.choir_id = p_choir and a.status = 'approved' and (e.starts_at at time zone e.timezone)::date between a.start_date and a.end_date
    and exists (select 1 from jsonb_array_elements(v_roster) r where (r ->> 'membership_id')::uuid = a.membership_id);
  insert into public.attendance_sessions (choir_id, organisation_id, event_id, event_title, event_date, event_category, roster, marks, opened_by_name)
  values (p_choir, e.organisation_id, e.id, e.title, (e.starts_at at time zone e.timezone)::date, e.category, v_roster, v_marks, public._me_name())
  returning id into v_id;
  perform public._audit('attendance.open', 'attendance', e.organisation_id, p_choir, 'attendance', v_id::text, e.title, format('Register opened (%s expected)', jsonb_array_length(v_roster)));
  return v_id;
end $$;

/** Marks a batch: [{membership_id, status}]. Open: attendance.mark for each person's section. Closed: attendance.edit + reason. */
create function public.attendance_mark(p_choir uuid, p_id uuid, p_marks jsonb, p_reason text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  s public.attendance_sessions;
  mk jsonb;
  r jsonb;
  v_marks jsonb;
  v_n int := 0;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
  v_me text := public._me_name();
begin
  select * into s from public.attendance_sessions where id = p_id and choir_id = p_choir for update;
  if s.id is null then perform public._invalid('Register not found.'); end if;
  if s.status = 'locked' then perform public._invalid('This register is locked.'); end if;
  if s.status = 'closed' then
    if not public.has_choir_perm(p_choir, 'attendance.edit') then perform public._deny(); end if;
    if v_reason = '' then perform public._invalid('Say why the closed register is being corrected.'); end if;
  end if;
  if jsonb_typeof(p_marks) <> 'array' or jsonb_array_length(p_marks) = 0 then perform public._invalid('Nothing to mark.'); end if;
  v_marks := s.marks;
  for mk in select * from jsonb_array_elements(p_marks) loop
    select x into r from jsonb_array_elements(s.roster) x where x ->> 'membership_id' = mk ->> 'membership_id';
    if r is null then perform public._invalid('Someone marked is not on this register.'); end if;
    if coalesce(mk ->> 'status', '') not in ('present', 'late', 'absent', 'excused', 'pending') then perform public._invalid('Choose present, late, absent or excused.'); end if;
    if s.status = 'open' and not public.has_choir_perm(p_choir, 'attendance.mark', (r ->> 'section_id')::uuid) then
      perform public._deny(format('%s is not in your section.', r ->> 'name'));
    end if;
    v_marks := jsonb_set(v_marks, array[mk ->> 'membership_id'], jsonb_build_object('status', mk ->> 'status', 'at', now(), 'by', v_me, 'reason', v_reason));
    v_n := v_n + 1;
  end loop;
  update public.attendance_sessions set marks = v_marks where id = s.id;
  if s.status = 'closed' then
    perform public._audit('attendance.correct', 'attendance', s.organisation_id, p_choir, 'attendance', s.id::text, s.event_title, format('Closed register corrected (%s marks)', v_n), v_reason);
  end if;
  return jsonb_build_object('marked', v_n);
end $$;

/** close (pending -> absent) | reopen (attendance.edit + reason) | lock (attendance.edit) */
create function public.attendance_set_status(p_choir uuid, p_id uuid, p_action text, p_reason text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  s public.attendance_sessions;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
  v_marks jsonb;
  v_to text;
begin
  select * into s from public.attendance_sessions where id = p_id and choir_id = p_choir for update;
  if s.id is null then perform public._invalid('Register not found.'); end if;
  if p_action = 'close' then
    if not public.has_choir_perm(p_choir, 'attendance.mark') then perform public._deny(); end if;
    if s.status <> 'open' then perform public._invalid('This register is not open.'); end if;
    select s.marks || coalesce(jsonb_object_agg(r ->> 'membership_id', jsonb_build_object('status', 'absent', 'at', now(), 'by', 'Closed unmarked', 'reason', '')), '{}')
    into v_marks from jsonb_array_elements(s.roster) r
    where coalesce(s.marks -> (r ->> 'membership_id') ->> 'status', 'pending') = 'pending';
    update public.attendance_sessions set status = 'closed', marks = v_marks, closed_at = now(), closed_by_name = public._me_name() where id = s.id;
    v_to := 'closed';
  elsif p_action in ('reopen', 'lock') then
    if not public.has_choir_perm(p_choir, 'attendance.edit') then perform public._deny(); end if;
    if s.status <> 'closed' then perform public._invalid('Only a closed register can be reopened or locked.'); end if;
    if p_action = 'reopen' and v_reason = '' then perform public._invalid('Say why the register is being reopened.'); end if;
    v_to := case when p_action = 'reopen' then 'open' else 'locked' end;
    update public.attendance_sessions set status = v_to where id = s.id;
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('attendance.' || p_action, 'attendance', s.organisation_id, p_choir, 'attendance', s.id::text, s.event_title, format('%s -> %s', s.status, v_to), v_reason);
  return jsonb_build_object('status', v_to);
end $$;

/** The member's own marks and summary. */
create function public.attendance_mine(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_mid uuid := public.my_membership(p_choir);
  v_rows jsonb;
begin
  if v_mid is null then return jsonb_build_object('rows', '[]'::jsonb); end if;
  select coalesce(jsonb_agg(jsonb_build_object('event_title', s.event_title, 'event_date', s.event_date, 'event_category', s.event_category,
      'status', coalesce(s.marks -> v_mid::text ->> 'status', 'pending'), 'register', s.status) order by s.event_date desc), '[]')
  into v_rows
  from public.attendance_sessions s
  where s.choir_id = p_choir and exists (select 1 from jsonb_array_elements(s.roster) r where r ->> 'membership_id' = v_mid::text);
  return jsonb_build_object('rows', v_rows);
end $$;

/** Per-member summary between two dates (attendance.view; section-limited to own sections). */
create function public.attendance_report(p_choir uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_secs uuid[] := public._att_reader_sections(p_choir);
begin
  if v_secs is not null and cardinality(v_secs) = 0 then perform public._deny(); end if;
  if p_to < p_from or p_to > p_from + 400 then perform public._invalid('Choose a range of at most a year.'); end if;
  return coalesce((select jsonb_agg(x order by x ->> 'section_name', x ->> 'name') from (
    select jsonb_build_object('membership_id', r ->> 'membership_id', 'name', max(r ->> 'name'), 'section_name', max(r ->> 'section_name'),
      'present', count(*) filter (where st = 'present'), 'late', count(*) filter (where st = 'late'),
      'absent', count(*) filter (where st = 'absent'), 'excused', count(*) filter (where st = 'excused'), 'expected', count(*)) x
    from public.attendance_sessions s cross join lateral jsonb_array_elements(s.roster) r
    cross join lateral (select coalesce(s.marks -> (r ->> 'membership_id') ->> 'status', 'pending') st) m
    where s.choir_id = p_choir and s.event_date between p_from and p_to and s.status <> 'open'
      and (v_secs is null or (r ->> 'section_id')::uuid = any (v_secs))
    group by r ->> 'membership_id') q), '[]');
end $$;

-- ---------------------------------------------------------------------------------------
-- Absence requests
-- ---------------------------------------------------------------------------------------

create function public.absence_request(p_choir uuid, p_start date, p_end date, p_reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_mid uuid := public.my_membership(p_choir);
  m public.memberships;
  v_id uuid;
begin
  if v_mid is null then perform public._deny('Only members of the choir can ask to be excused.'); end if;
  select * into m from public.memberships where id = v_mid;
  if p_start is null or p_end is null or p_end < p_start then perform public._invalid('Choose the dates (the last day on or after the first).'); end if;
  if p_end > p_start + 366 then perform public._invalid('A request can cover a year at most.'); end if;
  if char_length(btrim(coalesce(p_reason, ''))) < 3 then perform public._invalid('Give a short reason.'); end if;
  if exists (select 1 from public.absence_requests where membership_id = v_mid and status in ('pending', 'approved') and start_date <= p_end and end_date >= p_start) then
    perform public._invalid('You already have a request covering some of these dates.');
  end if;
  insert into public.absence_requests (choir_id, membership_id, member_name, section_id, start_date, end_date, reason)
  values (p_choir, v_mid, m.full_name, m.section_id, p_start, p_end, left(btrim(p_reason), 1000)) returning id into v_id;
  perform public._notify(public._holders(p_choir, 'attendance.approve_absence'), p_choir, 'attendance', 'Absence request: ' || m.full_name,
    to_char(p_start, 'DD Mon') || ' to ' || to_char(p_end, 'DD Mon YYYY'), format('/app/c/%s/attendance', p_choir));
  return v_id;
end $$;

/** approve | decline (attendance.approve_absence, never your own) | withdraw (the member, while pending) */
create function public.absence_decide(p_choir uuid, p_id uuid, p_decision text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.absence_requests;
  v_note text := left(btrim(coalesce(p_note, '')), 500);
  v_user uuid;
  v_n int := 0;
  s record;
begin
  select * into a from public.absence_requests where id = p_id and choir_id = p_choir for update;
  if a.id is null then perform public._invalid('Request not found.'); end if;
  if a.status <> 'pending' then perform public._invalid('This request has already been decided.'); end if;
  select user_id into v_user from public.memberships where id = a.membership_id;
  if p_decision = 'withdraw' then
    if v_user is distinct from v_uid then perform public._deny(); end if;
    update public.absence_requests set status = 'withdrawn' where id = a.id;
    return jsonb_build_object('status', 'withdrawn');
  end if;
  if not public.has_choir_perm(p_choir, 'attendance.approve_absence') then perform public._deny(); end if;
  if v_user = v_uid then perform public._deny('Another officer must decide your own request.'); end if;
  if p_decision not in ('approve', 'decline') then perform public._invalid('Choose a decision.'); end if;
  if p_decision = 'decline' and v_note = '' then perform public._invalid('Tell the member why.'); end if;
  update public.absence_requests set status = case when p_decision = 'approve' then 'approved' else 'declined' end,
    reviewed_by_name = public._me_name(), reviewed_at = now(), review_note = v_note where id = a.id;
  if p_decision = 'approve' then
    -- Registers already open or closed for those days: pending or absent becomes excused.
    for s in select * from public.attendance_sessions where choir_id = p_choir and status <> 'locked' and event_date between a.start_date and a.end_date
             and exists (select 1 from jsonb_array_elements(roster) r where r ->> 'membership_id' = a.membership_id::text)
             and coalesce(marks -> a.membership_id::text ->> 'status', 'pending') in ('pending', 'absent') loop
      update public.attendance_sessions set marks = jsonb_set(marks, array[a.membership_id::text],
        jsonb_build_object('status', 'excused', 'at', now(), 'by', 'Absence request', 'reason', '')) where id = s.id;
      v_n := v_n + 1;
    end loop;
  end if;
  perform public._notify(array[v_user], p_choir, 'attendance',
    case when p_decision = 'approve' then 'Your absence request was approved' else 'Your absence request was declined' end,
    to_char(a.start_date, 'DD Mon') || ' to ' || to_char(a.end_date, 'DD Mon YYYY'), format('/app/c/%s/attendance', p_choir));
  perform public._audit('absence.' || p_decision, 'attendance', (select organisation_id from public.choirs where id = p_choir), p_choir, 'absence_request', a.id::text, a.member_name,
    format('Absence %s %s to %s', case when p_decision = 'approve' then 'approved' else 'declined' end, a.start_date, a.end_date), v_note);
  return jsonb_build_object('status', case when p_decision = 'approve' then 'approved' else 'declined' end, 'registers_updated', v_n);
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

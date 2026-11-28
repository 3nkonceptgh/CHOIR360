-- CHOIR360 Phase 4: calendar, events, replies (RSVP) and music programmes.
--
-- Events belong to one choir. Everyone in the choir's workspace sees published, cancelled
-- and completed events (so the calendar tells the truth); events.view adds drafts and
-- archived events. Times are stored as UTC timestamps; the actions take wall-clock date and
-- time in the choir's timezone and the database converts them.
--   draft -> published -> completed -> archived      published -> cancelled (with a reason)
-- A repeating series is separate events sharing series_id (weekly / fortnightly / monthly,
-- at most 60 and at most a year ahead); publish and cancel can apply to "this and following".
--
-- Programmes: one per event (archived ones aside). Slots and song selections live together in
-- programmes.content (one write, never half-saved). Each selection pins the exact song version
-- and keeps a copy of the title, composer and version label.
--   draft -> submitted -> approved -> published -> completed -> archived
--                      -> returned (note) -> draft edits -> submitted
-- Editing only in draft/returned; reopening bumps version_number. The approver is never the
-- submitter unless the platform setting programme_self_approval = yes. Publishing needs the
-- event published. Members see published and completed programmes only.

-- ---------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------

create table public.events (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  series_id uuid,
  title text not null check (char_length(title) between 2 and 200),
  category text not null check (category in ('Rehearsal', 'Mass', 'Service', 'Concert', 'Wedding', 'Funeral', 'Meeting', 'Outreach', 'Social', 'Other')),
  description text not null default '' check (char_length(description) <= 5000),
  venue text not null default '' check (char_length(venue) <= 200),
  venue_key text not null default '',
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  timezone text not null,
  status text not null default 'draft' check (status in ('draft', 'published', 'cancelled', 'completed', 'archived')),
  cancel_reason text not null default '' check (char_length(cancel_reason) <= 500),
  target_section_ids uuid[] not null default '{}',
  attendance_required boolean not null default false,
  organiser_membership_id uuid references public.memberships (id) on delete set null,
  organiser_name text not null default '',
  coordinator_membership_id uuid references public.memberships (id) on delete set null,
  coordinator_name text not null default '',
  rsvp_enabled boolean not null default false,
  rsvp_deadline date,
  published_at timestamptz,
  created_by uuid,
  created_by_name text not null default '',
  updated_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint events_times check (ends_at > starts_at and ends_at <= starts_at + interval '14 days')
);
create index events_choir_time_idx on public.events (choir_id, starts_at);
create index events_series_idx on public.events (series_id) where series_id is not null;
create trigger events_touch before update on public.events for each row execute function public._touch_updated_at();

create table public.event_rsvps (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  membership_id uuid not null references public.memberships (id) on delete cascade,
  member_name text not null default '',
  response text not null check (response in ('yes', 'no', 'maybe')),
  note text not null default '' check (char_length(note) <= 500),
  responded_at timestamptz not null default now(),
  recorded_by_name text not null default '',
  unique (event_id, membership_id)
);

create table public.programmes (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  event_id uuid not null references public.events (id) on delete restrict,
  title text not null check (char_length(title) between 2 and 200),
  notes text not null default '' check (char_length(notes) <= 3000),
  status text not null default 'draft' check (status in ('draft', 'submitted', 'returned', 'approved', 'published', 'completed', 'archived')),
  version_number int not null default 1,
  content jsonb not null default '{"slots": []}',
  item_count int not null default 0,
  submitted_by uuid,
  submitted_by_name text not null default '',
  submitted_at timestamptz,
  reviewed_by uuid,
  reviewed_by_name text not null default '',
  reviewed_at timestamptz,
  review_note text not null default '' check (char_length(review_note) <= 1000),
  published_by_name text not null default '',
  published_at timestamptz,
  completed_at timestamptz,
  created_by uuid,
  created_by_name text not null default '',
  updated_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index programmes_one_per_event on public.programmes (event_id) where status <> 'archived';
create index programmes_choir_idx on public.programmes (choir_id);
create trigger programmes_touch before update on public.programmes for each row execute function public._touch_updated_at();

create table public.programme_templates (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 80),
  slots text[] not null default '{}',
  created_by_name text not null default '',
  created_at timestamptz not null default now()
);
create unique index programme_templates_name_key on public.programme_templates (choir_id, lower(name));

-- ---------------------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------------------

/** Any programme permission in the choir (officers see programmes in every state). */
create function public.is_programme_officer(p_choir uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.choir_perms(p_choir) && array['programmes.create', 'programmes.edit', 'programmes.submit', 'programmes.approve', 'programmes.publish', 'programmes.record_performed']
$$;

alter table public.events enable row level security;
alter table public.event_rsvps enable row level security;
alter table public.programmes enable row level security;
alter table public.programme_templates enable row level security;
grant select on public.events, public.event_rsvps, public.programmes, public.programme_templates to authenticated;

create policy events_read on public.events for select to authenticated using (
  public.can_see_choir(choir_id)
  and (status in ('published', 'cancelled', 'completed') or public.has_choir_perm(choir_id, 'events.view'))
);
create policy event_rsvps_read on public.event_rsvps for select to authenticated using (
  exists (select 1 from public.memberships m where m.id = membership_id and m.user_id = (select auth.uid()))
  or public.has_choir_perm(choir_id, 'events.rsvp_manage')
);
create policy programmes_read on public.programmes for select to authenticated using (
  public.can_see_choir(choir_id) and (status in ('published', 'completed') or public.is_programme_officer(choir_id))
);
create policy programme_templates_read on public.programme_templates for select to authenticated
  using (public.is_programme_officer(choir_id));

-- ---------------------------------------------------------------------------------------
-- Events
-- ---------------------------------------------------------------------------------------

/** Wall-clock date + time in a timezone -> timestamptz. */
create function public._local_ts(p_date date, p_time text, p_tz text) returns timestamptz
language plpgsql stable set search_path = '' as $$
begin
  if coalesce(p_time, '') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]' or char_length(p_time) <> 5 then
    raise exception 'Enter a time such as 18:00.' using errcode = '22023';
  end if;
  return (p_date + p_time::time) at time zone p_tz;
end $$;

/** Other events of the choir at the same time in the same venue, or with the same organiser. Warnings, never blocks. */
create function public._event_clashes(p_choir uuid, p_id uuid, p_series uuid, p_start timestamptz, p_end timestamptz, p_venue_key text, p_organiser uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'starts_at', e.starts_at,
      'why', case when p_venue_key <> '' and e.venue_key = p_venue_key then 'same venue' else 'same organiser' end) order by e.starts_at), '[]')
  from public.events e
  where e.choir_id = p_choir and e.id is distinct from p_id and e.status not in ('cancelled', 'archived')
    and (p_series is null or e.series_id is distinct from p_series)
    and e.starts_at < p_end and e.ends_at > p_start
    and ((p_venue_key <> '' and e.venue_key = p_venue_key) or (p_organiser is not null and e.organiser_membership_id = p_organiser))
$$;

/**
 * Create (p_id null) or edit an event. p: title, category, description, venue, start_date,
 * start_time, end_date, end_time, attendance_required, rsvp_enabled, rsvp_deadline,
 * target_section_ids, organiser_membership_id, coordinator_membership_id.
 * p_repeat (create only): {frequency: weekly|fortnightly|monthly, until: date}.
 */
create function public.event_save(p_choir uuid, p_id uuid, p jsonb, p_repeat jsonb default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  e public.events;
  v_tz text;
  v_start_date date; v_end_date date; v_start timestamptz; v_end timestamptz;
  v_title text; v_cat text; v_venue text; v_deadline date;
  v_sections uuid[] := '{}';
  v_org_m public.memberships; v_coord_m public.memberships;
  v_dates date[]; v_d date; v_until date; v_freq text; v_i int; v_len interval;
  v_series uuid;
  v_first uuid;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null then perform public._deny(); end if;
  if p_id is null then
    if not public.has_choir_perm(p_choir, 'events.create') then perform public._deny(); end if;
  else
    if not public.has_choir_perm(p_choir, 'events.edit') then perform public._deny(); end if;
    select * into e from public.events where id = p_id and choir_id = p_choir;
    if e.id is null then perform public._invalid('Event not found.'); end if;
    if e.status in ('cancelled', 'archived') then perform public._invalid('A cancelled or archived event can''t be edited.'); end if;
  end if;
  v_tz := coalesce(nullif(c.timezone, ''), 'Africa/Accra');
  v_title := public._txt(p, 'title', '', 200);
  v_cat := public._txt(p, 'category', '', 40);
  v_venue := public._txt(p, 'venue', '', 200);
  if char_length(v_title) < 2 then perform public._invalid('Give the event a title.'); end if;
  if v_cat not in ('Rehearsal', 'Mass', 'Service', 'Concert', 'Wedding', 'Funeral', 'Meeting', 'Outreach', 'Social', 'Other') then perform public._invalid('Choose a category from the list.'); end if;
  v_start_date := public._date(p, 'start_date', null, 'Date', false);
  if v_start_date is null then perform public._invalid('Choose the date.'); end if;
  v_end_date := coalesce(public._date(p, 'end_date', null, 'End date', false), v_start_date);
  v_start := public._local_ts(v_start_date, p ->> 'start_time', v_tz);
  -- No end given: two hours is a sensible rehearsal or Mass.
  v_end := case when coalesce(p ->> 'end_time', '') = '' then v_start + interval '2 hours' else public._local_ts(v_end_date, p ->> 'end_time', v_tz) end;
  if v_end <= v_start then perform public._invalid('The end must be after the start.'); end if;
  if v_end > v_start + interval '14 days' then perform public._invalid('An event can last two weeks at most.'); end if;
  v_deadline := public._date(p, 'rsvp_deadline', null, 'Reply by', false);
  if v_deadline is not null and v_deadline > v_end_date then perform public._invalid('The reply-by date is after the event.'); end if;
  if jsonb_typeof(p -> 'target_section_ids') = 'array' then
    select coalesce(array_agg(distinct s.id), '{}') into v_sections from jsonb_array_elements_text(p -> 'target_section_ids') t
    join public.sections s on s.id::text = t and s.choir_id = p_choir;
    if cardinality(v_sections) <> (select count(distinct t) from jsonb_array_elements_text(p -> 'target_section_ids') t) then
      perform public._invalid('Choose sections of this choir.');
    end if;
  end if;
  if coalesce(p ->> 'organiser_membership_id', '') <> '' then
    select * into v_org_m from public.memberships where id::text = p ->> 'organiser_membership_id' and choir_id = p_choir and not archived;
    if v_org_m.id is null then perform public._invalid('Choose a member of this choir as organiser.'); end if;
  end if;
  if coalesce(p ->> 'coordinator_membership_id', '') <> '' then
    select * into v_coord_m from public.memberships where id::text = p ->> 'coordinator_membership_id' and choir_id = p_choir and not archived;
    if v_coord_m.id is null then perform public._invalid('Choose a member of this choir as coordinator.'); end if;
  end if;

  if p_id is not null then
    update public.events set title = v_title, category = v_cat, description = public._txt(p, 'description', '', 5000), venue = v_venue,
      venue_key = public._name_key(v_venue), starts_at = v_start, ends_at = v_end, timezone = v_tz, target_section_ids = v_sections,
      attendance_required = coalesce((p ->> 'attendance_required')::boolean, false), rsvp_enabled = coalesce((p ->> 'rsvp_enabled')::boolean, false),
      rsvp_deadline = v_deadline, organiser_membership_id = v_org_m.id, organiser_name = coalesce(v_org_m.full_name, ''),
      coordinator_membership_id = v_coord_m.id, coordinator_name = coalesce(v_coord_m.full_name, ''), updated_by = v_uid
    where id = p_id;
    perform public._audit('event.update', 'events', c.organisation_id, p_choir, 'event', p_id::text, v_title, 'Updated event');
    return jsonb_build_object('id', p_id, 'count', 1, 'warnings', public._event_clashes(p_choir, p_id, e.series_id, v_start, v_end, public._name_key(v_venue), v_org_m.id));
  end if;

  v_dates := array[v_start_date];
  if p_repeat is not null and coalesce(p_repeat ->> 'frequency', '') <> '' then
    v_freq := p_repeat ->> 'frequency';
    if v_freq not in ('weekly', 'fortnightly', 'monthly') then perform public._invalid('Choose how often it repeats.'); end if;
    v_until := public._date(p_repeat, 'until', null, 'Repeat until', false);
    if v_until is null or v_until <= v_start_date then perform public._invalid('Choose a "repeat until" date after the first event.'); end if;
    v_until := least(v_until, v_start_date + 366);
    v_i := 1;
    loop
      exit when cardinality(v_dates) >= 60;
      if v_freq = 'monthly' then
        v_d := (v_start_date + make_interval(months => v_i))::date;
        -- No 31st this month: skip that month rather than move the date.
        if extract(day from v_d) <> extract(day from v_start_date) then v_i := v_i + 1; continue; end if;
      else
        v_d := v_start_date + v_i * case when v_freq = 'fortnightly' then 14 else 7 end;
      end if;
      exit when v_d > v_until;
      v_dates := v_dates || v_d;
      v_i := v_i + 1;
    end loop;
  end if;
  if cardinality(v_dates) > 1 then v_series := gen_random_uuid(); end if;
  v_len := v_end - v_start;
  foreach v_d in array v_dates loop
    insert into public.events (choir_id, organisation_id, series_id, title, category, description, venue, venue_key, starts_at, ends_at, timezone,
      target_section_ids, attendance_required, rsvp_enabled, rsvp_deadline, organiser_membership_id, organiser_name, coordinator_membership_id,
      coordinator_name, created_by, created_by_name, updated_by)
    values (p_choir, c.organisation_id, v_series, v_title, v_cat, public._txt(p, 'description', '', 5000), v_venue, public._name_key(v_venue),
      public._local_ts(v_d, p ->> 'start_time', v_tz), public._local_ts(v_d, p ->> 'start_time', v_tz) + v_len, v_tz, v_sections,
      coalesce((p ->> 'attendance_required')::boolean, false), coalesce((p ->> 'rsvp_enabled')::boolean, false),
      case when v_series is null then v_deadline end, v_org_m.id, coalesce(v_org_m.full_name, ''), v_coord_m.id, coalesce(v_coord_m.full_name, ''),
      v_uid, public._me_name(), v_uid)
    returning id into e.id;
    v_first := coalesce(v_first, e.id);
  end loop;
  perform public._audit(case when v_series is null then 'event.create' else 'event.create_series' end, 'events', c.organisation_id, p_choir, 'event', v_first::text, v_title,
    case when v_series is null then 'Created event' else format('%s %s events created, %s to %s', cardinality(v_dates), v_freq, v_dates[1], v_dates[cardinality(v_dates)]) end);
  return jsonb_build_object('id', v_first, 'count', cardinality(v_dates), 'series_id', v_series,
    'warnings', case when v_series is null then public._event_clashes(p_choir, v_first, null, v_start, v_end, public._name_key(v_venue), v_org_m.id) else '[]'::jsonb end);
exception when invalid_text_representation then
  perform public._invalid('Please check the values entered.');
end $$;

/** publish | cancel | complete | archive. p_scope 'following' applies publish/cancel to the rest of the series. */
create function public.event_set_status(p_choir uuid, p_id uuid, p_action text, p_reason text default '', p_scope text default 'one') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  e public.events;
  v_from text[]; v_to text;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
  v_n int;
begin
  select * into e from public.events where id = p_id and choir_id = p_choir;
  if e.id is null or not public.can_see_choir(p_choir) then perform public._invalid('Event not found.'); end if;
  if p_action = 'publish' then
    if not public.has_choir_perm(p_choir, 'events.publish') then perform public._deny(); end if;
    v_from := array['draft']; v_to := 'published';
  elsif p_action = 'cancel' then
    if not public.has_choir_perm(p_choir, 'events.cancel') then perform public._deny(); end if;
    if v_reason = '' then perform public._invalid('Say why the event is cancelled: members will see it.'); end if;
    v_from := array['published']; v_to := 'cancelled';
  elsif p_action = 'complete' then
    if not public.has_choir_perm(p_choir, 'events.edit') then perform public._deny(); end if;
    if now() < e.starts_at then perform public._invalid('This event has not started yet.'); end if;
    v_from := array['published']; v_to := 'completed';
  elsif p_action = 'archive' then
    if not public.has_choir_perm(p_choir, 'events.edit') then perform public._deny(); end if;
    v_from := array['draft', 'completed', 'cancelled']; v_to := 'archived';
  else
    perform public._invalid('Unknown action.');
  end if;
  if not (e.status = any (v_from)) then perform public._invalid(format('This event is %s; that can''t be done now.', e.status)); end if;
  update public.events set status = v_to,
    published_at = case when v_to = 'published' then now() else published_at end,
    cancel_reason = case when v_to = 'cancelled' then v_reason else cancel_reason end, updated_by = v_uid
  where choir_id = p_choir and status = any (v_from)
    and (id = e.id or (p_scope = 'following' and p_action in ('publish', 'cancel') and e.series_id is not null and series_id = e.series_id and starts_at >= e.starts_at));
  get diagnostics v_n = row_count;
  perform public._audit('event.' || p_action, 'events', e.organisation_id, p_choir, 'event', e.id::text, e.title,
    case when v_n > 1 then format('%s events in the series: %s -> %s', v_n, e.status, v_to) else format('%s -> %s', e.status, v_to) end, v_reason);
  return jsonb_build_object('status', v_to, 'count', v_n);
end $$;

/** The member's own reply. */
create function public.event_rsvp(p_choir uuid, p_id uuid, p_response text, p_note text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_mid uuid := public.my_membership(p_choir);
  m public.memberships;
  e public.events;
begin
  if v_mid is null then perform public._deny('Only members of the choir reply to events.'); end if;
  select * into m from public.memberships where id = v_mid;
  select * into e from public.events where id = p_id and choir_id = p_choir and status in ('published', 'cancelled', 'completed');
  if e.id is null then perform public._invalid('Event not found.'); end if;
  if p_response not in ('yes', 'no', 'maybe') then perform public._invalid('Choose yes, no or maybe.'); end if;
  if e.status <> 'published' or not e.rsvp_enabled then perform public._invalid('This event is not taking replies.'); end if;
  if cardinality(e.target_section_ids) > 0 and not (m.section_id = any (e.target_section_ids)) then perform public._deny('This event is for other sections.'); end if;
  if now() >= e.ends_at then perform public._invalid('This event is over.'); end if;
  if e.rsvp_deadline is not null and e.rsvp_deadline < (now() at time zone e.timezone)::date then
    perform public._invalid('The date for replies has passed. Speak to the secretary.');
  end if;
  insert into public.event_rsvps (event_id, choir_id, membership_id, member_name, response, note, recorded_by_name)
  values (e.id, p_choir, m.id, m.full_name, p_response, left(btrim(coalesce(p_note, '')), 500), public._me_name())
  on conflict (event_id, membership_id) do update set response = excluded.response, note = excluded.note, responded_at = now(), recorded_by_name = excluded.recorded_by_name;
end $$;

/** An officer records a reply for a member (events.rsvp_manage); deadlines do not apply. */
create function public.event_rsvp_for(p_choir uuid, p_id uuid, p_membership uuid, p_response text, p_note text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.memberships;
  e public.events;
begin
  if not public.has_choir_perm(p_choir, 'events.rsvp_manage') then perform public._deny(); end if;
  select * into e from public.events where id = p_id and choir_id = p_choir;
  if e.id is null then perform public._invalid('Event not found.'); end if;
  if not e.rsvp_enabled or e.status in ('cancelled', 'archived') then perform public._invalid('This event is not taking replies.'); end if;
  select * into m from public.memberships where id = p_membership and choir_id = p_choir and not archived;
  if m.id is null then perform public._invalid('Choose a member of this choir.'); end if;
  if p_response = '' or p_response is null then
    delete from public.event_rsvps where event_id = e.id and membership_id = m.id;
  else
    if p_response not in ('yes', 'no', 'maybe') then perform public._invalid('Choose yes, no or maybe.'); end if;
    insert into public.event_rsvps (event_id, choir_id, membership_id, member_name, response, note, recorded_by_name)
    values (e.id, p_choir, m.id, m.full_name, p_response, left(btrim(coalesce(p_note, '')), 500), public._me_name())
    on conflict (event_id, membership_id) do update set response = excluded.response, note = excluded.note, responded_at = now(), recorded_by_name = excluded.recorded_by_name;
  end if;
  perform public._audit('event.rsvp_for', 'events', e.organisation_id, p_choir, 'event', e.id::text, e.title, format('Reply recorded for %s: %s', m.full_name, coalesce(nullif(p_response, ''), 'cleared')));
end $$;

/** Everyone the event is aimed at, with their reply or none (events.rsvp_manage). */
create function public.event_rsvp_list(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  e public.events;
begin
  if not public.has_choir_perm(p_choir, 'events.rsvp_manage') then perform public._deny(); end if;
  select * into e from public.events where id = p_id and choir_id = p_choir;
  if e.id is null then perform public._invalid('Event not found.'); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('membership_id', m.id, 'full_name', m.full_name, 'section', coalesce(s.name, ''),
      'response', coalesce(r.response, ''), 'note', coalesce(r.note, ''), 'responded_at', r.responded_at) order by s.sort_order nulls last, m.full_name)
    from public.memberships m
    left join public.sections s on s.id = m.section_id
    left join public.event_rsvps r on r.event_id = e.id and r.membership_id = m.id
    where m.choir_id = p_choir and not m.archived and m.status = 'active'
      and (cardinality(e.target_section_ids) = 0 or m.section_id = any (e.target_section_ids))), '[]');
end $$;

/** Members for organiser / coordinator pickers (event planners). */
create function public.event_member_options(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not (public.has_choir_perm(p_choir, 'events.create') or public.has_choir_perm(p_choir, 'events.edit')) then perform public._deny(); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'full_name', m.full_name) order by m.full_name)
    from public.memberships m where m.choir_id = p_choir and not m.archived and m.status in ('active', 'on_leave', 'inactive')), '[]');
end $$;

-- ---------------------------------------------------------------------------------------
-- Programmes
-- ---------------------------------------------------------------------------------------

/** Published songs this choir may use, with their active versions (for the programme editor). */
create function public.programme_song_options(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not public.is_programme_officer(p_choir) then perform public._deny(); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'title', s.title, 'composer', s.composer, 'category', s.category,
      'followed', exists (select 1 from public.choir_song_links l where l.choir_id = p_choir and l.song_id = s.id),
      'preferred_version_id', (select l.preferred_version_id from public.choir_song_links l where l.choir_id = p_choir and l.song_id = s.id),
      'versions', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'label', v.version_label) order by v.version_number)
                            from public.song_versions v where v.song_id = s.id and v.status = 'active'), '[]')) order by lower(s.title))
    from public.songs s
    where s.status = 'published' and public._song_shared_with(s, p_choir)), '[]');
end $$;

/** Built-in templates (Mass, Concert, Blank) plus the choir's own. */
create function public.programme_templates_list(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not public.is_programme_officer(p_choir) then perform public._deny(); end if;
  return jsonb_build_array(
      jsonb_build_object('id', 'builtin:mass', 'name', 'Catholic Mass', 'builtin', true, 'slots', jsonb_build_array('Entrance', 'Kyrie', 'Gloria', 'Responsorial Psalm',
        'Gospel Acclamation', 'Offertory', 'Sanctus', 'Memorial Acclamation', 'Agnus Dei', 'Communion', 'Thanksgiving', 'Recessional')),
      jsonb_build_object('id', 'builtin:concert', 'name', 'Concert (two halves)', 'builtin', true, 'slots', jsonb_build_array('Opening', 'First half', 'Interval', 'Second half', 'Finale')),
      jsonb_build_object('id', 'builtin:blank', 'name', 'Blank programme', 'builtin', true, 'slots', '[]'::jsonb))
    || coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'builtin', false, 'slots', to_jsonb(t.slots)) order by t.name)
                 from public.programme_templates t where t.choir_id = p_choir), '[]');
end $$;

create function public.programme_template_save(p_choir uuid, p_id uuid, p_name text, p_slots text[]) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_name text := btrim(coalesce(p_name, ''));
  v_slots text[];
  v_id uuid;
begin
  if not public.has_choir_perm(p_choir, 'programmes.edit') then perform public._deny(); end if;
  if char_length(v_name) < 2 or char_length(v_name) > 80 then perform public._invalid('Give the template a name.'); end if;
  select coalesce(array_agg(left(btrim(x), 80) order by o), '{}') into v_slots from unnest(coalesce(p_slots, '{}')) with ordinality u(x, o) where btrim(x) <> '';
  if cardinality(v_slots) = 0 or cardinality(v_slots) > 40 then perform public._invalid('A template needs between 1 and 40 slots.'); end if;
  if exists (select 1 from public.programme_templates where choir_id = p_choir and lower(name) = lower(v_name) and id is distinct from p_id) then
    perform public._invalid('There is already a template with that name.');
  end if;
  if p_id is null then
    insert into public.programme_templates (choir_id, name, slots, created_by_name) values (p_choir, v_name, v_slots, public._me_name()) returning id into v_id;
  else
    update public.programme_templates set name = v_name, slots = v_slots where id = p_id and choir_id = p_choir returning id into v_id;
    if v_id is null then perform public._invalid('Template not found.'); end if;
  end if;
  return v_id;
end $$;

create function public.programme_template_delete(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not public.has_choir_perm(p_choir, 'programmes.edit') then perform public._deny(); end if;
  delete from public.programme_templates where id = p_id and choir_id = p_choir;
end $$;

create function public.programme_create(p_choir uuid, p_event uuid, p_title text, p_template text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  e public.events;
  v_slots jsonb;
  v_id uuid;
  v_title text := btrim(coalesce(p_title, ''));
begin
  if not public.has_choir_perm(p_choir, 'programmes.create') then perform public._deny(); end if;
  select * into e from public.events where id = p_event and choir_id = p_choir;
  if e.id is null then perform public._invalid('Choose an event of this choir.'); end if;
  if e.status in ('cancelled', 'archived') then perform public._invalid('This event is cancelled or archived.'); end if;
  if exists (select 1 from public.programmes where event_id = e.id and status <> 'archived') then perform public._invalid('This event already has a programme.'); end if;
  select t -> 'slots' into v_slots from jsonb_array_elements(public.programme_templates_list(p_choir)) t where t ->> 'id' = coalesce(p_template, 'builtin:blank');
  if v_slots is null then perform public._invalid('Choose a template.'); end if;
  if v_title = '' then v_title := e.title; end if;
  if char_length(v_title) > 200 then perform public._invalid('The title is too long.'); end if;
  insert into public.programmes (choir_id, organisation_id, event_id, title, content, created_by, created_by_name, updated_by)
  values (p_choir, e.organisation_id, e.id, v_title,
    jsonb_build_object('slots', coalesce((select jsonb_agg(jsonb_build_object('id', replace(gen_random_uuid()::text, '-', ''), 'name', x, 'instructions', '', 'items', '[]'::jsonb) order by o)
                                          from jsonb_array_elements_text(v_slots) with ordinality s(x, o)), '[]')),
    v_uid, public._me_name(), v_uid)
  returning id into v_id;
  perform public._audit('programme.create', 'programmes', e.organisation_id, p_choir, 'programme', v_id::text, v_title, 'Programme created for ' || e.title);
  return v_id;
end $$;

/**
 * Saves title, notes and content (slots and selections) of an editable programme. Every song
 * must be one the choir may use; versions must belong to their song; titles are copied in
 * on the server, so the record survives later catalogue changes.
 */
create function public.programme_save(p_choir uuid, p_id uuid, p_title text, p_notes text, p_content jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  pr public.programmes;
  slot jsonb; item jsonb;
  v_slots jsonb := '[]';
  v_items jsonb;
  s public.songs;
  v public.song_versions;
  v_count int := 0;
  v_title text := btrim(coalesce(p_title, ''));
  v_section uuid;
begin
  if not public.has_choir_perm(p_choir, 'programmes.edit') then perform public._deny(); end if;
  select * into pr from public.programmes where id = p_id and choir_id = p_choir;
  if pr.id is null then perform public._invalid('Programme not found.'); end if;
  if pr.status not in ('draft', 'returned') then perform public._invalid('This programme has been submitted. Reopen it to make changes.'); end if;
  if char_length(v_title) < 2 or char_length(v_title) > 200 then perform public._invalid('Give the programme a title.'); end if;
  if char_length(coalesce(p_notes, '')) > 3000 then perform public._invalid('The notes are too long.'); end if;
  if jsonb_typeof(p_content -> 'slots') <> 'array' then perform public._invalid('The programme content is not valid.'); end if;
  if jsonb_array_length(p_content -> 'slots') > 40 then perform public._invalid('At most 40 slots.'); end if;
  for slot in select * from jsonb_array_elements(p_content -> 'slots') loop
    if char_length(btrim(coalesce(slot ->> 'name', ''))) = 0 or char_length(slot ->> 'name') > 80 then perform public._invalid('Every slot needs a name (at most 80 characters).'); end if;
    if jsonb_array_length(coalesce(slot -> 'items', '[]')) > 30 then perform public._invalid('At most 30 songs in a slot.'); end if;
    v_items := '[]';
    for item in select * from jsonb_array_elements(coalesce(slot -> 'items', '[]')) loop
      select * into s from public.songs where id::text = coalesce(item ->> 'song_id', '');
      if s.id is null or s.status <> 'published' or not public._song_shared_with(s, p_choir) then
        perform public._invalid('A chosen song is not available to this choir (it may have been archived or unshared).');
      end if;
      select * into v from public.song_versions where id::text = coalesce(item ->> 'song_version_id', '') and song_id = s.id and status <> 'archived';
      if v.id is null then
        select * into v from public.song_versions where song_id = s.id and status = 'active' order by version_number limit 1;
      end if;
      v_section := null;
      if coalesce(item ->> 'section_id', '') <> '' then
        select id into v_section from public.sections where id::text = item ->> 'section_id' and choir_id = p_choir;
        if v_section is null then perform public._invalid('Choose sections of this choir.'); end if;
      end if;
      v_items := v_items || jsonb_build_object('id', coalesce(nullif(item ->> 'id', ''), replace(gen_random_uuid()::text, '-', '')),
        'song_id', s.id, 'song_version_id', v.id, 'title', s.title, 'composer', s.composer, 'version_label', coalesce(v.version_label, ''),
        'section_id', v_section, 'note', left(coalesce(item ->> 'note', ''), 300),
        'performed', coalesce(nullif(item ->> 'performed', ''), 'planned'), 'performed_note', left(coalesce(item ->> 'performed_note', ''), 300));
      v_count := v_count + 1;
    end loop;
    v_slots := v_slots || jsonb_build_object('id', coalesce(nullif(slot ->> 'id', ''), replace(gen_random_uuid()::text, '-', '')),
      'name', btrim(slot ->> 'name'), 'instructions', left(coalesce(slot ->> 'instructions', ''), 500), 'items', v_items);
  end loop;
  update public.programmes set title = v_title, notes = coalesce(p_notes, ''), content = jsonb_build_object('slots', v_slots), item_count = v_count, updated_by = v_uid
  where id = pr.id;
  perform public._audit('programme.update', 'programmes', pr.organisation_id, p_choir, 'programme', pr.id::text, v_title, format('Saved programme (%s songs)', v_count));
  return jsonb_build_object('item_count', v_count);
end $$;

/** submit | approve | return | publish | reopen | complete | archive */
create function public.programme_set_status(p_choir uuid, p_id uuid, p_action text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  pr public.programmes;
  e public.events;
  v_note text := left(btrim(coalesce(p_note, '')), 1000);
  v_to text;
begin
  select * into pr from public.programmes where id = p_id and choir_id = p_choir;
  if pr.id is null or not public.is_programme_officer(p_choir) then perform public._invalid('Programme not found.'); end if;
  select * into e from public.events where id = pr.event_id;
  if p_action = 'submit' then
    if not public.has_choir_perm(p_choir, 'programmes.submit') then perform public._deny(); end if;
    if pr.status not in ('draft', 'returned') then perform public._invalid('This programme has already been submitted.'); end if;
    if pr.item_count = 0 then perform public._invalid('Add at least one song before submitting.'); end if;
    update public.programmes set status = 'submitted', submitted_by = v_uid, submitted_by_name = public._me_name(), submitted_at = now() where id = pr.id;
    v_to := 'submitted';
  elsif p_action in ('approve', 'return') then
    if not public.has_choir_perm(p_choir, 'programmes.approve') then perform public._deny(); end if;
    if pr.status <> 'submitted' then perform public._invalid('This programme is not waiting for approval.'); end if;
    if p_action = 'approve' and pr.submitted_by = v_uid and coalesce((select value from public.settings where key = 'programme_self_approval'), 'no') <> 'yes' then
      perform public._deny('You submitted this programme, so another officer must approve it.');
    end if;
    if p_action = 'return' and v_note = '' then perform public._invalid('Say what should change.'); end if;
    v_to := case when p_action = 'approve' then 'approved' else 'returned' end;
    update public.programmes set status = v_to, reviewed_by = v_uid, reviewed_by_name = public._me_name(), reviewed_at = now(), review_note = v_note where id = pr.id;
  elsif p_action = 'publish' then
    if not public.has_choir_perm(p_choir, 'programmes.publish') then perform public._deny(); end if;
    if pr.status <> 'approved' then perform public._invalid('Only an approved programme can be published.'); end if;
    if e.status <> 'published' then perform public._invalid('Publish the event first: members find the programme through it.'); end if;
    update public.programmes set status = 'published', published_at = now(), published_by_name = public._me_name() where id = pr.id;
    v_to := 'published';
  elsif p_action = 'reopen' then
    if not public.has_choir_perm(p_choir, 'programmes.edit') then perform public._deny(); end if;
    if pr.status not in ('submitted', 'approved', 'published') then perform public._invalid('This programme can''t be reopened.'); end if;
    update public.programmes set status = 'draft', version_number = version_number + 1, review_note = '' where id = pr.id;
    v_to := 'draft';
  elsif p_action = 'complete' then
    if not (public.has_choir_perm(p_choir, 'programmes.record_performed') or public.has_choir_perm(p_choir, 'programmes.publish')) then perform public._deny(); end if;
    if pr.status <> 'published' then perform public._invalid('Only a published programme can be completed.'); end if;
    if now() < e.starts_at then perform public._invalid('The event has not taken place yet.'); end if;
    update public.programmes set status = 'completed', completed_at = now() where id = pr.id;
    v_to := 'completed';
  elsif p_action = 'archive' then
    if not public.has_choir_perm(p_choir, 'programmes.edit') then perform public._deny(); end if;
    if pr.status not in ('draft', 'returned', 'completed') then perform public._invalid('Reopen or complete the programme before archiving it.'); end if;
    update public.programmes set status = 'archived' where id = pr.id;
    v_to := 'archived';
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('programme.' || p_action, 'programmes', pr.organisation_id, p_choir, 'programme', pr.id::text, pr.title, format('%s -> %s', pr.status, v_to), v_note);
  return jsonb_build_object('status', v_to);
end $$;

/** Record what was actually sung: [{item_id, performed: planned|performed|skipped|replaced, performed_note}]. */
create function public.programme_record(p_choir uuid, p_id uuid, p_marks jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  pr public.programmes;
  mk jsonb;
  v_content jsonb;
  v_changed int := 0;
begin
  if not public.has_choir_perm(p_choir, 'programmes.record_performed') then perform public._deny(); end if;
  select * into pr from public.programmes where id = p_id and choir_id = p_choir for update;
  if pr.id is null then perform public._invalid('Programme not found.'); end if;
  if pr.status not in ('published', 'completed') then perform public._invalid('Record what was sung once the programme is published.'); end if;
  v_content := pr.content;
  for mk in select * from jsonb_array_elements(coalesce(p_marks, '[]')) loop
    if coalesce(mk ->> 'performed', '') not in ('planned', 'performed', 'skipped', 'replaced') then perform public._invalid('Choose performed, skipped or replaced.'); end if;
    select jsonb_build_object('slots', jsonb_agg(jsonb_set(sl, '{items}', coalesce((
        select jsonb_agg(case when it ->> 'id' = mk ->> 'item_id'
                              then it || jsonb_build_object('performed', mk ->> 'performed', 'performed_note', left(coalesce(mk ->> 'performed_note', ''), 300))
                              else it end order by io)
        from jsonb_array_elements(sl -> 'items') with ordinality i(it, io)), '[]')) order by so))
    into v_content
    from jsonb_array_elements(v_content -> 'slots') with ordinality s(sl, so);
    v_changed := v_changed + 1;
  end loop;
  if v_changed = 0 then perform public._invalid('Nothing to record.'); end if;
  update public.programmes set content = v_content where id = pr.id;
  perform public._audit('programme.record', 'programmes', pr.organisation_id, p_choir, 'programme', pr.id::text, pr.title, format('Recorded what was sung (%s songs)', v_changed));
  return jsonb_build_object('recorded', v_changed);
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

-- CHOIR360 Phase 5c: meetings (agenda, attendees, minutes, resolutions, action items) and
-- documents (versions in private storage, confidentiality).
--
-- Meetings. Who sees what:
--   "members" meetings: everyone in the choir sees when and where, the agenda, resolutions,
--   and the minutes ONCE APPROVED; "officers" meetings: only meetings.manage holders and the
--   people named as attendees. Draft minutes: meetings.manage and minutes.approve only.
--   A member always sees the action items assigned to them and can tick them off.
--   minutes: none -> draft -> submitted -> approved   (returned -> draft, with a note)
-- Read through meetings_list / meeting_get only (minutes are hidden column-wise).
--
-- Documents. confidentiality:
--   members     everyone in the choir, once published
--   officers    documents.view to see it exists, documents.download to open it
--   restricted  ONLY the roles and people named on it can open it; documents.manage_access
--               holders see that it exists and set who is named, but cannot open it unless
--               named themselves. Every opening (and refusal) of a restricted document is audited.
-- Drafts and archived documents: documents.upload / documents.approve only. Files live in
-- the private "choir-documents" bucket and are handed out as 5-minute links after a check.

-- ---------------------------------------------------------------------------------------
-- Meetings
-- ---------------------------------------------------------------------------------------

create table public.meetings (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  title text not null check (char_length(title) between 2 and 200),
  meeting_type text not null default 'general' check (meeting_type in ('general', 'executive', 'committee', 'emergency', 'other')),
  committee_id uuid references public.committees (id) on delete set null,
  visibility text not null default 'members' check (visibility in ('members', 'officers')),
  starts_at timestamptz not null,
  timezone text not null,
  venue text not null default '' check (char_length(venue) <= 200),
  agenda text not null default '' check (char_length(agenda) <= 10000),
  status text not null default 'scheduled' check (status in ('scheduled', 'held', 'cancelled')),
  cancel_reason text not null default '',
  attendee_ids uuid[] not null default '{}',
  minutes text not null default '' check (char_length(minutes) <= 40000),
  minutes_status text not null default 'none' check (minutes_status in ('none', 'draft', 'submitted', 'approved')),
  minutes_by_name text not null default '',
  minutes_review_note text not null default '',
  minutes_approved_by_name text not null default '',
  minutes_approved_at timestamptz,
  created_by_name text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index meetings_choir_idx on public.meetings (choir_id, starts_at desc);
create trigger meetings_touch before update on public.meetings for each row execute function public._touch_updated_at();

create table public.resolutions (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  resolution_text text not null check (char_length(resolution_text) between 2 and 2000),
  owner_membership_id uuid references public.memberships (id) on delete set null,
  owner_name text not null default '',
  due_date date,
  status text not null default 'open' check (status in ('open', 'in_progress', 'done', 'dropped')),
  created_at timestamptz not null default now()
);

create table public.action_items (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references public.meetings (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  description text not null check (char_length(description) between 2 and 1000),
  assigned_membership_id uuid references public.memberships (id) on delete set null,
  assigned_name text not null default '',
  due_date date,
  status text not null default 'open' check (status in ('open', 'done', 'cancelled')),
  completed_at timestamptz,
  completed_by_name text not null default '',
  created_at timestamptz not null default now()
);

alter table public.meetings enable row level security;
alter table public.resolutions enable row level security;
alter table public.action_items enable row level security;

/** May the caller see this meeting at all? */
create function public._meeting_visible(m public.meetings) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.can_see_choir(m.choir_id) and (
    m.visibility = 'members'
    or public.has_choir_perm(m.choir_id, 'meetings.manage')
    or public.my_membership(m.choir_id) = any (m.attendee_ids))
$$;

create function public._meeting_row(m public.meetings) returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(m) - 'minutes' - 'minutes_review_note' - 'attendee_ids'
    || jsonb_build_object(
      'committee_name', (select name from public.committees where id = m.committee_id),
      'attendees', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'full_name', x.full_name) order by x.full_name) from public.memberships x where x.id = any (m.attendee_ids)), '[]'),
      'sees_minutes', m.minutes_status = 'approved' or public.has_choir_perm(m.choir_id, 'meetings.manage') or public.has_choir_perm(m.choir_id, 'minutes.approve'))
$$;

create function public.meetings_list(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not public.can_see_choir(p_choir) then perform public._deny('You do not have access to this choir.'); end if;
  return jsonb_build_object(
    'meetings', coalesce((select jsonb_agg(public._meeting_row(m) order by m.starts_at desc) from public.meetings m where m.choir_id = p_choir and public._meeting_visible(m)), '[]'),
    'my_actions', coalesce((select jsonb_agg(to_jsonb(a) || jsonb_build_object('meeting_title', mt.title) order by a.due_date nulls last)
      from public.action_items a join public.meetings mt on mt.id = a.meeting_id
      where a.choir_id = p_choir and a.assigned_membership_id = public.my_membership(p_choir) and a.status = 'open'), '[]'),
    'can', jsonb_build_object('manage', public.has_choir_perm(p_choir, 'meetings.manage'), 'approve', public.has_choir_perm(p_choir, 'minutes.approve'),
      'resolutions', public.has_choir_perm(p_choir, 'resolutions.manage')));
end $$;

create function public.meeting_get(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.meetings;
  v_manage boolean;
  v_sees boolean;
begin
  select * into m from public.meetings where id = p_id and choir_id = p_choir;
  if m.id is null or not public._meeting_visible(m) then perform public._invalid('Meeting not found.'); end if;
  v_manage := public.has_choir_perm(p_choir, 'meetings.manage');
  v_sees := m.minutes_status = 'approved' or v_manage or public.has_choir_perm(p_choir, 'minutes.approve');
  return public._meeting_row(m) || jsonb_build_object(
    'minutes', case when v_sees then m.minutes else '' end,
    'minutes_review_note', case when v_sees then m.minutes_review_note else '' end,
    'resolutions', coalesce((select jsonb_agg(to_jsonb(r) order by r.created_at) from public.resolutions r where r.meeting_id = m.id), '[]'),
    'actions', coalesce((select jsonb_agg(to_jsonb(a) order by a.created_at) from public.action_items a
                         where a.meeting_id = m.id and (v_manage or a.assigned_membership_id = public.my_membership(p_choir))), '[]'),
    'can', jsonb_build_object('manage', v_manage, 'approve', public.has_choir_perm(p_choir, 'minutes.approve'), 'resolutions', public.has_choir_perm(p_choir, 'resolutions.manage')),
    'members', case when v_manage or public.has_choir_perm(p_choir, 'resolutions.manage') then coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'full_name', x.full_name) order by x.full_name)
      from public.memberships x where x.choir_id = p_choir and not x.archived and x.status in ('active', 'on_leave', 'inactive')), '[]') else '[]'::jsonb end);
end $$;

create function public.meeting_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  m public.meetings;
  v_title text; v_type text; v_vis text; v_start timestamptz; v_committee uuid;
  v_att uuid[] := '{}';
  v_new uuid[];
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'meetings.manage') then perform public._deny(); end if;
  if p_id is not null then
    select * into m from public.meetings where id = p_id and choir_id = p_choir;
    if m.id is null then perform public._invalid('Meeting not found.'); end if;
    if m.status = 'cancelled' then perform public._invalid('A cancelled meeting can''t be edited.'); end if;
  end if;
  v_title := public._txt(p, 'title', '', 200);
  v_type := coalesce(nullif(p ->> 'meeting_type', ''), 'general');
  v_vis := coalesce(nullif(p ->> 'visibility', ''), 'members');
  if char_length(v_title) < 2 then perform public._invalid('Give the meeting a title.'); end if;
  if v_type not in ('general', 'executive', 'committee', 'emergency', 'other') then perform public._invalid('Unknown meeting type.'); end if;
  if v_vis not in ('members', 'officers') then perform public._invalid('Choose who can see the meeting.'); end if;
  v_start := public._local_ts(public._date(p, 'date', null, 'Date', false), p ->> 'time', c.timezone);
  if coalesce(p ->> 'committee_id', '') <> '' then
    select id into v_committee from public.committees where id::text = p ->> 'committee_id' and choir_id = p_choir;
    if v_committee is null then perform public._invalid('Choose a committee of this choir.'); end if;
  end if;
  if jsonb_typeof(p -> 'attendee_ids') = 'array' then
    select coalesce(array_agg(distinct x.id), '{}') into v_att from jsonb_array_elements_text(p -> 'attendee_ids') t join public.memberships x on x.id::text = t and x.choir_id = p_choir and not x.archived;
    if cardinality(v_att) <> (select count(distinct t) from jsonb_array_elements_text(p -> 'attendee_ids') t) then perform public._invalid('Choose members of this choir.'); end if;
  end if;
  if p_id is null then
    insert into public.meetings (choir_id, organisation_id, title, meeting_type, committee_id, visibility, starts_at, timezone, venue, agenda, attendee_ids, created_by_name)
    values (p_choir, c.organisation_id, v_title, v_type, v_committee, v_vis, v_start, c.timezone, public._txt(p, 'venue', '', 200), public._txt(p, 'agenda', '', 10000), v_att, public._me_name())
    returning * into m;
    v_new := v_att;
  else
    v_new := array(select unnest(v_att) except select unnest(m.attendee_ids));
    update public.meetings set title = v_title, meeting_type = v_type, committee_id = v_committee, visibility = v_vis, starts_at = v_start,
      venue = public._txt(p, 'venue', '', 200), agenda = public._txt(p, 'agenda', '', 10000), attendee_ids = v_att where id = m.id;
  end if;
  perform public._notify(array(select user_id from public.memberships where id = any (v_new) and user_id is not null), p_choir, 'meeting',
    'Meeting: ' || v_title, to_char(v_start at time zone c.timezone, 'Dy DD Mon YYYY, HH24:MI'), format('/app/c/%s/meetings/%s', p_choir, m.id));
  perform public._audit(case when p_id is null then 'meeting.create' else 'meeting.update' end, 'meetings', c.organisation_id, p_choir, 'meeting', m.id::text, v_title,
    case when p_id is null then 'Meeting scheduled' else 'Meeting updated' end);
  return m.id;
end $$;

/** cancel (reason) | hold (after it took place) */
create function public.meeting_set_status(p_choir uuid, p_id uuid, p_action text, p_reason text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.meetings;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
begin
  if not public.has_choir_perm(p_choir, 'meetings.manage') then perform public._deny(); end if;
  select * into m from public.meetings where id = p_id and choir_id = p_choir;
  if m.id is null then perform public._invalid('Meeting not found.'); end if;
  if m.status = 'cancelled' then perform public._invalid('This meeting was cancelled.'); end if;
  if p_action = 'cancel' then
    if v_reason = '' then perform public._invalid('Say why the meeting is cancelled.'); end if;
    if m.status = 'held' then perform public._invalid('This meeting has already been held.'); end if;
    update public.meetings set status = 'cancelled', cancel_reason = v_reason where id = m.id;
    perform public._notify(array(select user_id from public.memberships where id = any (m.attendee_ids) and user_id is not null), p_choir, 'meeting',
      'Cancelled: ' || m.title, '', format('/app/c/%s/meetings/%s', p_choir, m.id), true);
  elsif p_action = 'hold' then
    if m.starts_at > now() then perform public._invalid('This meeting has not taken place yet.'); end if;
    update public.meetings set status = 'held' where id = m.id;
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('meeting.' || p_action, 'meetings', m.organisation_id, p_choir, 'meeting', m.id::text, m.title, format('%s -> %s', m.status, case when p_action = 'cancel' then 'cancelled' else 'held' end), v_reason);
end $$;

/** save | submit (meetings.manage) | approve | return (minutes.approve) | reopen (minutes.approve, reason) */
create function public.meeting_minutes(p_choir uuid, p_id uuid, p_action text, p_content text default null, p_note text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.meetings;
  v_note text := left(btrim(coalesce(p_note, '')), 1000);
  v_content text;
  v_to text;
begin
  select * into m from public.meetings where id = p_id and choir_id = p_choir for update;
  if m.id is null then perform public._invalid('Meeting not found.'); end if;
  if p_action in ('save', 'submit') then
    if not public.has_choir_perm(p_choir, 'meetings.manage') then perform public._deny(); end if;
    if m.status = 'cancelled' then perform public._invalid('This meeting was cancelled.'); end if;
    if m.minutes_status in ('submitted', 'approved') then perform public._invalid('The minutes have been submitted. They must be returned or reopened before they can change.'); end if;
    v_content := coalesce(p_content, m.minutes);
    if char_length(v_content) > 40000 then perform public._invalid('The minutes are too long (40,000 characters at most).'); end if;
    if p_action = 'submit' and char_length(btrim(v_content)) < 10 then perform public._invalid('Write the minutes before submitting them.'); end if;
    v_to := case when p_action = 'submit' then 'submitted' else 'draft' end;
    update public.meetings set minutes = v_content, minutes_status = v_to, minutes_by_name = public._me_name() where id = m.id;
    if p_action = 'submit' then
      perform public._notify(public._holders(p_choir, 'minutes.approve'), p_choir, 'meeting', 'Minutes to approve: ' || m.title, '', format('/app/c/%s/meetings/%s', p_choir, m.id));
    end if;
  elsif p_action in ('approve', 'return') then
    if not public.has_choir_perm(p_choir, 'minutes.approve') then perform public._deny(); end if;
    if m.minutes_status <> 'submitted' then perform public._invalid('The minutes are not waiting for approval.'); end if;
    if p_action = 'return' and v_note = '' then perform public._invalid('Say what should change.'); end if;
    v_to := case when p_action = 'approve' then 'approved' else 'draft' end;
    update public.meetings set minutes_status = v_to, minutes_review_note = v_note,
      minutes_approved_by_name = case when p_action = 'approve' then public._me_name() else minutes_approved_by_name end,
      minutes_approved_at = case when p_action = 'approve' then now() else minutes_approved_at end where id = m.id;
  elsif p_action = 'reopen' then
    if not public.has_choir_perm(p_choir, 'minutes.approve') then perform public._deny(); end if;
    if m.minutes_status <> 'approved' then perform public._invalid('Only approved minutes can be reopened.'); end if;
    if v_note = '' then perform public._invalid('Say why the approved minutes are being reopened.'); end if;
    update public.meetings set minutes_status = 'draft', minutes_review_note = v_note where id = m.id;
    v_to := 'draft';
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('minutes.' || p_action, 'meetings', m.organisation_id, p_choir, 'meeting', m.id::text, m.title, format('Minutes %s -> %s', m.minutes_status, v_to), v_note);
  return jsonb_build_object('minutes_status', v_to);
end $$;

create function public.resolution_save(p_choir uuid, p_meeting uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.meetings;
  r public.resolutions;
  o public.memberships;
  v_text text; v_status text;
begin
  if not public.has_choir_perm(p_choir, 'resolutions.manage') then perform public._deny(); end if;
  select * into m from public.meetings where id = p_meeting and choir_id = p_choir;
  if m.id is null then perform public._invalid('Meeting not found.'); end if;
  if p_id is not null then
    select * into r from public.resolutions where id = p_id and meeting_id = m.id;
    if r.id is null then perform public._invalid('Resolution not found.'); end if;
  end if;
  v_text := public._txt(p, 'resolution_text', coalesce(r.resolution_text, ''), 2000);
  v_status := public._txt(p, 'status', coalesce(r.status, 'open'), 20);
  if char_length(v_text) < 2 then perform public._invalid('Write the resolution.'); end if;
  if v_status not in ('open', 'in_progress', 'done', 'dropped') then perform public._invalid('Unknown status.'); end if;
  if coalesce(p ->> 'owner_membership_id', '') <> '' then
    select * into o from public.memberships where id::text = p ->> 'owner_membership_id' and choir_id = p_choir and not archived;
    if o.id is null then perform public._invalid('Choose a member of this choir.'); end if;
  end if;
  if p_id is null then
    insert into public.resolutions (meeting_id, choir_id, resolution_text, owner_membership_id, owner_name, due_date, status)
    values (m.id, p_choir, v_text, o.id, coalesce(o.full_name, ''), public._date(p, 'due_date', null, 'Due date', false), v_status) returning * into r;
  else
    update public.resolutions set resolution_text = v_text, owner_membership_id = o.id, owner_name = coalesce(o.full_name, ''),
      due_date = public._date(p, 'due_date', r.due_date, 'Due date', false), status = v_status where id = r.id;
  end if;
  perform public._audit('resolution.save', 'meetings', m.organisation_id, p_choir, 'resolution', r.id::text, left(v_text, 100), 'Resolution recorded');
  return r.id;
end $$;

/** Managers create and edit action items; the person assigned can mark their own done. */
create function public.action_save(p_choir uuid, p_meeting uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  m public.meetings;
  a public.action_items;
  who public.memberships;
  v_manage boolean := public.has_choir_perm(p_choir, 'meetings.manage');
  v_status text;
begin
  select * into m from public.meetings where id = p_meeting and choir_id = p_choir;
  if m.id is null then perform public._invalid('Meeting not found.'); end if;
  if p_id is not null then
    select * into a from public.action_items where id = p_id and meeting_id = m.id;
    if a.id is null then perform public._invalid('Task not found.'); end if;
  end if;
  if not v_manage then
    -- The person assigned may only change the status of their own task.
    if a.id is null or a.assigned_membership_id is distinct from public.my_membership(p_choir) then perform public._deny(); end if;
    if a.status = 'cancelled' then perform public._invalid('This task was cancelled.'); end if;
    v_status := coalesce(nullif(p ->> 'status', ''), a.status);
    if v_status not in ('open', 'done') then perform public._invalid('Mark the task done or open.'); end if;
    update public.action_items set status = v_status, completed_at = case when v_status = 'done' then now() end,
      completed_by_name = case when v_status = 'done' then public._me_name() else '' end where id = a.id;
    return a.id;
  end if;
  v_status := coalesce(nullif(p ->> 'status', ''), coalesce(a.status, 'open'));
  if v_status not in ('open', 'done', 'cancelled') then perform public._invalid('Unknown status.'); end if;
  if char_length(public._txt(p, 'description', coalesce(a.description, ''), 1000)) < 2 then perform public._invalid('Describe the task.'); end if;
  if coalesce(p ->> 'assigned_membership_id', '') <> '' then
    select * into who from public.memberships where id::text = p ->> 'assigned_membership_id' and choir_id = p_choir and not archived;
    if who.id is null then perform public._invalid('Choose a member of this choir.'); end if;
  end if;
  if p_id is null then
    insert into public.action_items (meeting_id, choir_id, description, assigned_membership_id, assigned_name, due_date, status)
    values (m.id, p_choir, public._txt(p, 'description', '', 1000), who.id, coalesce(who.full_name, ''), public._date(p, 'due_date', null, 'Due date', false), v_status)
    returning * into a;
    if who.user_id is not null then
      perform public._notify(array[who.user_id], p_choir, 'meeting', 'Task for you: ' || left(a.description, 120), 'From ' || m.title, format('/app/c/%s/meetings/%s', p_choir, m.id));
    end if;
  else
    update public.action_items set description = public._txt(p, 'description', a.description, 1000), assigned_membership_id = who.id, assigned_name = coalesce(who.full_name, ''),
      due_date = public._date(p, 'due_date', a.due_date, 'Due date', false), status = v_status,
      completed_at = case when v_status = 'done' and a.status <> 'done' then now() when v_status <> 'done' then null else a.completed_at end,
      completed_by_name = case when v_status = 'done' and a.status <> 'done' then public._me_name() when v_status <> 'done' then '' else a.completed_by_name end
    where id = a.id;
  end if;
  return a.id;
end $$;

-- ---------------------------------------------------------------------------------------
-- Documents
-- ---------------------------------------------------------------------------------------

create table public.documents (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  title text not null check (char_length(title) between 2 and 200),
  category text not null check (category in ('Constitution and rules', 'Minutes', 'Finance', 'Music', 'Welfare', 'Forms', 'Letters', 'Reports', 'Other')),
  description text not null default '' check (char_length(description) <= 1000),
  confidentiality text not null default 'officers' check (confidentiality in ('members', 'officers', 'restricted')),
  allowed_role_ids uuid[] not null default '{}',
  allowed_user_ids uuid[] not null default '{}',
  status text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  current_version int not null default 0,
  created_by uuid,
  created_by_name text not null default '',
  published_by_name text not null default '',
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index documents_choir_idx on public.documents (choir_id);
create trigger documents_touch before update on public.documents for each row execute function public._touch_updated_at();

create table public.document_versions (
  id uuid primary key default gen_random_uuid(),
  document_id uuid not null references public.documents (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  version_number int not null,
  file_name text not null default '',
  storage_path text not null,
  mime_type text not null default '',
  size_bytes bigint not null default 0,
  checksum text not null default '',
  note text not null default '' check (char_length(note) <= 300),
  uploaded_by_name text not null default '',
  created_at timestamptz not null default now(),
  unique (document_id, version_number)
);

alter table public.documents enable row level security;
alter table public.document_versions enable row level security;

/** Named on a restricted document: one of its roles (held in this choir) or the person themselves. */
create function public._doc_named(d public.documents) returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() = any (d.allowed_user_ids)
      or exists (select 1 from public.my_grants() g where g.role_id = any (d.allowed_role_ids)
                 and (g.is_super or (g.scope = 'choir' and g.choir_id = d.choir_id) or (g.scope = 'organisation' and g.organisation_id = d.organisation_id)))
$$;

/** May the caller see that the document exists? */
create function public._doc_sees(d public.documents) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.can_see_choir(d.choir_id) and (
    public.has_choir_perm(d.choir_id, 'documents.upload') or public.has_choir_perm(d.choir_id, 'documents.approve')
    or (d.status = 'published' and (
      d.confidentiality = 'members'
      or (d.confidentiality = 'officers' and public.has_choir_perm(d.choir_id, 'documents.view'))
      or (d.confidentiality = 'restricted' and (public._doc_named(d) or public.has_choir_perm(d.choir_id, 'documents.manage_access'))))))
$$;

/** May the caller open its files? */
create function public._doc_opens(d public.documents) returns boolean
language sql stable security definer set search_path = '' as $$
  select public._doc_sees(d) and case d.confidentiality
    when 'members' then true
    when 'officers' then public.has_choir_perm(d.choir_id, 'documents.download') or (d.status <> 'published' and public.has_choir_perm(d.choir_id, 'documents.upload'))
    else public._doc_named(d) end
$$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('choir-documents', 'choir-documents', false, 26214400,
  array['application/pdf', 'image/png', 'image/jpeg', 'text/plain', 'text/csv', 'application/msword',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

/** Upload path docs/<choir>/<document>/<anything>: documents.upload, document not archived; restricted: named or its creator. */
create function public.can_upload_document_file(p_path text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  d public.documents;
begin
  if split_part(p_path, '/', 1) <> 'docs' then return false; end if;
  begin
    select * into d from public.documents where id = split_part(p_path, '/', 3)::uuid and choir_id = split_part(p_path, '/', 2)::uuid;
  exception when others then
    return false;
  end;
  return d.id is not null and d.status <> 'archived' and public.has_choir_perm(d.choir_id, 'documents.upload')
     and (d.confidentiality <> 'restricted' or public._doc_named(d) or d.created_by = auth.uid());
end $$;

create policy choir_documents_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'choir-documents' and public.can_upload_document_file(name));
create policy choir_documents_read on storage.objects for select to authenticated
  using (bucket_id = 'choir-documents' and public.may_read_file(bucket_id, name));

create function public.documents_list(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not public.can_see_choir(p_choir) then perform public._deny('You do not have access to this choir.'); end if;
  return jsonb_build_object(
    'documents', coalesce((select jsonb_agg(to_jsonb(d) - 'allowed_role_ids' - 'allowed_user_ids' || jsonb_build_object('can_open', public._doc_opens(d)) order by d.category, d.title)
                           from public.documents d where d.choir_id = p_choir and public._doc_sees(d)), '[]'),
    'can', jsonb_build_object('upload', public.has_choir_perm(p_choir, 'documents.upload'), 'approve', public.has_choir_perm(p_choir, 'documents.approve'),
      'manage_access', public.has_choir_perm(p_choir, 'documents.manage_access')));
end $$;

create function public.document_get(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  d public.documents;
  v_access boolean;
begin
  select * into d from public.documents where id = p_id and choir_id = p_choir;
  if d.id is null or not public._doc_sees(d) then perform public._invalid('Document not found.'); end if;
  v_access := public.has_choir_perm(p_choir, 'documents.manage_access');
  return to_jsonb(d) - 'allowed_role_ids' - 'allowed_user_ids' || jsonb_build_object(
    'can_open', public._doc_opens(d),
    'versions', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'version_number', v.version_number, 'file_name', v.file_name, 'size_bytes', v.size_bytes,
        'mime_type', v.mime_type, 'note', v.note, 'uploaded_by_name', v.uploaded_by_name, 'created_at', v.created_at) order by v.version_number desc)
      from public.document_versions v where v.document_id = d.id), '[]'),
    'access', case when v_access then jsonb_build_object(
        'roles', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name)) from public.roles r where r.id = any (d.allowed_role_ids)), '[]'),
        'people', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', coalesce(nullif(p.full_name, ''), p.email), 'email', p.email)) from public.profiles p where p.id = any (d.allowed_user_ids)), '[]'),
        'role_options', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name) order by r.is_system desc, r.name) from public.roles r
                                  where r.status = 'active' and r.scope_level = 'choir' and (r.is_system or r.choir_id = p_choir)), '[]'))
      else null end,
    'can', jsonb_build_object('upload', public.has_choir_perm(p_choir, 'documents.upload') and d.status <> 'archived'
                                         and (d.confidentiality <> 'restricted' or public._doc_named(d) or d.created_by = v_uid),
      'approve', public.has_choir_perm(p_choir, 'documents.approve'), 'manage_access', v_access));
end $$;

create function public.document_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  d public.documents;
  v_title text; v_cat text; v_conf text;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'documents.upload') then perform public._deny(); end if;
  if p_id is not null then
    select * into d from public.documents where id = p_id and choir_id = p_choir;
    if d.id is null or not public._doc_sees(d) then perform public._invalid('Document not found.'); end if;
    if d.status = 'archived' then perform public._invalid('This document is archived.'); end if;
  end if;
  v_title := public._txt(p, 'title', coalesce(d.title, ''), 200);
  v_cat := public._txt(p, 'category', coalesce(d.category, ''), 40);
  v_conf := coalesce(nullif(p ->> 'confidentiality', ''), d.confidentiality, 'officers');
  if char_length(v_title) < 2 then perform public._invalid('Give the document a title.'); end if;
  if v_cat not in ('Constitution and rules', 'Minutes', 'Finance', 'Music', 'Welfare', 'Forms', 'Letters', 'Reports', 'Other') then perform public._invalid('Choose a category from the list.'); end if;
  if v_conf not in ('members', 'officers', 'restricted') then perform public._invalid('Choose who may open the document.'); end if;
  -- Changing who may open a document is an access decision.
  if v_conf is distinct from coalesce(d.confidentiality, 'officers') and not public.has_choir_perm(p_choir, 'documents.manage_access') and (p_id is not null or v_conf = 'restricted') then
    perform public._deny('Only someone who manages document access can change who may open it.');
  end if;
  if p_id is null then
    insert into public.documents (choir_id, organisation_id, title, category, description, confidentiality, allowed_user_ids, created_by, created_by_name)
    values (p_choir, c.organisation_id, v_title, v_cat, public._txt(p, 'description', '', 1000), v_conf,
            case when v_conf = 'restricted' then array[v_uid] else '{}'::uuid[] end, v_uid, public._me_name())
    returning * into d;
  else
    update public.documents set title = v_title, category = v_cat, description = public._txt(p, 'description', d.description, 1000), confidentiality = v_conf where id = d.id;
  end if;
  perform public._audit(case when p_id is null then 'document.create' else 'document.update' end, 'documents', c.organisation_id, p_choir, 'document', d.id::text, v_title,
    case when p_id is null then format('Document added (%s)', v_conf) else 'Document details changed' end);
  return d.id;
end $$;

/** Registers a file just uploaded to choir-documents/docs/<choir>/<document>/... as the next version. */
create function public.document_version_add(p_choir uuid, p_id uuid, p jsonb) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  d public.documents;
  o record;
  v_path text := coalesce(p ->> 'storage_path', '');
  v_n int;
begin
  select * into d from public.documents where id = p_id and choir_id = p_choir for update;
  if d.id is null or not public._doc_sees(d) then perform public._invalid('Document not found.'); end if;
  if not public.can_upload_document_file(v_path) or split_part(v_path, '/', 3) <> d.id::text then perform public._deny('You cannot add files to this document.'); end if;
  select so.name, so.metadata into o from storage.objects so where so.bucket_id = 'choir-documents' and so.name = v_path;
  if o.name is null then perform public._invalid('The upload did not finish. Try again.'); end if;
  if coalesce(p ->> 'checksum', '') <> '' and exists (select 1 from public.document_versions where document_id = d.id and checksum = p ->> 'checksum') then
    perform public._invalid('This exact file is already one of the document''s versions.');
  end if;
  v_n := d.current_version + 1;
  insert into public.document_versions (document_id, choir_id, version_number, file_name, storage_path, mime_type, size_bytes, checksum, note, uploaded_by_name)
  values (d.id, p_choir, v_n, left(coalesce(p ->> 'file_name', ''), 255), v_path, coalesce(o.metadata ->> 'mimetype', ''), coalesce((o.metadata ->> 'size')::bigint, 0),
          left(coalesce(p ->> 'checksum', ''), 80), public._txt(p, 'note', '', 300), public._me_name());
  update public.documents set current_version = v_n where id = d.id;
  perform public._audit('document.version', 'documents', d.organisation_id, p_choir, 'document', d.id::text, d.title, format('Version %s uploaded', v_n));
  return v_n;
end $$;

/** publish | archive | restore (documents.approve) */
create function public.document_set_status(p_choir uuid, p_id uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  d public.documents;
  v_to text;
begin
  if not public.has_choir_perm(p_choir, 'documents.approve') then perform public._deny(); end if;
  select * into d from public.documents where id = p_id and choir_id = p_choir;
  if d.id is null then perform public._invalid('Document not found.'); end if;
  if p_action = 'publish' then
    if d.status <> 'draft' then perform public._invalid('This document is not a draft.'); end if;
    if d.current_version = 0 then perform public._invalid('Upload the file before publishing.'); end if;
    v_to := 'published';
    update public.documents set status = 'published', published_at = now(), published_by_name = public._me_name() where id = d.id;
    if d.confidentiality = 'members' then
      perform public._notify(public._audience(p_choir), p_choir, 'document', 'New document: ' || d.title, d.category, format('/app/c/%s/documents/%s', p_choir, d.id));
    end if;
  elsif p_action = 'archive' then
    if d.status = 'archived' then perform public._invalid('Already archived.'); end if;
    v_to := 'archived';
    update public.documents set status = 'archived' where id = d.id;
  elsif p_action = 'restore' then
    if d.status <> 'archived' then perform public._invalid('This document is not archived.'); end if;
    v_to := case when d.published_at is not null then 'published' else 'draft' end;
    update public.documents set status = v_to where id = d.id;
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('document.' || p_action, 'documents', d.organisation_id, p_choir, 'document', d.id::text, d.title, format('%s -> %s', d.status, v_to));
  return jsonb_build_object('status', v_to);
end $$;

/** Who may open a restricted document: choir roles and named people (by email). documents.manage_access. */
create function public.document_set_access(p_choir uuid, p_id uuid, p_role_ids uuid[], p_emails text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  d public.documents;
  v_roles uuid[]; v_users uuid[];
  v_missing text;
begin
  if not public.has_choir_perm(p_choir, 'documents.manage_access') then perform public._deny(); end if;
  select * into d from public.documents where id = p_id and choir_id = p_choir;
  if d.id is null then perform public._invalid('Document not found.'); end if;
  if d.confidentiality <> 'restricted' then perform public._invalid('Make the document restricted first.'); end if;
  select coalesce(array_agg(r.id), '{}') into v_roles from public.roles r
  where r.id = any (coalesce(p_role_ids, '{}')) and r.status = 'active' and r.scope_level = 'choir' and (r.is_system or r.choir_id = p_choir);
  if cardinality(v_roles) <> cardinality(array(select distinct unnest(coalesce(p_role_ids, '{}')))) then perform public._invalid('Choose roles of this choir.'); end if;
  select string_agg(e, ', ') into v_missing from unnest(coalesce(p_emails, '{}')) e
  where btrim(e) <> '' and not exists (select 1 from public.profiles p where lower(p.email) = lower(btrim(e)));
  if v_missing is not null then perform public._invalid('No account for: ' || v_missing || '. Each person must already have an account.'); end if;
  select coalesce(array_agg(distinct p.id), '{}') into v_users from public.profiles p where lower(p.email) in (select lower(btrim(e)) from unnest(coalesce(p_emails, '{}')) e);
  update public.documents set allowed_role_ids = v_roles, allowed_user_ids = v_users where id = d.id;
  perform public._audit('document.access', 'documents', d.organisation_id, p_choir, 'document', d.id::text, d.title,
    format('Access set: %s roles, %s people', cardinality(v_roles), cardinality(v_users)));
end $$;

/** Opens one version (latest when p_version null): checked every time; restricted openings and refusals audited. */
create function public.document_open(p_choir uuid, p_id uuid, p_version uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  d public.documents;
  v public.document_versions;
  v_ok boolean;
begin
  select * into d from public.documents where id = p_id and choir_id = p_choir;
  if d.id is null or not public._doc_sees(d) then perform public._invalid('Document not found.'); end if;
  v_ok := public._doc_opens(d);
  if d.confidentiality = 'restricted' then
    perform public._audit('document.open_restricted', 'documents', d.organisation_id, p_choir, 'document', d.id::text, d.title, 'Restricted document opened', '', '{}',
      case when v_ok then 'success' else 'denied' end);
  end if;
  if not v_ok then return jsonb_build_object('denied', true); end if;
  select * into v from public.document_versions where document_id = d.id and (p_version is null or id = p_version) order by version_number desc limit 1;
  if v.id is null then perform public._invalid('This document has no file yet.'); end if;
  delete from public.file_open_grants where expires_at < now() - interval '1 hour';
  insert into public.file_open_grants (user_id, bucket, path, expires_at) values (v_uid, 'choir-documents', v.storage_path, now() + interval '2 minutes');
  return jsonb_build_object('bucket', 'choir-documents', 'path', v.storage_path, 'file_name', v.file_name);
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

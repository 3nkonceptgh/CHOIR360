-- CHOIR360 Phase 5a: in-app notifications and announcements.
--
-- Notifications: one row per recipient. A notice never carries sensitive detail (no reasons,
-- amounts or welfare matters): it names the thing and links to it, and the page it links to
-- does its own permission check. People switch off kinds they don't want; a critical notice
-- ignores that. Sending a notice never fails the action that caused it.
-- Events, programmes and applications send notices through triggers, so their actions stay
-- exactly as tested.
--
-- Announcements: officers write and publish; members read what is aimed at them (the whole
-- choir, their section, or a committee they sit on).
--   draft -> published (now or at a set time) -> archived; "show until" hides it by itself.
-- A section-limited role may write and publish only to its own sections. An announcement can
-- ask for an acknowledgement; officers then see who has confirmed.

-- ---------------------------------------------------------------------------------------
-- Notifications
-- ---------------------------------------------------------------------------------------

create table public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles (id) on delete cascade,
  choir_id uuid references public.choirs (id) on delete cascade,
  choir_name text not null default '',
  kind text not null,
  title text not null,
  body text not null default '',
  link text not null default '',
  critical boolean not null default false,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index notifications_user_idx on public.notifications (user_id, created_at desc);

create table public.notification_prefs (
  user_id uuid primary key references public.profiles (id) on delete cascade,
  muted_kinds text[] not null default '{}'
);

alter table public.notifications enable row level security;
alter table public.notification_prefs enable row level security;
grant select on public.notifications, public.notification_prefs to authenticated;
create policy notifications_read on public.notifications for select to authenticated using (user_id = (select auth.uid()));
create policy notification_prefs_read on public.notification_prefs for select to authenticated using (user_id = (select auth.uid()));

/** Sends a notice to these people (never to the caller), skipping mutes unless critical. Never raises. */
create function public._notify(p_users uuid[], p_choir uuid, p_kind text, p_title text, p_body text default '', p_link text default '', p_critical boolean default false)
returns int language plpgsql security definer set search_path = '' as $$
declare
  v_n int;
begin
  insert into public.notifications (user_id, choir_id, choir_name, kind, title, body, link, critical)
  select p.id, p_choir, coalesce((select name from public.choirs where id = p_choir), ''), p_kind, left(p_title, 200), left(coalesce(p_body, ''), 500),
         coalesce(p_link, ''), p_critical
  from public.profiles p
  where p.id = any (coalesce(p_users, '{}')) and p.status = 'active' and p.id is distinct from auth.uid()
    and (p_critical or not exists (select 1 from public.notification_prefs np where np.user_id = p.id and p_kind = any (np.muted_kinds)));
  get diagnostics v_n = row_count;
  return v_n;
exception when others then
  raise warning 'notify failed (%): %', p_kind, sqlerrm;
  return 0;
end $$;

/** Logins of a choir's active members, optionally only some sections and/or committees. */
create function public._audience(p_choir uuid, p_sections uuid[] default '{}', p_committees uuid[] default '{}') returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct m.user_id), '{}')
  from public.memberships m
  where m.choir_id = p_choir and not m.archived and m.status = 'active' and m.user_id is not null
    and ((cardinality(coalesce(p_sections, '{}')) = 0 and cardinality(coalesce(p_committees, '{}')) = 0)
         or m.section_id = any (coalesce(p_sections, '{}'))
         or exists (select 1 from public.committee_members cm where cm.membership_id = m.id and cm.status = 'serving' and cm.committee_id = any (coalesce(p_committees, '{}'))))
$$;

/** Everyone holding a permission across the whole choir through a choir role. */
create function public._holders(p_choir uuid, p_key text) returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct a.user_id), '{}')
  from public.role_assignments a
  join public.roles r on r.id = a.role_id and r.status = 'active'
  join public.role_permissions rp on rp.role_id = r.id and rp.permission_key = p_key
  where a.scope = 'choir' and a.choir_id = p_choir and a.section_id is null and a.status = 'active'
    and (a.valid_from is null or a.valid_from <= current_date) and (a.valid_until is null or a.valid_until >= current_date)
$$;

/** Unread count for the bell. */
create function public.notifications_unread() returns int
language sql stable security definer set search_path = '' as $$
  select count(*)::int from public.notifications where user_id = auth.uid() and read_at is null
$$;

/** Mark some (p_ids) or all (p_ids null) of my notices as read. */
create function public.notifications_mark_read(p_ids bigint[] default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  update public.notifications set read_at = now() where user_id = v_uid and read_at is null and (p_ids is null or id = any (p_ids));
end $$;

create function public.notification_prefs_save(p_muted text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_muted text[];
begin
  select coalesce(array_agg(distinct k), '{}') into v_muted from unnest(coalesce(p_muted, '{}')) k
  where k in ('event', 'programme', 'announcement', 'attendance', 'meeting', 'document', 'membership', 'finance', 'welfare', 'items', 'booking');
  insert into public.notification_prefs (user_id, muted_kinds) values (v_uid, v_muted)
  on conflict (user_id) do update set muted_kinds = excluded.muted_kinds;
end $$;

-- ---------------------------------------------------------------------------------------
-- Notices from earlier phases (triggers)
-- ---------------------------------------------------------------------------------------

/** Events published or cancelled: one notice per change, series grouped. */
create function public._events_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  r record;
begin
  for r in
    select n.choir_id, n.status, coalesce(n.series_id, n.id) as grp, count(*) as how_many,
           (array_agg(n.id order by n.starts_at))[1] as first_id, (array_agg(n.title order by n.starts_at))[1] as title,
           (array_agg(n.starts_at order by n.starts_at))[1] as starts_at, (array_agg(n.timezone order by n.starts_at))[1] as tz,
           (array_agg(n.venue order by n.starts_at))[1] as venue, (array_agg(n.target_section_ids order by n.starts_at))[1] as sections
    from new_rows n join old_rows o on o.id = n.id
    where n.status in ('published', 'cancelled') and o.status is distinct from n.status
    group by n.choir_id, n.status, coalesce(n.series_id, n.id)
  loop
    perform public._notify(public._audience(r.choir_id, r.sections), r.choir_id, 'event',
      case when r.status = 'published' then 'New event: ' else 'Cancelled: ' end || r.title
        || case when r.how_many > 1 then format(' and %s more in the series', r.how_many - 1) else '' end,
      to_char(r.starts_at at time zone r.tz, 'Dy DD Mon YYYY, HH24:MI') || case when r.venue <> '' then ', ' || r.venue else '' end,
      format('/app/c/%s/calendar/%s', r.choir_id, r.first_id), r.status = 'cancelled');
  end loop;
  return null;
end $$;
create trigger events_notify after update on public.events
  referencing new table as new_rows old table as old_rows
  for each statement execute function public._events_notify();

/** Programmes published: tell the members the event is for. */
create function public._programmes_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  e public.events;
begin
  if new.status = 'published' and old.status is distinct from 'published' then
    select * into e from public.events where id = new.event_id;
    perform public._notify(public._audience(new.choir_id, e.target_section_ids), new.choir_id, 'programme',
      'Music programme: ' || new.title, to_char(e.starts_at at time zone e.timezone, 'Dy DD Mon YYYY, HH24:MI'),
      format('/app/c/%s/programmes/%s', new.choir_id, new.id));
  end if;
  return null;
end $$;
create trigger programmes_notify after update on public.programmes for each row execute function public._programmes_notify();

/** Applications: reviewers hear of new ones; applicants hear the decision. */
create function public._applications_notify() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_choir text;
begin
  select name into v_choir from public.choirs where id = new.choir_id;
  if tg_op = 'INSERT' or (new.status = 'submitted' and old.status is distinct from 'submitted') then
    perform public._notify(public._holders(new.choir_id, 'members.approve'), new.choir_id, 'membership',
      'New membership application', new.full_name, format('/app/c/%s/applications', new.choir_id));
  elsif new.status in ('approved', 'rejected', 'changes_requested') and old.status is distinct from new.status then
    perform public._notify(array[new.user_id], new.choir_id, 'membership',
      case new.status when 'approved' then 'Welcome to ' || v_choir
                      when 'rejected' then 'Your application to ' || v_choir || ' was not accepted'
                      else v_choir || ' asked for a change to your application' end,
      case when new.status = 'approved' then 'Your membership has been confirmed.' else 'Open the application to see the note.' end,
      case when new.status = 'approved' then format('/app/c/%s', new.choir_id) else format('/app/join/%s', new.choir_id) end);
  end if;
  return null;
end $$;
create trigger applications_notify after insert or update on public.membership_applications for each row execute function public._applications_notify();

-- ---------------------------------------------------------------------------------------
-- Announcements
-- ---------------------------------------------------------------------------------------

create table public.announcements (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  title text not null check (char_length(title) between 2 and 200),
  body text not null default '' check (char_length(body) <= 10000),
  priority text not null default 'normal' check (priority in ('normal', 'critical')),
  requires_ack boolean not null default false,
  target_section_ids uuid[] not null default '{}',
  target_committee_ids uuid[] not null default '{}',
  status text not null default 'draft' check (status in ('draft', 'published', 'archived')),
  publish_at timestamptz,
  expire_on date,
  notified boolean not null default false,
  created_by uuid,
  created_by_name text not null default '',
  published_by_name text not null default '',
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index announcements_choir_idx on public.announcements (choir_id, status);
create trigger announcements_touch before update on public.announcements for each row execute function public._touch_updated_at();

create table public.announcement_acks (
  id uuid primary key default gen_random_uuid(),
  announcement_id uuid not null references public.announcements (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  member_name text not null default '',
  acknowledged_at timestamptz not null default now(),
  unique (announcement_id, user_id)
);

/** Is this announcement aimed at the caller (whole choir, their section, or a committee they sit on)? */
create function public._announcement_aimed_at_me(p_choir uuid, p_sections uuid[], p_committees uuid[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select (cardinality(p_sections) = 0 and cardinality(p_committees) = 0)
      or exists (select 1 from public.memberships m where m.id = public.my_membership(p_choir) and m.section_id = any (p_sections))
      or exists (select 1 from public.committee_members cm where cm.membership_id = public.my_membership(p_choir) and cm.status = 'serving' and cm.committee_id = any (p_committees))
$$;

/** Officers (any announcement permission, whole choir or section) see every state. */
create function public.can_see_announcement(p_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.announcements a
    where a.id = p_id and public.can_see_choir(a.choir_id) and (
      public.choir_perms(a.choir_id) && array['announcements.create', 'announcements.publish']
      or exists (select 1 from jsonb_each(public.choir_section_perms(a.choir_id)) sp(sec, keys)
                 where (keys ? 'announcements.create' or keys ? 'announcements.publish') and sec::uuid = any (a.target_section_ids))
      or (a.status = 'published' and (a.publish_at is null or a.publish_at <= now())
          and (a.expire_on is null or a.expire_on >= (now() at time zone coalesce((select timezone from public.choirs where id = a.choir_id), 'Africa/Accra'))::date)
          and public._announcement_aimed_at_me(a.choir_id, a.target_section_ids, a.target_committee_ids))))
$$;

alter table public.announcements enable row level security;
alter table public.announcement_acks enable row level security;
grant select on public.announcements, public.announcement_acks to authenticated;
create policy announcements_read on public.announcements for select to authenticated using (public.can_see_announcement(id));
create policy announcement_acks_read on public.announcement_acks for select to authenticated using (
  user_id = (select auth.uid()) or public.choir_perms(choir_id) && array['announcements.create', 'announcements.publish']
);

/** May act with this permission on an announcement aimed at these sections (whole choir, or only own sections). */
create function public._may_announce(p_choir uuid, p_key text, p_sections uuid[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.has_choir_perm(p_choir, p_key)
      or (cardinality(p_sections) > 0 and not exists (select 1 from unnest(p_sections) s where not public.has_choir_perm(p_choir, p_key, s)))
$$;

/** Sends the notices of a published announcement once it is due. */
create function public._announcement_send(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  a public.announcements;
begin
  select * into a from public.announcements where id = p_id for update;
  if a.status <> 'published' or a.notified or (a.publish_at is not null and a.publish_at > now()) then return; end if;
  perform public._notify(public._audience(a.choir_id, a.target_section_ids, a.target_committee_ids), a.choir_id, 'announcement',
    case when a.priority = 'critical' then 'Important: ' else 'Announcement: ' end || a.title, '',
    format('/app/c/%s/announcements', a.choir_id), a.priority = 'critical');
  update public.announcements set notified = true where id = a.id;
end $$;

/** Scheduled announcements have no timer: their notices go out the first time anyone in the choir opens announcements after the time. */
create function public.announcements_send_due(p_choir uuid) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v_n int := 0;
begin
  if not public.can_see_choir(p_choir) then return 0; end if;
  for r in select id from public.announcements where choir_id = p_choir and status = 'published' and not notified and publish_at <= now() loop
    perform public._announcement_send(r.id);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create function public.announcement_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  a public.announcements;
  v_sections uuid[] := '{}';
  v_committees uuid[] := '{}';
  v_title text; v_priority text; v_publish timestamptz; v_expire date;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.can_see_choir(p_choir) then perform public._deny(); end if;
  if p_id is not null then
    select * into a from public.announcements where id = p_id and choir_id = p_choir;
    if a.id is null then perform public._invalid('Announcement not found.'); end if;
    if a.status <> 'draft' then perform public._invalid('Only a draft can be edited. Withdraw the announcement to change it.'); end if;
    if not public._may_announce(p_choir, 'announcements.create', a.target_section_ids) then perform public._deny(); end if;
  end if;
  if jsonb_typeof(p -> 'target_section_ids') = 'array' then
    select coalesce(array_agg(distinct s.id), '{}') into v_sections from jsonb_array_elements_text(p -> 'target_section_ids') t join public.sections s on s.id::text = t and s.choir_id = p_choir;
    if cardinality(v_sections) <> (select count(distinct t) from jsonb_array_elements_text(p -> 'target_section_ids') t) then perform public._invalid('Choose sections of this choir.'); end if;
  end if;
  if jsonb_typeof(p -> 'target_committee_ids') = 'array' then
    select coalesce(array_agg(distinct x.id), '{}') into v_committees from jsonb_array_elements_text(p -> 'target_committee_ids') t join public.committees x on x.id::text = t and x.choir_id = p_choir and x.status = 'active';
    if cardinality(v_committees) <> (select count(distinct t) from jsonb_array_elements_text(p -> 'target_committee_ids') t) then perform public._invalid('Choose active committees of this choir.'); end if;
  end if;
  if not public._may_announce(p_choir, 'announcements.create', v_sections) or (cardinality(v_committees) > 0 and not public.has_choir_perm(p_choir, 'announcements.create')) then
    perform public._deny(case when public.choir_section_perms(p_choir) <> '{}'::jsonb then 'Your role covers announcements to your own section only.' else 'You do not have permission to do that.' end);
  end if;
  v_title := public._txt(p, 'title', '', 200);
  v_priority := coalesce(nullif(p ->> 'priority', ''), 'normal');
  if char_length(v_title) < 2 then perform public._invalid('Give the announcement a title.'); end if;
  if v_priority not in ('normal', 'critical') then perform public._invalid('Unknown priority.'); end if;
  if coalesce(p ->> 'publish_at', '') <> '' then
    begin
      v_publish := (p ->> 'publish_at')::timestamp at time zone c.timezone;
    exception when others then perform public._invalid('The publishing time is not valid.');
    end;
  end if;
  v_expire := public._date(p, 'expire_on', null, 'Show until', false);
  if v_expire is not null and v_expire < (now() at time zone c.timezone)::date then perform public._invalid('The "show until" date has already passed.'); end if;
  if p_id is null then
    insert into public.announcements (choir_id, organisation_id, title, body, priority, requires_ack, target_section_ids, target_committee_ids, publish_at, expire_on, created_by, created_by_name)
    values (p_choir, c.organisation_id, v_title, public._txt(p, 'body', '', 10000), v_priority, coalesce((p ->> 'requires_ack')::boolean, false),
            v_sections, v_committees, v_publish, v_expire, v_uid, public._me_name())
    returning * into a;
  else
    update public.announcements set title = v_title, body = public._txt(p, 'body', '', 10000), priority = v_priority,
      requires_ack = coalesce((p ->> 'requires_ack')::boolean, false), target_section_ids = v_sections, target_committee_ids = v_committees,
      publish_at = v_publish, expire_on = v_expire
    where id = a.id;
  end if;
  perform public._audit(case when p_id is null then 'announcement.create' else 'announcement.update' end, 'announcements', c.organisation_id, p_choir, 'announcement', a.id::text, v_title,
    case when p_id is null then 'Announcement drafted' else 'Announcement edited' end);
  return a.id;
exception when invalid_text_representation then
  perform public._invalid('Please check the values entered.');
end $$;

/** publish | withdraw | archive */
create function public.announcement_set_status(p_choir uuid, p_id uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.announcements;
  v_to text;
begin
  select * into a from public.announcements where id = p_id and choir_id = p_choir;
  if a.id is null or not public.can_see_announcement(p_id) then perform public._invalid('Announcement not found.'); end if;
  if not public._may_announce(p_choir, 'announcements.publish', a.target_section_ids)
     or (cardinality(a.target_committee_ids) > 0 and not public.has_choir_perm(p_choir, 'announcements.publish')) then
    perform public._deny();
  end if;
  if p_action = 'publish' then
    if a.status <> 'draft' then perform public._invalid('This announcement is already published.'); end if;
    if a.expire_on is not null and a.expire_on < (now() at time zone (select timezone from public.choirs where id = p_choir))::date then
      perform public._invalid('Its "show until" date has already passed.');
    end if;
    update public.announcements set status = 'published', published_at = now(), published_by_name = public._me_name(), notified = false where id = a.id;
    perform public._announcement_send(a.id);
    v_to := 'published';
  elsif p_action = 'withdraw' then
    if a.status <> 'published' then perform public._invalid('Only a published announcement can be withdrawn.'); end if;
    update public.announcements set status = 'draft' where id = a.id;
    v_to := 'draft';
  elsif p_action = 'archive' then
    if a.status = 'archived' then perform public._invalid('Already archived.'); end if;
    update public.announcements set status = 'archived' where id = a.id;
    v_to := 'archived';
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('announcement.' || p_action, 'announcements', a.organisation_id, p_choir, 'announcement', a.id::text, a.title, format('%s -> %s', a.status, v_to));
  return jsonb_build_object('status', v_to);
end $$;

create function public.announcement_ack(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.announcements;
begin
  select * into a from public.announcements where id = p_id and choir_id = p_choir;
  if a.id is null or a.status <> 'published' or not public.can_see_announcement(p_id)
     or not public._announcement_aimed_at_me(p_choir, a.target_section_ids, a.target_committee_ids) then
    perform public._invalid('Announcement not found.');
  end if;
  if not a.requires_ack then perform public._invalid('This announcement does not ask for an acknowledgement.'); end if;
  insert into public.announcement_acks (announcement_id, choir_id, user_id, member_name) values (a.id, p_choir, v_uid, public._me_name())
  on conflict (announcement_id, user_id) do nothing;
end $$;

/** Who the announcement is for, and who has acknowledged (officers). */
create function public.announcement_ack_list(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.announcements;
begin
  select * into a from public.announcements where id = p_id and choir_id = p_choir;
  if a.id is null or not (public.choir_perms(p_choir) && array['announcements.create', 'announcements.publish']) then perform public._deny(); end if;
  return coalesce((select jsonb_agg(jsonb_build_object('full_name', m.full_name, 'acknowledged_at', k.acknowledged_at) order by k.acknowledged_at nulls last, m.full_name)
    from public.memberships m left join public.announcement_acks k on k.announcement_id = a.id and k.user_id = m.user_id
    where m.user_id = any (public._audience(p_choir, a.target_section_ids, a.target_committee_ids)) and m.choir_id = p_choir), '[]');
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

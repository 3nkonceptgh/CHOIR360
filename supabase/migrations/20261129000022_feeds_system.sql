-- CHOIR360 Phase 7b: private calendar links, system health checks and full backups.
--
-- Calendar link: a person makes a link for one choir and adds it to Google Calendar, Outlook
-- or their phone, which fetch it without signing in (through the Netlify function
-- /calendar/<token>). So:
--   * the token is long and random, only its SHA-256 is stored, and it is shown once;
--   * one active link per person per choir: making a new one stops the old one;
--   * every fetch re-checks that the person is still active and still in the choir;
--   * the feed carries only what they see in the app's calendar (published, cancelled and
--     completed events), never programmes, notes, replies or attendance.
-- calendar_feed_events is the ONE function the anonymous role may call besides the two
-- sign-in helpers; the standard grants block below names it.
--
-- Health checks and backups are for the Platform Super Administrator only, and are recorded.

create table public.calendar_feeds (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  token_hash text not null unique,
  token_hint text not null,
  status text not null default 'active' check (status in ('active', 'revoked')),
  created_at timestamptz not null default now(),
  last_used_at timestamptz,
  revoked_at timestamptz
);
create unique index calendar_feeds_one_active on public.calendar_feeds (user_id, choir_id) where status = 'active';
alter table public.calendar_feeds enable row level security;
grant select on public.calendar_feeds to authenticated;
create policy calendar_feeds_read on public.calendar_feeds for select to authenticated using (user_id = (select auth.uid()));

/** Does this person (not necessarily the caller) still have standing in the choir? */
create function public._user_in_choir(p_user uuid, p_choir uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = p_user and p.status = 'active') and (
    exists (select 1 from public.role_assignments a join public.roles r on r.id = a.role_id
            where a.user_id = p_user and a.status = 'active' and r.status = 'active' and r.scope_level = a.scope and r.is_system and r.code = 'super_admin' and a.scope = 'platform'
              and (a.valid_from is null or a.valid_from <= current_date) and (a.valid_until is null or a.valid_until >= current_date))
    or exists (select 1 from public.choirs c join public.organisations o on o.id = c.organisation_id
               where c.id = p_choir and o.status = 'active' and (
                 exists (select 1 from public.role_assignments a join public.roles r on r.id = a.role_id
                         where a.user_id = p_user and a.status = 'active' and r.status = 'active' and r.scope_level = a.scope
                           and (a.valid_from is null or a.valid_from <= current_date) and (a.valid_until is null or a.valid_until >= current_date)
                           and ((a.scope = 'organisation' and a.organisation_id = c.organisation_id) or (a.scope = 'choir' and a.choir_id = c.id and c.status = 'active')))
                 or (c.status = 'active' and exists (select 1 from public.memberships m where m.choir_id = c.id and m.user_id = p_user and not m.archived
                                                     and m.status in ('active', 'on_leave', 'inactive'))))))
$$;

create function public._token_hash(p_token text) returns text language sql immutable set search_path = '' as $$
  select encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
$$;

create function public.calendar_feed_mine(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  f public.calendar_feeds;
begin
  if not public.can_see_choir(p_choir) then perform public._deny(); end if;
  select * into f from public.calendar_feeds where user_id = v_uid and choir_id = p_choir and status = 'active';
  return jsonb_build_object('feed', case when f.id is null then null else jsonb_build_object('id', f.id, 'hint', f.token_hint, 'created_at', f.created_at, 'last_used_at', f.last_used_at) end);
end $$;

/** Makes a new link (stopping any old one) and returns the token ONCE. */
create function public.calendar_feed_create(p_choir uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_token text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  v_old int;
  v_id uuid;
begin
  if not public.can_see_choir(p_choir) then perform public._deny(); end if;
  update public.calendar_feeds set status = 'revoked', revoked_at = now() where user_id = v_uid and choir_id = p_choir and status = 'active';
  get diagnostics v_old = row_count;
  insert into public.calendar_feeds (user_id, choir_id, token_hash, token_hint) values (v_uid, p_choir, public._token_hash(v_token), right(v_token, 4)) returning id into v_id;
  perform public._audit('calendar.feed_create', 'events', (select organisation_id from public.choirs where id = p_choir), p_choir, 'calendar_feed', v_id::text, '',
    case when v_old > 0 then 'New calendar link; the previous one was stopped' else 'Calendar link created' end);
  return jsonb_build_object('id', v_id, 'token', v_token, 'hint', right(v_token, 4));
end $$;

create function public.calendar_feed_revoke(p_choir uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_id uuid;
begin
  update public.calendar_feeds set status = 'revoked', revoked_at = now() where user_id = v_uid and choir_id = p_choir and status = 'active' returning id into v_id;
  if v_id is null then perform public._invalid('You have no calendar link for this choir.'); end if;
  perform public._audit('calendar.feed_revoke', 'events', (select organisation_id from public.choirs where id = p_choir), p_choir, 'calendar_feed', v_id::text, '', 'Calendar link stopped');
end $$;

/** For the calendar app (no sign-in): the choir's visible events, or null for a dead link. */
create function public.calendar_feed_events(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  f public.calendar_feeds;
  c public.choirs;
begin
  if p_token is null or char_length(p_token) <> 64 or p_token ~ '[^0-9a-f]' then return null; end if;
  select * into f from public.calendar_feeds where token_hash = public._token_hash(p_token) and status = 'active';
  if f.id is null or not public._user_in_choir(f.user_id, f.choir_id) then return null; end if;
  select * into c from public.choirs where id = f.choir_id;
  if f.last_used_at is null or f.last_used_at < now() - interval '1 hour' then
    update public.calendar_feeds set last_used_at = now() where id = f.id;
  end if;
  return jsonb_build_object('name', c.name, 'timezone', c.timezone,
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'category', e.category, 'venue', e.venue,
        'description', left(e.description, 1000), 'starts_at', e.starts_at, 'ends_at', e.ends_at, 'status', e.status, 'updated_at', e.updated_at) order by e.starts_at)
      from (select * from public.events where choir_id = c.id and status in ('published', 'cancelled', 'completed') and starts_at >= now() - interval '90 days'
            order by starts_at limit 1000) e), '[]'));
end $$;

-- ---------------------------------------------------------------------------------------
-- Health checks (Super Administrator)
-- ---------------------------------------------------------------------------------------

create function public.system_health() returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_checks jsonb := '[]';
  v_errors int; v_warnings int;
begin
  if not public.is_super_admin() then perform public._deny(); end if;
  with checks (k, label, severity, examples) as (
    select 'member_number', 'Member numbers used twice in one choir', 'error',
      (select coalesce(array_agg(x), '{}') from (select member_number || ' (' || count(*) || ')' x from public.memberships where member_number <> '' and not archived group by choir_id, member_number having count(*) > 1) q)
    union all select 'member_section', 'Members placed in a section of another choir', 'error',
      (select coalesce(array_agg(m.full_name), '{}') from public.memberships m join public.sections s on s.id = m.section_id where s.choir_id <> m.choir_id)
    union all select 'member_tenant', 'Members whose organisation does not match their choir', 'error',
      (select coalesce(array_agg(m.full_name), '{}') from public.memberships m join public.choirs c on c.id = m.choir_id where c.organisation_id <> m.organisation_id)
    union all select 'role_links', 'Active roles pointing at a section of another choir, or missing their choir or organisation', 'error',
      (select coalesce(array_agg(a.id::text), '{}') from public.role_assignments a left join public.sections s on s.id = a.section_id
       where a.status = 'active' and ((a.section_id is not null and s.choir_id is distinct from a.choir_id) or (a.scope = 'choir' and a.choir_id is null) or (a.scope = 'organisation' and a.organisation_id is null)))
    union all select 'role_dates', 'Active roles that end before they start', 'warning',
      (select coalesce(array_agg(id::text), '{}') from public.role_assignments where status = 'active' and valid_until < valid_from)
    union all select 'suspended_roles', 'Suspended accounts that still hold active roles', 'warning',
      (select coalesce(array_agg(distinct p.email), '{}') from public.role_assignments a join public.profiles p on p.id = a.user_id where a.status = 'active' and p.status = 'suspended')
    union all select 'super_admin', 'No active Super Administrator', 'error',
      case when exists (select 1 from public.role_assignments a join public.roles r on r.id = a.role_id where a.status = 'active' and r.is_system and r.code = 'super_admin') then '{}'::text[] else array['none'] end
    union all select 'finance_self', 'Finance entries approved by the person who recorded them', 'error',
      (select coalesce(array_agg(number), '{}') from public.finance_transactions where status = 'approved' and not auto_approved and approved_by = created_by)
    union all select 'finance_reversal', 'Reversals that do not match their original entry', 'error',
      (select coalesce(array_agg(t.number), '{}') from public.finance_transactions t left join public.finance_transactions o on o.id = t.reversal_of_id
       where t.entry = 'reversal' and (o.id is null or o.choir_id <> t.choir_id or o.amount_minor <> t.amount_minor or (t.status = 'approved' and not o.reversed)))
    union all select 'finance_reversed', 'Entries marked reversed without an approved reversal', 'error',
      (select coalesce(array_agg(t.number), '{}') from public.finance_transactions t left join public.finance_transactions r on r.id = t.reversed_by_id
       where t.reversed and (r.id is null or r.status <> 'approved'))
    union all select 'finance_stale', 'Finance entries waiting for approval for more than 30 days', 'warning',
      (select coalesce(array_agg(number), '{}') from public.finance_transactions where status = 'pending_approval' and coalesce(submitted_at, created_at) < now() - interval '30 days')
    union all select 'welfare_orphan', 'Open welfare cases nobody can run (no active manager)', 'warning',
      (select coalesce(array_agg(w.case_number), '{}') from public.welfare_cases w where w.status <> 'closed'
       and not exists (select 1 from public.welfare_access g where g.case_id = w.id and g.level = 'manage' and public._welfare_live(g)))
    union all select 'asset_status', 'Items whose status does not match who has them', 'warning',
      (select coalesce(array_agg(a.asset_code), '{}') from public.assets a
       where (a.status = 'assigned') <> exists (select 1 from public.asset_assignments o where o.asset_id = a.id and o.status = 'out'))
    union all select 'programme_songs', 'Programmes using a song that no longer exists', 'warning',
      (select coalesce(array_agg(distinct pr.title), '{}') from public.programmes pr cross join lateral jsonb_array_elements(pr.content -> 'slots') sl
       cross join lateral jsonb_array_elements(sl -> 'items') it
       where coalesce(it ->> 'song_id', '') <> '' and not exists (select 1 from public.songs s where s.id::text = it ->> 'song_id'))
    union all select 'registers_open', 'Registers left open for more than 14 days', 'warning',
      (select coalesce(array_agg(event_title || ' ' || event_date), '{}') from public.attendance_sessions where status = 'open' and event_date < current_date - 14)
  )
  select jsonb_agg(jsonb_build_object('check', k, 'label', label, 'severity', severity, 'count', cardinality(examples), 'examples', to_jsonb(examples[1:5]))) into v_checks from checks;
  select count(*) filter (where c ->> 'severity' = 'error' and (c ->> 'count')::int > 0), count(*) filter (where c ->> 'severity' = 'warning' and (c ->> 'count')::int > 0)
  into v_errors, v_warnings from jsonb_array_elements(v_checks) c;
  perform public._audit('system.health_check', 'system', null, null, '', '', '', format('%s checks: %s with errors, %s with warnings', jsonb_array_length(v_checks), v_errors, v_warnings));
  return jsonb_build_object('checked_at', now(), 'checks', v_checks, 'errors', v_errors, 'warnings', v_warnings);
end $$;

-- ---------------------------------------------------------------------------------------
-- Backups (Super Administrator)
-- ---------------------------------------------------------------------------------------

create function public._backup_tables() returns text[] language sql stable set search_path = '' as $$
  select coalesce(array_agg(table_name::text order by table_name), '{}') from information_schema.tables
  where table_schema = 'public' and table_type = 'BASE TABLE' and table_name not in ('file_open_grants')
$$;

/** Record counts per table, to compare a backup file with the live data. */
create function public.system_backup_counts() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t text;
  n bigint;
  v_out jsonb := '{}';
begin
  if not public.is_super_admin() then perform public._deny(); end if;
  foreach t in array public._backup_tables() loop
    execute format('select count(*) from public.%I', t) into n;
    v_out := v_out || jsonb_build_object(t, n);
  end loop;
  return v_out;
end $$;

/**
 * Everything in the database as JSON, with a list of stored files (not their contents).
 * Includes confidential records (welfare, finance, private member details), so it needs a
 * written reason and is recorded.
 */
create function public.system_backup(p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
  t text;
  v_rows jsonb;
  v_tables jsonb := '{}';
  v_total bigint := 0;
  v_files jsonb;
begin
  if not public.is_super_admin() then
    perform public._audit('system.backup', 'system', null, null, '', '', '', 'Backup refused: not the Super Administrator', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  if char_length(v_reason) < 10 then perform public._invalid('Say why the backup is being taken (at least a few words).'); end if;
  foreach t in array public._backup_tables() loop
    execute format('select coalesce(jsonb_agg(to_jsonb(x)), ''[]'') from public.%I x', t) into v_rows;
    v_tables := v_tables || jsonb_build_object(t, v_rows);
    v_total := v_total + jsonb_array_length(v_rows);
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('bucket', bucket_id, 'path', name, 'size', (metadata ->> 'size')::bigint, 'mimetype', metadata ->> 'mimetype',
      'created_at', created_at) order by bucket_id, name), '[]')
  into v_files from storage.objects;
  perform public._audit('system.backup', 'system', null, null, '', '', '',
    format('Full backup: %s tables, %s records, %s stored files listed', jsonb_array_length(to_jsonb(public._backup_tables())), v_total, jsonb_array_length(v_files)), v_reason);
  return jsonb_build_object('format', 'choir360-backup/1', 'created_at', now(), 'reason', v_reason, 'total_records', v_total, 'tables', v_tables, 'files', v_files);
end $$;

-- ---------------------------------------------------------------------------------------
-- Standard function access (see 20261129000004_function_grants.sql). From now on the
-- anonymous role may also call calendar_feed_events (the calendar link) and nothing else.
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
grant execute on function public.is_super_admin(), public.my_grants(), public.calendar_feed_events(text) to anon;

-- CHOIR360 Phase 7a: role dashboards and reports.
--
-- choir_dashboard: what is waiting for this person in this choir (only the areas their
-- permissions reach), and a few figures for their role.
-- Reports run inside the caller's scope: a section-limited role sees its own sections only.
-- report_run shows a report; report_export also needs reports.export and is always recorded
-- (a refusal returns {denied:true} so its audit row survives). The finance, attendance and
-- welfare reports already live in those areas and are linked from the reports page.

/** Sections the caller holds a key for: null = the whole choir, '{}' = none. */
create function public._perm_sections(p_choir uuid, p_key text) returns uuid[]
language sql stable security definer set search_path = '' as $$
  select case when public.has_choir_perm(p_choir, p_key) then null
    else coalesce((select array_agg(k::uuid) from jsonb_each(public.choir_section_perms(p_choir)) e(k, v) where v ? p_key), '{}') end
$$;

-- ---------------------------------------------------------------------------------------
-- Dashboard
-- ---------------------------------------------------------------------------------------

create function public.choir_dashboard(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  v_mid uuid := public.my_membership(p_choir);
  v_base text := '/app/c/' || p_choir;
  v_tasks jsonb := '[]';
  v_fig jsonb := '{}';
  v_mark uuid[] := public._perm_sections(p_choir, 'attendance.mark');
  n bigint;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.can_see_choir(p_choir) then perform public._deny(); end if;

  -- Waiting for this person
  if public.has_choir_perm(p_choir, 'members.approve') then
    select count(*) into n from public.membership_applications where choir_id = p_choir and status = 'submitted';
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'applications', 'label', 'Applications to review', 'count', n, 'link', v_base || '/applications'); end if;
  end if;
  if public.has_choir_perm(p_choir, 'finance.approve') then
    select count(*) into n from public.finance_transactions where choir_id = p_choir and status = 'pending_approval' and created_by is distinct from v_uid;
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'finance', 'label', 'Finance entries to approve', 'count', n, 'link', v_base || '/finance'); end if;
    select count(*) into n from public.budgets where choir_id = p_choir and status = 'draft' and prepared_by is distinct from v_uid;
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'budgets', 'label', 'Budgets to approve', 'count', n, 'link', v_base || '/finance'); end if;
  end if;
  if public.has_choir_perm(p_choir, 'finance.record') then
    select count(*) into n from public.finance_transactions where choir_id = p_choir and created_by = v_uid and status in ('draft', 'returned');
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'my_entries', 'label', 'Your finance drafts and returned entries', 'count', n, 'link', v_base || '/finance'); end if;
  end if;
  if public.has_choir_perm(p_choir, 'programmes.approve') then
    select count(*) into n from public.programmes where choir_id = p_choir and status = 'submitted';
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'programmes', 'label', 'Programmes to approve', 'count', n, 'link', v_base || '/programmes'); end if;
  end if;
  if v_mark is null or cardinality(v_mark) > 0 then
    select count(*) into n from public.attendance_sessions s where s.choir_id = p_choir and s.status = 'open' and s.event_date < current_date;
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'registers', 'label', 'Registers still open', 'count', n, 'link', v_base || '/attendance'); end if;
  end if;
  if public.has_choir_perm(p_choir, 'attendance.approve_absence') then
    select count(*) into n from public.absence_requests where choir_id = p_choir and status = 'pending';
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'absences', 'label', 'Absence requests to decide', 'count', n, 'link', v_base || '/attendance'); end if;
  end if;
  if public.has_choir_perm(p_choir, 'minutes.approve') then
    select count(*) into n from public.meetings where choir_id = p_choir and minutes_status = 'submitted';
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'minutes', 'label', 'Minutes to approve', 'count', n, 'link', v_base || '/meetings'); end if;
  end if;
  if 'welfare.approve_support' = any (public._choir_role_perms(v_uid, p_choir)) then
    select count(*) into n from public.welfare_actions a
    where a.choir_id = p_choir and a.support_status = 'proposed' and a.created_by is distinct from v_uid
      and exists (select 1 from public.welfare_access g where g.case_id = a.case_id and g.user_id = v_uid and public._welfare_live(g));
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'welfare', 'label', 'Welfare support to decide', 'count', n, 'link', v_base || '/welfare'); end if;
  end if;
  if public.has_choir_perm(p_choir, 'assets.manage') then
    select count(*) into n from public.asset_assignments where choir_id = p_choir and status = 'out' and due_on < current_date;
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'overdue', 'label', 'Items overdue for return', 'count', n, 'link', v_base || '/assets', 'tone', 'warn'); end if;
  end if;
  if v_mid is not null then
    select count(*) into n from public.action_items where choir_id = p_choir and assigned_membership_id = v_mid and status = 'open';
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'actions', 'label', 'Tasks from meetings', 'count', n, 'link', v_base || '/meetings'); end if;
    select count(*) into n from public.events e
    where e.choir_id = p_choir and e.status = 'published' and e.rsvp_enabled and e.starts_at > now() and (e.rsvp_deadline is null or e.rsvp_deadline >= current_date)
      and not exists (select 1 from public.event_rsvps r where r.event_id = e.id and r.membership_id = v_mid);
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'rsvp', 'label', 'Events waiting for your reply', 'count', n, 'link', v_base || '/calendar'); end if;
    select count(*) into n from public.asset_assignments where choir_id = p_choir and membership_id = v_mid and status = 'out' and due_on < current_date;
    if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'my_items', 'label', 'Items you should return', 'count', n, 'link', v_base || '/me', 'tone', 'warn'); end if;
  end if;
  select count(*) into n from public.announcements a
  where a.choir_id = p_choir and a.status = 'published' and a.requires_ack and public.can_see_announcement(a.id)
    and not exists (select 1 from public.announcement_acks k where k.announcement_id = a.id and k.user_id = v_uid);
  if n > 0 then v_tasks := v_tasks || jsonb_build_object('key', 'acks', 'label', 'Announcements to acknowledge', 'count', n, 'link', v_base || '/announcements'); end if;

  -- Figures
  v_fig := jsonb_build_object('next_events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'title', e.title, 'category', e.category, 'starts_at', e.starts_at,
      'timezone', e.timezone, 'venue', e.venue) order by e.starts_at) from (
      select * from public.events where choir_id = p_choir and status = 'published' and starts_at > now() order by starts_at limit 5) e), '[]'));
  if public._perm_sections(p_choir, 'members.view') is null then
    v_fig := v_fig || jsonb_build_object('members', jsonb_build_object(
      'active', (select count(*) from public.memberships where choir_id = p_choir and not archived and status = 'active'),
      'on_register', (select count(*) from public.memberships where choir_id = p_choir and not archived),
      'joined_this_year', (select count(*) from public.memberships where choir_id = p_choir and not archived and joined_on >= date_trunc('year', current_date))));
  end if;
  if public.has_choir_perm(p_choir, 'finance.view') then
    v_fig := v_fig || jsonb_build_object('finance', (select jsonb_build_object('currency', c.currency,
      'income_minor', coalesce(sum(public._fin_signed(t)) filter (where t.transaction_type = 'income'), 0),
      'expense_minor', -coalesce(sum(public._fin_signed(t)) filter (where t.transaction_type = 'expense'), 0))
      from public.finance_transactions t where t.choir_id = p_choir and t.transaction_date >= date_trunc('year', current_date)));
  end if;
  if v_mid is not null then
    v_fig := v_fig || jsonb_build_object('my_attendance', (select jsonb_build_object('came', count(*) filter (where st in ('present', 'late')), 'missed', count(*) filter (where st = 'absent'),
        'excused', count(*) filter (where st = 'excused'))
      from (select s.marks -> v_mid::text ->> 'status' st from public.attendance_sessions s
            where s.choir_id = p_choir and s.status <> 'open' and s.event_date >= current_date - 180 and s.marks ? v_mid::text) x));
  end if;
  v_fig := v_fig || jsonb_build_object('library', (select count(*) from public.choir_song_links where choir_id = p_choir));
  return jsonb_build_object('tasks', v_tasks, 'figures', v_fig);
end $$;

-- ---------------------------------------------------------------------------------------
-- Reports
-- ---------------------------------------------------------------------------------------

create function public._report_may(p_choir uuid, p_report text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case p_report
    when 'membership' then public._perm_sections(p_choir, 'members.view') is null or cardinality(public._perm_sections(p_choir, 'members.view')) > 0
    when 'sections' then public._perm_sections(p_choir, 'members.view') is null or cardinality(public._perm_sections(p_choir, 'members.view')) > 0
    when 'repertoire' then public.choir_perms(p_choir) && array['programmes.create', 'programmes.edit', 'programmes.approve', 'programmes.publish', 'programmes.record_performed', 'songs.edit', 'songs.manage_local']
    when 'participation' then public.has_choir_perm(p_choir, 'attendance.view') or public.has_choir_perm(p_choir, 'events.rsvp_manage')
    when 'audit' then public.has_choir_perm(p_choir, 'audit.view')
    else false end
$$;

create function public._report_period(p jsonb, out d_from date, out d_to date)
language plpgsql stable set search_path = '' as $$
begin
  d_from := coalesce(public._date(p, 'from', null, 'From', false), date_trunc('year', current_date)::date);
  d_to := coalesce(public._date(p, 'to', null, 'To', false), current_date);
  if d_to < d_from then perform public._invalid('The end of the period is before its start.'); end if;
  if d_to > d_from + 3700 then perform public._invalid('Choose a period of at most ten years.'); end if;
end $$;

/** {title, columns:[{key,label,number}], rows:[...], summary:[{label,value}]} */
create function public._report(p_choir uuid, p_report text, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  per record;
  v_secs uuid[];
  v_tz text := (select timezone from public.choirs where id = p_choir);
  v_rows jsonb;
  v_status text := nullif(p ->> 'status', '');
  v_section uuid;
begin
  select * into per from public._report_period(coalesce(p, '{}'));
  begin v_section := nullif(p ->> 'section_id', '')::uuid; exception when others then perform public._invalid('Unknown section.'); end;

  if p_report = 'membership' then
    v_secs := public._perm_sections(p_choir, 'members.view');
    select coalesce(jsonb_agg(jsonb_build_object('member_number', m.member_number, 'full_name', m.full_name, 'section', coalesce(s.name, ''),
        'status', initcap(replace(m.status, '_', ' ')), 'gender', case when m.gender = 'unspecified' then '' else initcap(m.gender) end,
        'joined_on', m.joined_on, 'left_on', m.left_on, 'signed_up', case when m.user_id is null then 'No' else 'Yes' end) order by m.full_name), '[]')
    into v_rows
    from public.memberships m left join public.sections s on s.id = m.section_id
    where m.choir_id = p_choir and not m.archived and (v_secs is null or m.section_id = any (v_secs))
      and (v_status is null or m.status = v_status) and (v_section is null or m.section_id = v_section)
      and (not coalesce((p ->> 'joined_in_period')::boolean, false) or m.joined_on between per.d_from and per.d_to);
    return jsonb_build_object('title', 'Membership overview',
      'columns', jsonb_build_array(jsonb_build_object('key', 'member_number', 'label', 'Number'), jsonb_build_object('key', 'full_name', 'label', 'Name'),
        jsonb_build_object('key', 'section', 'label', 'Section'), jsonb_build_object('key', 'status', 'label', 'Status'), jsonb_build_object('key', 'gender', 'label', 'Gender'),
        jsonb_build_object('key', 'joined_on', 'label', 'Joined'), jsonb_build_object('key', 'left_on', 'label', 'Left'), jsonb_build_object('key', 'signed_up', 'label', 'Has signed up')),
      'rows', v_rows,
      'summary', jsonb_build_array(
        jsonb_build_object('label', 'Members listed', 'value', jsonb_array_length(v_rows)),
        jsonb_build_object('label', 'Active', 'value', (select count(*) from jsonb_array_elements(v_rows) r where r ->> 'status' = 'Active')),
        jsonb_build_object('label', format('Joined %s to %s', to_char(per.d_from, 'DD Mon YYYY'), to_char(per.d_to, 'DD Mon YYYY')),
          'value', (select count(*) from jsonb_array_elements(v_rows) r where (r ->> 'joined_on')::date between per.d_from and per.d_to)),
        jsonb_build_object('label', 'Left in that period', 'value', (select count(*) from jsonb_array_elements(v_rows) r where (r ->> 'left_on')::date between per.d_from and per.d_to))));

  elsif p_report = 'sections' then
    v_secs := public._perm_sections(p_choir, 'members.view');
    select coalesce(jsonb_agg(x order by x ->> 'sort', x ->> 'section'), '[]') into v_rows from (
      select jsonb_build_object('section', coalesce(s.name, 'No section'), 'sort', lpad(coalesce(s.sort_order, 9999)::text, 5, '0'),
        'active', count(*) filter (where m.status = 'active'), 'on_leave', count(*) filter (where m.status = 'on_leave'),
        'inactive', count(*) filter (where m.status = 'inactive'), 'other', count(*) filter (where m.status not in ('active', 'on_leave', 'inactive')),
        'total', count(*)) x
      from public.memberships m left join public.sections s on s.id = m.section_id
      where m.choir_id = p_choir and not m.archived and (v_secs is null or m.section_id = any (v_secs))
      group by s.id, s.name, s.sort_order) q;
    return jsonb_build_object('title', 'Section distribution',
      'columns', jsonb_build_array(jsonb_build_object('key', 'section', 'label', 'Section'), jsonb_build_object('key', 'active', 'label', 'Active', 'number', true),
        jsonb_build_object('key', 'on_leave', 'label', 'On leave', 'number', true), jsonb_build_object('key', 'inactive', 'label', 'Inactive', 'number', true),
        jsonb_build_object('key', 'other', 'label', 'Other', 'number', true), jsonb_build_object('key', 'total', 'label', 'Total', 'number', true)),
      'rows', v_rows,
      'summary', jsonb_build_array(jsonb_build_object('label', 'Sections', 'value', jsonb_array_length(v_rows)),
        jsonb_build_object('label', 'Members', 'value', (select coalesce(sum((r ->> 'total')::int), 0) from jsonb_array_elements(v_rows) r))));

  elsif p_report = 'repertoire' then
    with items as (
      select coalesce(it ->> 'song_id', 'title:' || lower(it ->> 'title')) as k, it ->> 'song_id' as song_id, it ->> 'title' as title, it ->> 'composer' as composer,
             coalesce(it ->> 'performed', 'planned') as performed, sl ->> 'name' as slot, (e.starts_at at time zone v_tz)::date as d
      from public.programmes pr join public.events e on e.id = pr.event_id
      cross join lateral jsonb_array_elements(pr.content -> 'slots') sl
      cross join lateral jsonb_array_elements(sl -> 'items') it
      where pr.choir_id = p_choir and pr.status in ('published', 'completed', 'approved')
        and (e.starts_at at time zone v_tz)::date between per.d_from and per.d_to
    )
    select coalesce(jsonb_agg(x order by (x ->> 'planned')::int desc, x ->> 'title'), '[]') into v_rows from (
      select jsonb_build_object('title', coalesce(max(s.title), max(i.title)), 'composer', coalesce(nullif(max(s.composer), ''), max(i.composer), ''),
        'category', coalesce(max(s.category), ''), 'language', coalesce(max(s.language), ''), 'planned', count(*),
        'sung', count(*) filter (where i.performed = 'performed'), 'last', max(i.d), 'slots', string_agg(distinct i.slot, ', ')) x
      from items i left join public.songs s on s.id::text = i.song_id
      group by i.k) q;
    return jsonb_build_object('title', 'Repertoire usage',
      'columns', jsonb_build_array(jsonb_build_object('key', 'title', 'label', 'Song'), jsonb_build_object('key', 'composer', 'label', 'Composer'),
        jsonb_build_object('key', 'category', 'label', 'Category'), jsonb_build_object('key', 'planned', 'label', 'Planned', 'number', true),
        jsonb_build_object('key', 'sung', 'label', 'Recorded as sung', 'number', true), jsonb_build_object('key', 'last', 'label', 'Last planned'),
        jsonb_build_object('key', 'slots', 'label', 'Used for')),
      'rows', v_rows,
      'summary', jsonb_build_array(jsonb_build_object('label', 'Different songs', 'value', jsonb_array_length(v_rows)),
        jsonb_build_object('label', 'Times planned', 'value', (select coalesce(sum((r ->> 'planned')::int), 0) from jsonb_array_elements(v_rows) r))));

  elsif p_report = 'participation' then
    select coalesce(jsonb_agg(x order by x ->> 'date', x ->> 'title'), '[]') into v_rows from (
      select jsonb_build_object('date', (e.starts_at at time zone v_tz)::date, 'title', e.title, 'category', e.category, 'status', initcap(e.status),
        'for', case when cardinality(e.target_section_ids) = 0 then 'Whole choir' else (select string_agg(s.name, ', ') from public.sections s where s.id = any (e.target_section_ids)) end,
        'yes', (select count(*) from public.event_rsvps r where r.event_id = e.id and r.response = 'yes'),
        'no', (select count(*) from public.event_rsvps r where r.event_id = e.id and r.response = 'no'),
        'maybe', (select count(*) from public.event_rsvps r where r.event_id = e.id and r.response = 'maybe'),
        'present', (select count(*) from jsonb_each(a.marks) m where m.value ->> 'status' in ('present', 'late')),
        'absent', (select count(*) from jsonb_each(a.marks) m where m.value ->> 'status' = 'absent'),
        'excused', (select count(*) from jsonb_each(a.marks) m where m.value ->> 'status' = 'excused'),
        'register', coalesce(a.status, '')) x
      from public.events e left join public.attendance_sessions a on a.event_id = e.id
      where e.choir_id = p_choir and e.status in ('published', 'completed', 'cancelled')
        and (e.starts_at at time zone v_tz)::date between per.d_from and per.d_to) q;
    return jsonb_build_object('title', 'Event participation',
      'columns', jsonb_build_array(jsonb_build_object('key', 'date', 'label', 'Date'), jsonb_build_object('key', 'title', 'label', 'Event'),
        jsonb_build_object('key', 'category', 'label', 'Type'), jsonb_build_object('key', 'status', 'label', 'Status'), jsonb_build_object('key', 'for', 'label', 'For'),
        jsonb_build_object('key', 'yes', 'label', 'Replied yes', 'number', true), jsonb_build_object('key', 'no', 'label', 'Replied no', 'number', true),
        jsonb_build_object('key', 'maybe', 'label', 'Maybe', 'number', true), jsonb_build_object('key', 'present', 'label', 'Present', 'number', true),
        jsonb_build_object('key', 'absent', 'label', 'Absent', 'number', true), jsonb_build_object('key', 'excused', 'label', 'Excused', 'number', true)),
      'rows', v_rows,
      'summary', jsonb_build_array(jsonb_build_object('label', 'Events', 'value', jsonb_array_length(v_rows)),
        jsonb_build_object('label', 'Attendance (present of marked)', 'value', coalesce((select round(100.0 * sum((r ->> 'present')::int) / nullif(sum((r ->> 'present')::int + (r ->> 'absent')::int), 0)) || '%'
          from jsonb_array_elements(v_rows) r), '—'))));

  elsif p_report = 'audit' then
    select coalesce(jsonb_agg(jsonb_build_object('at', to_char(l.at at time zone v_tz, 'YYYY-MM-DD HH24:MI'), 'who', coalesce(nullif(l.actor_name, ''), l.actor_email, 'System'),
        'module', l.module, 'action', l.action, 'outcome', l.outcome, 'record', l.record_label, 'summary', l.summary, 'reason', l.reason) order by l.at desc), '[]')
    into v_rows from (
      select * from public.audit_log l
      where l.choir_id = p_choir and (l.at at time zone v_tz)::date between per.d_from and per.d_to
        and (nullif(p ->> 'module', '') is null or l.module = p ->> 'module')
        and (nullif(p ->> 'outcome', '') is null or l.outcome = p ->> 'outcome')
        and (nullif(p ->> 'who', '') is null or l.actor_name ilike '%' || (p ->> 'who') || '%' or l.actor_email ilike '%' || (p ->> 'who') || '%')
      order by l.at desc limit 5000) l;
    return jsonb_build_object('title', 'Audit activity',
      'columns', jsonb_build_array(jsonb_build_object('key', 'at', 'label', 'When'), jsonb_build_object('key', 'who', 'label', 'Who'),
        jsonb_build_object('key', 'module', 'label', 'Area'), jsonb_build_object('key', 'action', 'label', 'Action'), jsonb_build_object('key', 'outcome', 'label', 'Outcome'),
        jsonb_build_object('key', 'record', 'label', 'Record'), jsonb_build_object('key', 'summary', 'label', 'Summary'), jsonb_build_object('key', 'reason', 'label', 'Reason')),
      'rows', v_rows,
      'summary', jsonb_build_array(jsonb_build_object('label', 'Entries (at most 5000)', 'value', jsonb_array_length(v_rows)),
        jsonb_build_object('label', 'Refused actions', 'value', (select count(*) from jsonb_array_elements(v_rows) r where r ->> 'outcome' = 'denied'))));
  end if;
  perform public._invalid('Unknown report.');
end $$;

create function public.report_catalog(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_base text := '/app/c/' || p_choir;
begin
  if not public.can_see_choir(p_choir) then perform public._deny(); end if;
  return jsonb_build_object(
    'reports', coalesce((select jsonb_agg(jsonb_build_object('key', k, 'title', t, 'description', d) order by o) from (values
        (1, 'membership', 'Membership overview', 'Every member with number, section, status and when they joined or left.'),
        (2, 'sections', 'Section distribution', 'How many members each section has, by status.'),
        (3, 'repertoire', 'Repertoire usage', 'Which songs the choir planned and sang, how often and when last.'),
        (4, 'participation', 'Event participation', 'Each event with members'' replies and attendance.'),
        (5, 'audit', 'Audit activity', 'Who did what in the choir, filtered by person, area and outcome.')) r(o, k, t, d)
      where public._report_may(p_choir, k)), '[]'),
    'elsewhere', coalesce((select jsonb_agg(jsonb_build_object('title', t, 'link', v_base || l)) from (values
        ('Attendance by member and event', '/attendance', public._perm_sections(p_choir, 'attendance.view') is null or cardinality(public._perm_sections(p_choir, 'attendance.view')) > 0),
        ('Income, expenses, budgets and statements', '/finance', public.has_choir_perm(p_choir, 'finance.view')),
        ('Welfare summary (counts only)', '/welfare', public._choir_role_perms(v_uid, p_choir) && array['welfare.manage', 'welfare.approve_support'])) e(t, l, ok)
      where ok), '[]'),
    'can_export', public.has_choir_perm(p_choir, 'reports.export'));
end $$;

create function public.report_run(p_choir uuid, p_report text, p jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if p_report not in ('membership', 'sections', 'repertoire', 'participation', 'audit') then perform public._invalid('Unknown report.'); end if;
  if not public._report_may(p_choir, p_report) then perform public._deny(); end if;
  return public._report(p_choir, p_report, p);
end $$;

create function public.report_export(p_choir uuid, p_report text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid := (select organisation_id from public.choirs where id = p_choir);
  v_out jsonb;
begin
  if p_report not in ('membership', 'sections', 'repertoire', 'participation', 'audit') then perform public._invalid('Unknown report.'); end if;
  if not public._report_may(p_choir, p_report) or not public.has_choir_perm(p_choir, 'reports.export') then
    perform public._audit('report.export', 'reports', v_org, p_choir, 'report', p_report, p_report, 'Report export refused: no permission', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  v_out := public._report(p_choir, p_report, p);
  perform public._audit('report.export', 'reports', v_org, p_choir, 'report', p_report, v_out ->> 'title',
    format('%s rows exported (%s to %s)', jsonb_array_length(v_out -> 'rows'), coalesce(p ->> 'from', 'start of year'), coalesce(p ->> 'to', 'today')));
  return v_out;
end $$;

/** Organisation: one row per choir. needs dashboard.view at organisation level (the organisation's own roles) or the Super Administrator. */
create function public._org_report(p_org uuid, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  per record;
  v_rows jsonb;
begin
  select * into per from public._report_period(coalesce(p, '{}'));
  select coalesce(jsonb_agg(x order by x ->> 'choir'), '[]') into v_rows from (
    select jsonb_build_object('choir', c.name, 'status', initcap(c.status),
      'active', (select count(*) from public.memberships m where m.choir_id = c.id and not m.archived and m.status = 'active'),
      'on_register', (select count(*) from public.memberships m where m.choir_id = c.id and not m.archived),
      'sections', (select count(*) from public.sections s where s.choir_id = c.id and s.active),
      'applications', (select count(*) from public.membership_applications a where a.choir_id = c.id and a.status = 'submitted'),
      'upcoming', (select count(*) from public.events e where e.choir_id = c.id and e.status = 'published' and e.starts_at between now() and now() + interval '30 days'),
      'registers', (select count(*) from public.attendance_sessions s where s.choir_id = c.id and s.status <> 'open' and s.event_date between per.d_from and per.d_to),
      'attendance', coalesce((select round(100.0 * count(*) filter (where m.value ->> 'status' in ('present', 'late')) / nullif(count(*) filter (where m.value ->> 'status' in ('present', 'late', 'absent')), 0))
         from public.attendance_sessions s cross join lateral jsonb_each(s.marks) m where s.choir_id = c.id and s.status <> 'open' and s.event_date between per.d_from and per.d_to)::text, ''),
      'library', (select count(*) from public.choir_song_links l where l.choir_id = c.id)) x
    from public.choirs c where c.organisation_id = p_org and (c.status <> 'archived' or coalesce((p ->> 'archived')::boolean, false))) q;
  return jsonb_build_object('title', 'Choirs overview',
    'columns', jsonb_build_array(jsonb_build_object('key', 'choir', 'label', 'Choir'), jsonb_build_object('key', 'status', 'label', 'Status'),
      jsonb_build_object('key', 'active', 'label', 'Active members', 'number', true), jsonb_build_object('key', 'on_register', 'label', 'On the register', 'number', true),
      jsonb_build_object('key', 'sections', 'label', 'Sections', 'number', true), jsonb_build_object('key', 'applications', 'label', 'Applications waiting', 'number', true),
      jsonb_build_object('key', 'upcoming', 'label', 'Events next 30 days', 'number', true), jsonb_build_object('key', 'registers', 'label', 'Registers in period', 'number', true),
      jsonb_build_object('key', 'attendance', 'label', 'Attendance %', 'number', true), jsonb_build_object('key', 'library', 'label', 'Songs followed', 'number', true)),
    'rows', v_rows,
    'summary', jsonb_build_array(jsonb_build_object('label', 'Choirs', 'value', jsonb_array_length(v_rows)),
      jsonb_build_object('label', 'Active members', 'value', (select coalesce(sum((r ->> 'active')::int), 0) from jsonb_array_elements(v_rows) r)),
      jsonb_build_object('label', 'Applications waiting', 'value', (select coalesce(sum((r ->> 'applications')::int), 0) from jsonb_array_elements(v_rows) r))));
end $$;

create function public.org_report_run(p_org uuid, p jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not public.has_org_perm(p_org, 'dashboard.view') then perform public._deny(); end if;
  return public._org_report(p_org, p);
end $$;

create function public.org_report_export(p_org uuid, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_out jsonb;
begin
  if not public.has_org_perm(p_org, 'dashboard.view') or not public.has_org_perm(p_org, 'reports.export') then
    perform public._audit('report.export', 'reports', p_org, null, 'report', 'choirs', 'Choirs overview', 'Report export refused: no permission', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  v_out := public._org_report(p_org, p);
  perform public._audit('report.export', 'reports', p_org, null, 'report', 'choirs', 'Choirs overview', format('%s rows exported', jsonb_array_length(v_out -> 'rows')));
  return v_out;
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

-- Phase 7 database tests (dashboards, reports, calendar links, health checks, backups).
--   node scripts/run-db-tests.mjs tests/phase7.sql
-- One statement that always ends by raising, so everything is rolled back.
do $test$
declare
  v_tre uuid := gen_random_uuid(); v_pres uuid := gen_random_uuid(); v_sec uuid := gen_random_uuid(); v_lead uuid := gen_random_uuid();
  v_md uuid := gen_random_uuid(); v_mem uuid := gen_random_uuid(); v_mem2 uuid := gen_random_uuid(); v_sa uuid := gen_random_uuid();
  v_oadm uuid := gen_random_uuid(); v_c3 uuid := gen_random_uuid();
  v_org uuid; v_choir uuid; v_sop uuid; v_alto uuid; v_org3 uuid; v_choir3 uuid; v_m1 uuid; v_m2 uuid;
  v_ev1 uuid; v_ev2 uuid; v_ev3 uuid; v_tx uuid; v_tok text; v_tok2 text; v_j jsonb;
  v_pass int; v_fail int; v_report text;
begin
  create temp table _r (n serial, name text, ok boolean, detail text) on commit drop;
  grant all on _r to public;
  grant usage on sequence _r_n_seq to public;
  create function pg_temp.act(p_uid uuid) returns void language plpgsql as $f$
  begin
    execute 'reset role';
    if p_uid is null then
      perform set_config('request.jwt.claims', '{"role":"anon"}', true);
      execute 'set local role anon';
    else
      perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
    end if;
  end $f$;
  create function pg_temp.admin() returns void language plpgsql as $f$
  begin
    execute 'reset role';
    perform set_config('request.jwt.claims', '', true);
  end $f$;
  create function pg_temp.ok(p_cond boolean, p_name text, p_detail text default '') returns void language plpgsql as $f$
  begin
    insert into _r (name, ok, detail) values (p_name, coalesce(p_cond, false), coalesce(p_detail, ''));
  end $f$;
  create function pg_temp.try(p_sql text) returns text language plpgsql as $f$
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    return sqlerrm;
  end $f$;
  create function pg_temp.denied(p_sql text, p_name text, p_frag text default '') returns void language plpgsql as $f$
  declare v text := pg_temp.try(p_sql);
  begin
    perform pg_temp.ok(v <> 'OK' and (p_frag = '' or v ilike '%' || p_frag || '%'), p_name, v);
  end $f$;
  create function pg_temp.allowed(p_sql text, p_name text) returns void language plpgsql as $f$
  declare v text := pg_temp.try(p_sql);
  begin
    perform pg_temp.ok(v = 'OK', p_name, v);
  end $f$;
  grant execute on all functions in schema pg_temp to public;

  -- ---------------------------------------------------------------- fixtures
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  select u.id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u.email, jsonb_build_object('full_name', u.name), now(), now()
  from (values (v_tre, 'tre@t.test', 'Tobi Treasurer'), (v_pres, 'pres@t.test', 'Paul President'), (v_sec, 'sec@t.test', 'Sena Secretary'),
               (v_lead, 'lead@t.test', 'Lami Leader'), (v_md, 'md@t.test', 'Mo Director'), (v_mem, 'esi@t.test', 'Esi Soprano'), (v_mem2, 'abla@t.test', 'Abla Alto'),
               (v_sa, 'sa@t.test', 'Sam Super'), (v_oadm, 'oadm@t.test', 'Ola OrgAdmin'), (v_c3, 'other@t.test', 'Kofi Other')) as u(id, email, name);
  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  select id into v_sop from public.sections where choir_id = v_choir and name = 'Soprano';
  select id into v_alto from public.sections where choir_id = v_choir and name = 'Alto';
  update public.role_assignments set status = 'revoked' where role_id = (select id from public.roles where is_system and code = 'super_admin') and status = 'active';
  insert into public.organisations (name, slug) values ('Other Test Parish', 'other-test-parish') returning id into v_org3;
  insert into public.choirs (organisation_id, name, slug) values (v_org3, 'Other Test Choir', 'other-test-choir') returning id into v_choir3;
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id, section_id)
  select x.u, r.id, x.scope, x.org, x.ch, x.sec from (values
    (v_tre, 'treasurer', 'choir', v_org, v_choir, null::uuid), (v_pres, 'president', 'choir', v_org, v_choir, null), (v_sec, 'secretary', 'choir', v_org, v_choir, null),
    (v_lead, 'section_leader', 'choir', v_org, v_choir, v_sop), (v_md, 'music_director', 'choir', v_org, v_choir, null), (v_c3, 'choir_admin', 'choir', v_org3, v_choir3, null),
    (v_sa, 'super_admin', 'platform', null::uuid, null::uuid, null), (v_oadm, 'org_admin', 'organisation', v_org, null, null)) as x(u, code, scope, org, ch, sec)
  join public.roles r on r.is_system and r.code = x.code;
  insert into public.memberships (choir_id, organisation_id, user_id, full_name, status, section_id, joined_on) values
    (v_choir, v_org, v_mem, 'Esi Soprano', 'active', v_sop, current_date - 10),
    (v_choir, v_org, v_mem2, 'Abla Alto', 'active', v_alto, current_date - 400),
    (v_choir, v_org, null, 'Ama Soprano', 'on_leave', v_sop, null);
  select id into v_m1 from public.memberships where user_id = v_mem;
  select id into v_m2 from public.memberships where user_id = v_mem2;
  -- events: one past with register and programme, one upcoming with replies, one draft
  insert into public.events (choir_id, organisation_id, title, category, starts_at, ends_at, timezone, status, rsvp_enabled)
  values (v_choir, v_org, 'Past Mass T7', 'Mass', now() - interval '3 days', now() - interval '3 days' + interval '2 hours', 'Africa/Accra', 'completed', false) returning id into v_ev1;
  insert into public.events (choir_id, organisation_id, title, category, starts_at, ends_at, timezone, status, rsvp_enabled)
  values (v_choir, v_org, 'Next Rehearsal T7', 'Rehearsal', now() + interval '3 days', now() + interval '3 days' + interval '2 hours', 'Africa/Accra', 'published', true) returning id into v_ev2;
  insert into public.events (choir_id, organisation_id, title, category, starts_at, ends_at, timezone, status)
  values (v_choir, v_org, 'Secret Draft T7', 'Concert', now() + interval '5 days', now() + interval '5 days' + interval '2 hours', 'Africa/Accra', 'draft') returning id into v_ev3;
  insert into public.event_rsvps (event_id, choir_id, membership_id, member_name, response) values (v_ev2, v_choir, v_m2, 'Abla Alto', 'yes');
  insert into public.attendance_sessions (choir_id, organisation_id, event_id, event_title, event_date, status, roster, marks)
  values (v_choir, v_org, v_ev1, 'Past Mass T7', current_date - 3, 'closed',
    jsonb_build_array(jsonb_build_object('membership_id', v_m1), jsonb_build_object('membership_id', v_m2)),
    jsonb_build_object(v_m1::text, jsonb_build_object('status', 'present'), v_m2::text, jsonb_build_object('status', 'absent')));
  insert into public.programmes (choir_id, organisation_id, event_id, title, status, content)
  values (v_choir, v_org, v_ev1, 'Past Mass T7 programme', 'completed', jsonb_build_object('slots', jsonb_build_array(
    jsonb_build_object('id', 's1', 'name', 'Entrance', 'items', jsonb_build_array(jsonb_build_object('id', 'i1', 'title', 'Zz Test Hymn T7', 'composer', 'Anon', 'performed', 'performed'))),
    jsonb_build_object('id', 's2', 'name', 'Recessional', 'items', jsonb_build_array(jsonb_build_object('id', 'i2', 'title', 'Zz Test Hymn T7', 'performed', 'skipped'))))));
  insert into public.membership_applications (choir_id, organisation_id, user_id, full_name, status)
  select v_choir, v_org, v_c3, 'Kofi Other', 'submitted';

  -- ---------------------------------------------------------------- dashboard
  perform pg_temp.act(v_tre);
  v_tx := public.finance_entry_save(v_choir, null, jsonb_build_object('transaction_type', 'income', 'category', 'Dues', 'amount_minor', 500));
  v_j := public.choir_dashboard(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'tasks') t where t ->> 'key' = 'my_entries'), 'the treasurer is reminded of their own drafts', v_j::text);
  perform pg_temp.ok(v_j -> 'figures' ? 'finance', 'and sees this year''s finance figures');
  perform public.finance_entry_decide(v_choir, v_tx, 'submit');
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.choir_dashboard(v_choir) -> 'tasks') t where t ->> 'key' = 'finance'), 'nobody is asked to approve their own entry');
  perform pg_temp.act(v_pres);
  v_j := public.choir_dashboard(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'tasks') t where t ->> 'key' = 'finance' and (t ->> 'count')::int >= 1), 'the president is asked to approve it', v_j::text);
  perform pg_temp.act(v_sec);
  v_j := public.choir_dashboard(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'tasks') t where t ->> 'key' = 'applications'), 'the secretary sees applications waiting');
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(v_j -> 'tasks') t where t ->> 'key' = 'finance') and not (v_j -> 'figures' ? 'finance'), 'but nothing of finance');
  perform pg_temp.ok((v_j -> 'figures' -> 'members' ->> 'on_register')::int >= 3, 'and sees member counts');
  perform pg_temp.act(v_mem);
  v_j := public.choir_dashboard(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'tasks') t where t ->> 'key' = 'rsvp'), 'a member is asked to reply to an event', v_j::text);
  perform pg_temp.ok((v_j -> 'figures' -> 'my_attendance' ->> 'came')::int = 1, 'and sees their own attendance');
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(v_j -> 'figures' -> 'next_events') e where e ->> 'title' = 'Secret Draft T7'), 'draft events never show on the dashboard');
  perform pg_temp.ok(jsonb_array_length(v_j -> 'tasks') <= 2 and not (v_j -> 'figures' ? 'finance') and not (v_j -> 'figures' ? 'members'), 'a member sees no officer tasks or figures');
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.choir_dashboard(v_choir) -> 'tasks') t where t ->> 'key' = 'rsvp'), 'someone who already replied is not asked again');
  perform pg_temp.act(v_c3);
  perform pg_temp.denied(format($$select public.choir_dashboard(%L)$$, v_choir), 'another organisation cannot open the dashboard');

  -- ---------------------------------------------------------------- reports
  perform pg_temp.act(v_lead);
  v_j := public.report_catalog(v_choir);
  perform pg_temp.ok((select array_agg(r ->> 'key' order by r ->> 'key') from jsonb_array_elements(v_j -> 'reports') r) = array['membership', 'sections'], 'a section leader gets the membership and sections reports, not whole-choir participation', v_j::text);
  v_j := public.report_run(v_choir, 'membership');
  perform pg_temp.ok(jsonb_array_length(v_j -> 'rows') = 2 and not exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'section' <> 'Soprano'), 'and sees only their own section''s members', v_j::text);
  perform pg_temp.ok(not (public.report_catalog(v_choir) ->> 'can_export')::boolean and (public.report_export(v_choir, 'membership') ->> 'denied')::boolean, 'exporting needs reports.export');
  perform pg_temp.denied(format($$select public.report_run(%L, 'repertoire')$$, v_choir), 'a section leader cannot run the repertoire report');
  perform pg_temp.act(v_sec);
  v_j := public.report_run(v_choir, 'membership', jsonb_build_object('status', 'active'));
  perform pg_temp.ok(jsonb_array_length(v_j -> 'rows') = 2, 'the secretary sees the whole choir, filtered by status', v_j::text);
  v_j := public.report_run(v_choir, 'membership', jsonb_build_object('joined_in_period', true, 'from', current_date - 30, 'to', current_date));
  perform pg_temp.ok(jsonb_array_length(v_j -> 'rows') = 1 and v_j -> 'rows' -> 0 ->> 'full_name' = 'Esi Soprano', 'and who joined in a period');
  v_j := public.report_run(v_choir, 'sections');
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'section' = 'Soprano' and (r ->> 'total')::int = 2 and (r ->> 'on_leave')::int = 1), 'the sections report counts by status', v_j::text);
  v_j := public.report_export(v_choir, 'participation', jsonb_build_object('from', current_date - 7, 'to', current_date + 7));
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'title' = 'Past Mass T7' and (r ->> 'present')::int = 1 and (r ->> 'absent')::int = 1)
    and exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'title' = 'Next Rehearsal T7' and (r ->> 'yes')::int = 1)
    and not exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'title' = 'Secret Draft T7'), 'participation counts replies and attendance, never drafts', v_j::text);
  perform pg_temp.denied(format($$select public.report_run(%L, 'nonsense')$$, v_choir), 'unknown reports are refused', 'unknown');
  perform pg_temp.denied(format($$select public.report_run(%L, 'membership', '{"from":"2026-05-01","to":"2026-01-01"}')$$, v_choir), 'a period ending before it starts is refused', 'before its start');
  perform pg_temp.act(v_md);
  v_j := public.report_run(v_choir, 'repertoire', jsonb_build_object('from', current_date - 7, 'to', current_date));
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'title' = 'Zz Test Hymn T7' and (r ->> 'planned')::int = 2 and (r ->> 'sung')::int = 1), 'repertoire counts planned and sung', v_j::text);
  perform pg_temp.act(v_tre);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.report_catalog(v_choir) -> 'reports') r where r ->> 'key' in ('repertoire', 'audit', 'participation'))
    and exists (select 1 from jsonb_array_elements(public.report_catalog(v_choir) -> 'elsewhere') e where e ->> 'title' like 'Income%'), 'the treasurer gets no repertoire, audit or participation report and is pointed to the finance reports');
  perform pg_temp.ok((public.report_export(v_choir, 'audit') ->> 'denied')::boolean, 'and refused the audit export');
  perform pg_temp.act(v_pres);
  perform pg_temp.ok(jsonb_array_length(public.report_run(v_choir, 'audit', jsonb_build_object('outcome', 'denied')) -> 'rows') >= 2, 'the president sees refused actions in the audit report');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'report.export' and outcome = 'success' and actor_id = v_sec)
    and exists (select 1 from public.audit_log where action = 'report.export' and outcome = 'denied' and actor_id = v_lead), 'every report export and refusal is recorded');

  -- organisation
  perform pg_temp.act(v_oadm);
  v_j := public.org_report_run(v_org);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'choir' = 'Angelic Choir' and (r ->> 'attendance') = '50'), 'the organisation administrator sees each choir with its attendance', v_j::text);
  perform pg_temp.ok(not (public.org_report_export(v_org) ? 'denied'), 'and can export it');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.org_report_run(%L)$$, v_org), 'a choir officer cannot run the organisation report');
  perform pg_temp.act(v_c3);
  perform pg_temp.denied(format($$select public.org_report_run(%L)$$, v_org), 'nor can another organisation');

  -- ---------------------------------------------------------------- calendar link
  perform pg_temp.act(v_mem);
  v_j := public.calendar_feed_create(v_choir);
  v_tok := v_j ->> 'token';
  perform pg_temp.ok(char_length(v_tok) = 64 and not exists (select 1 from public.calendar_feeds where token_hash = v_tok), 'a member makes a calendar link; only its hash is stored');
  perform pg_temp.ok((public.calendar_feed_mine(v_choir) -> 'feed' ->> 'hint') = right(v_tok, 4), 'and later sees only its last four characters');
  perform pg_temp.act(null);
  v_j := public.calendar_feed_events(v_tok);
  perform pg_temp.ok(v_j ->> 'name' = 'Angelic Choir' and exists (select 1 from jsonb_array_elements(v_j -> 'events') e where e ->> 'title' = 'Next Rehearsal T7')
    and not exists (select 1 from jsonb_array_elements(v_j -> 'events') e where e ->> 'title' = 'Secret Draft T7'), 'the calendar app gets published events without signing in, never drafts', left(v_j::text, 300));
  perform pg_temp.ok(not (v_j::text ilike '%Zz Test Hymn%' or v_j::text ilike '%Abla%'), 'and nothing of programmes or replies');
  perform pg_temp.ok(public.calendar_feed_events('nonsense') is null and public.calendar_feed_events(repeat('a', 64)) is null, 'a wrong or malformed token gets nothing');
  perform pg_temp.denied($$select public.choir_dashboard(gen_random_uuid())$$, 'the anonymous role can call nothing else');
  perform pg_temp.act(v_mem);
  v_tok2 := public.calendar_feed_create(v_choir) ->> 'token';
  perform pg_temp.act(null);
  perform pg_temp.ok(public.calendar_feed_events(v_tok) is null and public.calendar_feed_events(v_tok2) is not null, 'a new link stops the old one');
  perform pg_temp.admin();
  update public.memberships set archived = true where id = v_m1;
  perform pg_temp.act(null);
  perform pg_temp.ok(public.calendar_feed_events(v_tok2) is null, 'the link stops working when the person leaves the choir');
  perform pg_temp.admin();
  update public.memberships set archived = false where id = v_m1;
  perform pg_temp.act(v_mem);
  perform public.calendar_feed_revoke(v_choir);
  perform pg_temp.act(null);
  perform pg_temp.ok(public.calendar_feed_events(v_tok2) is null, 'and when they stop it');
  perform pg_temp.act(v_c3);
  perform pg_temp.denied(format($$select public.calendar_feed_create(%L)$$, v_choir), 'nobody outside the choir can make a link');

  -- ---------------------------------------------------------------- health and backup
  perform pg_temp.act(v_oadm);
  perform pg_temp.denied($$select public.system_health()$$, 'health checks are for the Super Administrator');
  perform pg_temp.ok((public.system_backup('I want a copy of everything') ->> 'denied')::boolean, 'so are backups');
  perform pg_temp.denied($$select public.system_backup_counts()$$, 'and backup counts');
  perform pg_temp.act(v_sa);
  v_j := public.system_health();
  perform pg_temp.ok(jsonb_array_length(v_j -> 'checks') >= 14 and exists (select 1 from jsonb_array_elements(v_j -> 'checks') c where c ->> 'check' = 'super_admin' and (c ->> 'count')::int = 0), 'the Super Administrator runs the health checks', left(v_j::text, 300));
  perform pg_temp.denied($$select public.system_backup('x')$$, 'a backup needs a reason', 'why');
  v_j := public.system_backup('Monthly backup before go-live');
  perform pg_temp.ok(v_j ->> 'format' = 'choir360-backup/1' and jsonb_array_length(v_j -> 'tables' -> 'memberships') = (public.system_backup_counts() ->> 'memberships')::int
    and v_j -> 'tables' ? 'welfare_cases' and not (v_j -> 'tables' ? 'file_open_grants'), 'a backup holds every table, matching the live counts');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'system.backup' and outcome = 'success' and actor_id = v_sa and reason = 'Monthly backup before go-live')
    and exists (select 1 from public.audit_log where action = 'system.backup' and outcome = 'denied' and actor_id = v_oadm), 'backups and refused backups are recorded with the reason');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'\n' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'\n' || v_report, '');
end
$test$;

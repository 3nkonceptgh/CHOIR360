-- Phase 4 database tests (calendar, events, replies, programmes).
--   node scripts/run-db-tests.mjs tests/phase4.sql
-- One statement that always ends by raising, so everything is rolled back.
do $test$
declare
  v_sec uuid := gen_random_uuid(); v_md uuid := gen_random_uuid(); v_pres uuid := gen_random_uuid(); v_tre uuid := gen_random_uuid();
  v_mem uuid := gen_random_uuid(); v_mem2 uuid := gen_random_uuid(); v_c3 uuid := gen_random_uuid();
  v_org uuid; v_choir uuid; v_sop uuid; v_alto uuid; v_org3 uuid; v_choir3 uuid; v_m1 uuid;
  v_song uuid; v_ver uuid; v_song3 uuid; v_ev uuid; v_ev2 uuid; v_series uuid; v_third uuid; v_prog uuid;
  v_day date; v_j jsonb; v_content jsonb; v_txt text;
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
  from (values (v_sec, 'sec@t.test', 'Sena Secretary'), (v_md, 'md@t.test', 'Mary Director'), (v_pres, 'pres@t.test', 'Paul President'),
               (v_tre, 'tre@t.test', 'Tobi Treasurer'), (v_mem, 'esi@t.test', 'Esi Soprano'), (v_mem2, 'abla@t.test', 'Abla Alto'),
               (v_c3, 'other@t.test', 'Kofi Other')) as u(id, email, name);
  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  select id into v_sop from public.sections where choir_id = v_choir and name = 'Soprano';
  select id into v_alto from public.sections where choir_id = v_choir and name = 'Alto';
  update public.role_assignments set status = 'revoked' where role_id = (select id from public.roles where is_system and code = 'super_admin') and status = 'active';
  insert into public.organisations (name, slug) values ('Other Test Parish', 'other-test-parish') returning id into v_org3;
  insert into public.choirs (organisation_id, name, slug) values (v_org3, 'Other Test Choir', 'other-test-choir') returning id into v_choir3;
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id)
  select x.u, r.id, 'choir', x.org, x.ch from (values
    (v_sec, 'secretary', v_org, v_choir), (v_md, 'music_director', v_org, v_choir), (v_pres, 'president', v_org, v_choir),
    (v_tre, 'treasurer', v_org, v_choir), (v_c3, 'choir_admin', v_org3, v_choir3)) as x(u, code, org, ch)
  join public.roles r on r.is_system and r.code = x.code;
  insert into public.memberships (choir_id, organisation_id, user_id, full_name, status, section_id) values
    (v_choir, v_org, v_mem, 'Esi Soprano', 'active', v_sop), (v_choir, v_org, v_mem2, 'Abla Alto', 'active', v_alto);
  select id into v_m1 from public.memberships where user_id = v_mem;
  -- songs: one published Angelic song, one belonging to another organisation
  insert into public.songs (owner_scope, owner_organisation_id, owner_choir_id, visibility, status, title, title_key, composer, published_at)
  values ('choir', v_org, v_choir, 'choir', 'published', 'Test Gloria', 'gloria test', 'Anon', now()) returning id into v_song;
  insert into public.song_versions (song_id, version_number, version_label) values (v_song, 1, 'Original') returning id into v_ver;
  insert into public.songs (owner_scope, owner_organisation_id, owner_choir_id, visibility, status, title, title_key, published_at)
  values ('choir', v_org3, v_choir3, 'choir', 'published', 'Foreign Song', 'foreign song', now()) returning id into v_song3;
  insert into public.song_versions (song_id, version_number, version_label) values (v_song3, 1, 'Original');
  update public.settings set value = 'no' where key = 'programme_self_approval';
  v_day := (now() at time zone 'Africa/Accra')::date + 1;

  -- ---------------------------------------------------------------- events
  perform pg_temp.act(v_sec);
  v_j := public.event_save(v_choir, null, jsonb_build_object('title', 'Thursday rehearsal', 'category', 'Rehearsal', 'venue', 'Parish Hall',
          'start_date', v_day, 'start_time', '18:00', 'rsvp_enabled', true, 'target_section_ids', jsonb_build_array(v_sop)));
  v_ev := (v_j ->> 'id')::uuid;
  perform pg_temp.admin();
  perform pg_temp.ok((select starts_at from public.events where id = v_ev) = (v_day + time '18:00') at time zone 'Africa/Accra', 'start stored from the choir''s wall-clock time');
  perform pg_temp.ok((select ends_at - starts_at from public.events where id = v_ev) = interval '2 hours', 'no end time: two hours');
  perform pg_temp.ok((select status from public.events where id = v_ev) = 'draft', 'new event is a draft');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.event_save(%L, null, jsonb_build_object('title','Bad','category','Rehearsal','start_date',%L,'start_time','25:00'))$$, v_choir, v_day), 'impossible time refused', 'time');
  perform pg_temp.denied(format($$select public.event_save(%L, null, jsonb_build_object('title','Bad','category','Party','start_date',%L,'start_time','10:00'))$$, v_choir, v_day), 'unknown category refused', 'category');
  perform pg_temp.denied(format($$select public.event_save(%L, null, jsonb_build_object('title','Bad','category','Mass','start_date',%L,'start_time','10:00','end_time','09:00'))$$, v_choir, v_day), 'end before start refused', 'after the start');
  perform pg_temp.denied(format($$select public.event_save(%L, null, jsonb_build_object('title','Bad','category','Mass','start_date',%L,'start_time','10:00','target_section_ids',jsonb_build_array(gen_random_uuid())))$$, v_choir, v_day), 'section of another choir refused', 'sections of this choir');
  v_j := public.event_save(v_choir, null, jsonb_build_object('title', 'Same hall', 'category', 'Meeting', 'venue', 'parish  hall', 'start_date', v_day, 'start_time', '19:00'));
  perform pg_temp.ok(jsonb_array_length(v_j -> 'warnings') = 1 and v_j -> 'warnings' -> 0 ->> 'why' = 'same venue', 'overlapping booking of the same venue is warned about (not blocked)', v_j::text);

  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from public.events where id = v_ev), 'member cannot see a draft event');
  perform pg_temp.act(v_tre);
  perform pg_temp.ok(exists (select 1 from public.events where id = v_ev), 'treasurer (events.view) sees drafts');
  perform pg_temp.denied(format($$select public.event_set_status(%L, %L, 'publish')$$, v_choir, v_ev), 'treasurer cannot publish');
  perform pg_temp.act(v_sec);
  perform public.event_set_status(v_choir, v_ev, 'publish');
  perform pg_temp.denied(format($$select public.event_set_status(%L, %L, 'complete')$$, v_choir, v_ev), 'an event cannot be completed before it starts', 'not started');

  -- replies
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.events where id = v_ev), 'member sees the published event');
  perform pg_temp.allowed(format($$select public.event_rsvp(%L, %L, 'yes', 'Will be 10 minutes late')$$, v_choir, v_ev), 'Soprano member replies yes');
  perform pg_temp.ok((select response from public.event_rsvps where event_id = v_ev) = 'yes', 'member sees their own reply');
  perform pg_temp.act(v_mem2);
  perform pg_temp.denied(format($$select public.event_rsvp(%L, %L, 'yes')$$, v_choir, v_ev), 'Alto member cannot reply to a Soprano-only event', 'other sections');
  perform pg_temp.ok((select count(*) from public.event_rsvps) = 0, 'members do not see other people''s replies');
  perform pg_temp.act(v_sec);
  v_j := public.event_rsvp_list(v_choir, v_ev);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j) e where e ->> 'full_name' = 'Esi Soprano' and e ->> 'response' = 'yes')
    and not exists (select 1 from jsonb_array_elements(v_j) e where e ->> 'full_name' = 'Abla Alto'), 'reply list shows the members the event is for, with answers');
  perform pg_temp.allowed(format($$select public.event_rsvp_for(%L, %L, %L, 'no', 'Phoned in')$$, v_choir, v_ev, v_m1), 'secretary records a reply for a member');
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.event_rsvp_list(%L, %L)$$, v_choir, v_ev), 'treasurer cannot see everyone''s replies');
  perform pg_temp.act(v_sec);
  perform public.event_save(v_choir, v_ev, jsonb_build_object('title', 'Thursday rehearsal', 'category', 'Rehearsal', 'venue', 'Parish Hall',
          'start_date', v_day, 'start_time', '18:00', 'rsvp_enabled', true, 'rsvp_deadline', v_day - 2, 'target_section_ids', jsonb_build_array(v_sop)));
  perform pg_temp.act(v_mem);
  perform pg_temp.denied(format($$select public.event_rsvp(%L, %L, 'maybe')$$, v_choir, v_ev), 'replies after the deadline refused', 'passed');

  -- series
  perform pg_temp.act(v_sec);
  v_j := public.event_save(v_choir, null, jsonb_build_object('title', 'Weekly rehearsal', 'category', 'Rehearsal', 'start_date', v_day, 'start_time', '17:30', 'end_time', '19:30'),
          jsonb_build_object('frequency', 'weekly', 'until', v_day + 56));
  v_series := (v_j ->> 'series_id')::uuid;
  perform pg_temp.ok((v_j ->> 'count')::int = 9, 'weekly series for 8 weeks makes 9 events', v_j::text);
  select id into v_third from public.events where series_id = v_series order by starts_at offset 2 limit 1;
  v_j := public.event_set_status(v_choir, v_third, 'publish', '', 'following');
  perform pg_temp.ok((v_j ->> 'count')::int = 7, 'publish "this and following" publishes 7 of 9', v_j::text);
  perform pg_temp.admin();
  perform pg_temp.ok((select count(*) from public.events where series_id = v_series and status = 'draft') = 2, 'earlier events of the series stay drafts');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.event_save(%L, null, jsonb_build_object('title','Monthly','category','Mass','start_date',%L,'start_time','09:00'), '{"frequency":"daily","until":"2099-01-01"}')$$, v_choir, v_day), 'unknown repeat refused', 'how often');
  perform pg_temp.denied(format($$select public.event_set_status(%L, %L, 'cancel', '')$$, v_choir, v_third), 'cancelling needs a reason', 'why');
  perform public.event_set_status(v_choir, v_third, 'cancel', 'Hall booked', 'one');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok((select cancel_reason from public.events where id = v_third) = 'Hall booked', 'members see a cancelled event and why');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok(not exists (select 1 from public.events where choir_id = v_choir), 'another organisation sees none of these events');
  perform pg_temp.denied(format($$select public.event_save(%L, null, jsonb_build_object('title','Planted','category','Mass','start_date',%L,'start_time','09:00'))$$, v_choir, v_day), 'cannot add events to another choir');

  -- ---------------------------------------------------------------- programmes
  perform pg_temp.act(v_md);
  v_ev2 := (public.event_save(v_choir, null, jsonb_build_object('title', 'Sunday Mass', 'category', 'Mass', 'start_date', v_day + 3, 'start_time', '09:00')) ->> 'id')::uuid;
  v_prog := public.programme_create(v_choir, v_ev2, '', 'builtin:mass');
  perform pg_temp.denied(format($$select public.programme_create(%L, %L, '', 'builtin:blank')$$, v_choir, v_ev2), 'one programme per event', 'already has');
  perform pg_temp.admin();
  perform pg_temp.ok(jsonb_array_length((select content -> 'slots' from public.programmes where id = v_prog)) = 12, 'Mass template gives 12 slots');
  perform pg_temp.ok((select title from public.programmes where id = v_prog) = 'Sunday Mass', 'programme takes the event title');
  select content into v_content from public.programmes where id = v_prog;
  perform pg_temp.act(v_md);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.programme_song_options(v_choir)) e where e ->> 'id' = v_song::text)
    and not exists (select 1 from jsonb_array_elements(public.programme_song_options(v_choir)) e where e ->> 'id' = v_song3::text), 'song picker offers only songs this choir may use');
  perform pg_temp.denied(format($$select public.programme_save(%L, %L, 'Sunday Mass', '', jsonb_build_object('slots', jsonb_build_array(jsonb_build_object('name','Gloria','items',jsonb_build_array(jsonb_build_object('song_id', %L))))))$$, v_choir, v_prog, v_song3),
    'a song from another organisation is refused', 'not available');
  v_content := jsonb_set(v_content, '{slots,2,items}', jsonb_build_array(jsonb_build_object('song_id', v_song, 'section_id', v_sop, 'note', 'Soprano descant')));
  v_j := public.programme_save(v_choir, v_prog, 'Sunday Mass', 'Bring folders', v_content);
  perform pg_temp.ok((v_j ->> 'item_count')::int = 1, 'programme saved with one song');
  perform pg_temp.admin();
  perform pg_temp.ok((select content -> 'slots' -> 2 -> 'items' -> 0 ->> 'title' from public.programmes where id = v_prog) = 'Test Gloria'
    and (select content -> 'slots' -> 2 -> 'items' -> 0 ->> 'song_version_id' from public.programmes where id = v_prog) = v_ver::text, 'the selection keeps the song title and pins its version');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from public.programmes where id = v_prog), 'members do not see a draft programme');
  perform pg_temp.act(v_md);
  perform public.programme_set_status(v_choir, v_prog, 'submit');
  perform pg_temp.denied(format($$select public.programme_save(%L, %L, 'Changed', '', '{"slots":[]}')$$, v_choir, v_prog), 'a submitted programme cannot be edited', 'Reopen');
  perform pg_temp.act(v_pres);
  perform pg_temp.denied(format($$select public.programme_set_status(%L, %L, 'return', '')$$, v_choir, v_prog), 'returning needs a note', 'change');
  perform public.programme_set_status(v_choir, v_prog, 'return', 'Add a Communion hymn');
  perform pg_temp.act(v_md);
  perform public.programme_save(v_choir, v_prog, 'Sunday Mass', 'Bring folders', v_content);
  perform public.programme_set_status(v_choir, v_prog, 'submit');
  perform pg_temp.admin();
  -- the Music Director also becomes President, to show that holding approve rights does not let you approve your own submission
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id)
  select v_md, id, 'choir', v_org, v_choir from public.roles where is_system and code = 'president';
  perform pg_temp.act(v_md);
  perform pg_temp.denied(format($$select public.programme_set_status(%L, %L, 'approve')$$, v_choir, v_prog), 'the submitter cannot approve their own programme', 'another officer');
  perform pg_temp.act(v_pres);
  perform public.programme_set_status(v_choir, v_prog, 'approve');
  perform pg_temp.denied(format($$select public.programme_set_status(%L, %L, 'publish')$$, v_choir, v_prog), 'cannot publish before the event is published', 'Publish the event first');
  perform public.event_set_status(v_choir, v_ev2, 'publish');
  perform pg_temp.allowed(format($$select public.programme_set_status(%L, %L, 'publish')$$, v_choir, v_prog), 'president publishes the programme');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.programmes where id = v_prog and status = 'published'), 'members see the published programme');
  perform pg_temp.denied(format($$select public.programme_set_status(%L, %L, 'reopen')$$, v_choir, v_prog), 'members cannot change programmes', 'not found');
  perform pg_temp.act(v_md);
  perform pg_temp.denied(format($$select public.programme_set_status(%L, %L, 'complete')$$, v_choir, v_prog), 'cannot complete before the event', 'not taken place');
  select content -> 'slots' -> 2 -> 'items' -> 0 ->> 'id' into v_txt from public.programmes where id = v_prog;
  perform pg_temp.allowed(format($$select public.programme_record(%L, %L, jsonb_build_array(jsonb_build_object('item_id', %L, 'performed', 'skipped', 'performed_note', 'Ran late')))$$, v_choir, v_prog, v_txt), 'music director records what was sung');
  perform pg_temp.admin();
  perform pg_temp.ok((select content -> 'slots' -> 2 -> 'items' -> 0 ->> 'performed' from public.programmes where id = v_prog) = 'skipped', 'the record is kept on the selection');
  perform pg_temp.act(v_md);
  perform public.programme_set_status(v_choir, v_prog, 'reopen');
  perform pg_temp.admin();
  perform pg_temp.ok((select status || ' v' || version_number from public.programmes where id = v_prog) = 'draft v2', 'reopening returns to draft with a new version number');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from public.programmes where id = v_prog), 'a reopened programme is hidden from members again');

  -- templates
  perform pg_temp.act(v_md);
  perform pg_temp.allowed(format($$select public.programme_template_save(%L, null, 'Our Sunday order', array['Entrance','Gloria','Communion','Recessional'])$$, v_choir), 'music director saves a template');
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.programme_templates_list(v_choir)) e where e ->> 'name' = 'Our Sunday order'), 'the template is offered');
  perform pg_temp.act(v_mem);
  perform pg_temp.denied(format($$select public.programme_templates_list(%L)$$, v_choir), 'members cannot see templates');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok(not exists (select 1 from public.programmes where choir_id = v_choir), 'another organisation sees none of these programmes');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'\n' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'\n' || v_report, '');
end
$test$;

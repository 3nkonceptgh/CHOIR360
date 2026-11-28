-- Phase 2 database tests (members, applications, leadership, committees, patrons).
--   node scripts/run-db-tests.mjs tests/phase2.sql
-- One statement that always ends by raising, so everything is rolled back.
do $test$
declare
  v_s uuid := gen_random_uuid();    -- super admin
  v_c uuid := gen_random_uuid();    -- choir admin, Angelic
  v_sec uuid := gen_random_uuid();  -- secretary, Angelic
  v_t uuid := gen_random_uuid();    -- treasurer, Angelic (register but not sensitive)
  v_l uuid := gen_random_uuid();    -- section leader, Soprano
  v_mem uuid := gen_random_uuid();  -- ordinary member with a login (added by email)
  v_ap uuid := gen_random_uuid();   -- applicant
  v_x uuid := gen_random_uuid();    -- outsider
  v_o uuid := gen_random_uuid();    -- org admin, CTK
  v_c2 uuid := gen_random_uuid();   -- choir admin of St Cecilia (same organisation)
  v_c3 uuid := gen_random_uuid();   -- choir admin in another organisation
  v_org uuid; v_choir uuid; v_sop uuid; v_alto uuid; v_choir2 uuid; v_org3 uuid; v_choir3 uuid;
  r_super uuid; r_cadmin uuid; r_sec uuid; r_tre uuid; r_lead uuid; r_org uuid;
  v_ama uuid; v_kofi uuid; v_yaw uuid; v_memrow uuid; v_app uuid; v_app2 uuid; v_pres uuid; v_term uuid; v_comm uuid; v_seat uuid;
  v_pat uuid; v_pat2 uuid;
  v_j jsonb; v_txt text; v_n int; v_b boolean;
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
  from (values (v_s, 'super@t.test', 'Sam Super'), (v_c, 'cadmin@t.test', 'Cora Admin'), (v_sec, 'sec@t.test', 'Sena Secretary'),
               (v_t, 'tre@t.test', 'Tobi Treasurer'), (v_l, 'lead@t.test', 'Lami Leader'), (v_mem, 'esi@t.test', 'Esi Member'),
               (v_ap, 'kwame@t.test', 'Kwame Applicant'), (v_x, 'out@t.test', 'Xavi Outsider'), (v_o, 'org@t.test', 'Olu Org'),
               (v_c2, 'cecilia@t.test', 'Ceci Admin'), (v_c3, 'other@t.test', 'Kofi Other')) as u(id, email, name);
  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  select id into v_sop from public.sections where choir_id = v_choir and name = 'Soprano';
  select id into v_alto from public.sections where choir_id = v_choir and name = 'Alto';
  select id into r_super from public.roles where is_system and code = 'super_admin';
  select id into r_cadmin from public.roles where is_system and code = 'choir_admin';
  select id into r_sec from public.roles where is_system and code = 'secretary';
  select id into r_tre from public.roles where is_system and code = 'treasurer';
  select id into r_lead from public.roles where is_system and code = 'section_leader';
  select id into r_org from public.roles where is_system and code = 'org_admin';
  update public.role_assignments set status = 'revoked' where role_id = r_super and status = 'active';
  insert into public.choirs (organisation_id, name, slug, member_no_prefix) values (v_org, 'St Cecilia Test Choir', 'st-cecilia-test', 'SC-') returning id into v_choir2;
  insert into public.organisations (name, slug) values ('Other Test Parish', 'other-test-parish') returning id into v_org3;
  insert into public.choirs (organisation_id, name, slug) values (v_org3, 'Other Test Choir', 'other-test-choir') returning id into v_choir3;
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id, section_id) values
    (v_s, r_super, 'platform', null, null, null),
    (v_o, r_org, 'organisation', v_org, null, null),
    (v_c, r_cadmin, 'choir', v_org, v_choir, null),
    (v_sec, r_sec, 'choir', v_org, v_choir, null),
    (v_t, r_tre, 'choir', v_org, v_choir, null),
    (v_l, r_lead, 'choir', v_org, v_choir, v_sop),
    (v_c2, r_cadmin, 'choir', v_org, v_choir2, null),
    (v_c3, r_cadmin, 'choir', v_org3, v_choir3, null);

  -- ---------------------------------------------------------------- the register
  perform pg_temp.act(v_c);
  v_j := public.member_create(v_choir, jsonb_build_object('full_name', 'Ama Mensah', 'phone', '024 123 4567', 'section_id', v_sop, 'gender', 'female',
          'date_of_birth', '1990-05-01', 'address', '12 Ring Road', 'emergency_contact_name', 'Kojo Mensah', 'emergency_contact_phone', '020 000 0001', 'notes', 'Prefers alto line'));
  v_ama := (v_j ->> 'id')::uuid;
  perform pg_temp.ok((v_j ->> 'created')::boolean and v_j ->> 'member_number' like 'AC-%' and length(v_j ->> 'member_number') = 7, 'member created with a choir member number', v_j::text);
  v_j := public.member_create(v_choir, '{"full_name":"Mensah Ama","phone":"+233 24 123 4567"}');
  perform pg_temp.ok(not (v_j ->> 'created')::boolean and v_j -> 'duplicates' -> 0 ->> 'id' = v_ama::text, 'same name in another order and same phone flagged as a likely duplicate', v_j::text);
  perform pg_temp.ok(v_j -> 'duplicates' -> 0 -> 'match' ? 'name' and v_j -> 'duplicates' -> 0 -> 'match' ? 'phone', 'duplicate says what matched');
  v_j := public.member_create(v_choir, '{"full_name":"Kofi Boateng","email":"kofi@t.test","section_id":null,"status":"active"}');
  v_kofi := (v_j ->> 'id')::uuid;
  perform pg_temp.denied(format($$select public.member_create(%L, '{"full_name":"Someone Else","email":"KOFI@t.test"}')$$, v_choir), 'email already on the register refused (any case)', 'already has this email');
  perform pg_temp.denied(format($$select public.member_create(%L, '{"full_name":"Bad Phone","phone":"12ab"}')$$, v_choir), 'invalid phone refused', 'valid phone');
  perform pg_temp.denied(format($$select public.member_create(%L, '{"full_name":"Future Join","joined_on":"2999-01-01"}')$$, v_choir), 'future join date refused', 'future');
  v_j := public.member_create(v_choir, jsonb_build_object('full_name', 'Esi Member', 'email', 'esi@t.test', 'section_id', v_alto));
  v_memrow := (v_j ->> 'id')::uuid;
  v_j := public.member_create(v_choir, jsonb_build_object('full_name', 'Yaw Pending', 'status', 'pending', 'section_id', v_sop));
  v_yaw := (v_j ->> 'id')::uuid;
  perform pg_temp.ok(v_j ->> 'member_number' = '', 'pending member gets no number yet');
  perform pg_temp.admin();
  perform pg_temp.ok((select user_id from public.memberships where id = v_memrow) = v_mem, 'record added with an account''s email is linked to that login');
  perform pg_temp.ok((select count(*) from public.membership_history where membership_id = v_ama and kind = 'created') = 1, 'creation written to member history');
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'member.create' and record_id = v_ama::text and actor_id = v_c), 'creation audited');
  perform pg_temp.ok((select notes from public.member_notes where membership_id = v_ama) = 'Prefers alto line', 'officer notes stored separately');

  -- who sees what
  perform pg_temp.act(v_sec);
  perform pg_temp.ok((select count(*) from public.memberships where choir_id = v_choir and id in (v_ama, v_kofi, v_memrow, v_yaw)) = 4, 'secretary sees the whole register');
  perform pg_temp.ok((select address from public.member_private where membership_id = v_ama) = '12 Ring Road', 'secretary sees sensitive details');
  perform pg_temp.ok((select count(*) from public.member_notes where membership_id = v_ama) = 1, 'secretary sees officers'' notes');
  perform pg_temp.act(v_t);
  perform pg_temp.ok((select count(*) from public.memberships where id in (v_ama, v_kofi, v_memrow, v_yaw)) = 4, 'treasurer sees the register');
  perform pg_temp.ok((select count(*) from public.member_private) = 0, 'treasurer cannot see sensitive details');
  perform pg_temp.ok((select count(*) from public.member_notes) = 0, 'treasurer cannot see officers'' notes');
  perform pg_temp.act(v_l);
  perform pg_temp.ok((select count(*) from public.memberships where id in (v_ama, v_yaw)) = 2 and not exists (select 1 from public.memberships where section_id is distinct from v_sop), 'section leader sees only Soprano members');
  perform pg_temp.ok((select count(*) from public.membership_history where membership_id = v_memrow) = 0, 'section leader cannot read history of an Alto member');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok((select count(*) from public.memberships) = 1 and exists (select 1 from public.memberships where id = v_memrow), 'member sees only their own record');
  v_j := public.session_me();
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'choirs') e where e ->> 'id' = v_choir::text and e ->> 'membership_id' = v_memrow::text),
    'membership opens the choir''s workspace');
  perform pg_temp.ok(jsonb_array_length(v_j -> 'choirs' -> 0 -> 'perms') = 0, 'a member holds no permissions');
  perform pg_temp.allowed(format($$select public.member_update_mine(%L, '{"phone":"055 555 5555","address":"House 4","emergency_contact_name":"Ato"}')$$, v_choir), 'member updates own contact details');
  perform pg_temp.ok((select address from public.member_private where membership_id = v_memrow) = 'House 4', 'member sees own private details');
  perform pg_temp.denied(format($$select public.member_update(%L, %L, '{"full_name":"Esi Queen"}')$$, v_choir, v_memrow), 'member cannot edit their record as an officer would');
  perform pg_temp.denied(format($$select public.member_update_mine(%L, '{"phone":""}')$$, v_choir), 'member must keep a phone number', 'phone');
  perform pg_temp.act(v_x);
  perform pg_temp.ok((select count(*) from public.memberships) = 0, 'outsider sees no members');
  perform pg_temp.denied(format($$select public.member_update_mine(%L, '{"phone":"0240000000"}')$$, v_choir), 'outsider has no membership to update', 'not a member');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok((select count(*) from public.memberships) = 0, 'choir admin elsewhere sees none of these members');
  perform pg_temp.denied(format($$select public.member_create(%L, '{"full_name":"Planted Member"}')$$, v_choir), 'cannot add members to another choir');

  -- section-limited editing
  perform pg_temp.act(v_l);
  perform pg_temp.allowed(format($$select public.member_update(%L, %L, '{"phone":"0277777777","voice_part":"Soprano 1"}')$$, v_choir, v_ama), 'section leader updates contact details in Soprano');
  perform pg_temp.denied(format($$select public.member_update(%L, %L, '{"full_name":"Renamed"}')$$, v_choir, v_ama), 'section leader cannot change a name', 'contact details only');
  perform pg_temp.denied(format($$select public.member_update(%L, %L, '{"phone":"0277777777"}')$$, v_choir, v_memrow), 'section leader cannot edit an Alto member', 'not found');
  perform pg_temp.denied(format($$select public.member_set_status(%L, %L, 'exited', null, 'x')$$, v_choir, v_ama), 'section leader cannot change status');

  -- status, section, number, archive
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.member_set_status(%L, %L, 'inactive', null, '')$$, v_choir, v_ama), 'status change to inactive needs a reason', 'reason');
  v_j := public.member_set_status(v_choir, v_yaw, 'active', null, '');
  perform pg_temp.ok(v_j ->> 'member_number' like 'AC-%', 'admission issues a member number');
  perform public.member_set_status(v_choir, v_kofi, 'exited', current_date - 3, 'Moved abroad');
  perform pg_temp.ok((select left_on from public.memberships where id = v_kofi) = current_date - 3, 'exiting records the leaving date');
  perform pg_temp.denied(format($$select public.member_set_status(%L, %L, 'active', '2999-01-01', '')$$, v_choir, v_kofi), 'future effective date refused', 'future');
  perform public.member_set_section(v_choir, v_ama, v_alto, 'Voice changed');
  perform pg_temp.ok((select to_value from public.membership_history where membership_id = v_ama and kind = 'section') = 'Alto', 'section move written to history');
  perform pg_temp.denied(format($$select public.member_update(%L, %L, '{"member_number":""}')$$, v_choir, v_ama), 'a member number cannot be removed', 'not removed');
  perform pg_temp.denied(format($$select public.member_update(%L, %L, jsonb_build_object('member_number', (select member_number from public.memberships where id = %L)))$$, v_choir, v_ama, v_yaw),
    'member number already used refused', 'already has this number');
  perform pg_temp.denied(format($$select public.member_archive(%L, %L, true, '')$$, v_choir, v_kofi), 'archiving needs a reason', 'reason');
  perform pg_temp.allowed(format($$select public.member_archive(%L, %L, true, 'Duplicate record')$$, v_choir, v_kofi), 'secretary archives a record');
  perform pg_temp.ok(exists (select 1 from public.memberships where id = v_kofi), 'secretary (members.archive) still sees the archived record');
  perform pg_temp.denied(format($$select public.member_update(%L, %L, '{"phone":"0240000001"}')$$, v_choir, v_kofi), 'archived record cannot be edited', 'archived');
  perform pg_temp.act(v_t);
  perform pg_temp.ok(not exists (select 1 from public.memberships where id = v_kofi), 'archived record hidden without members.archive');
  perform pg_temp.admin();
  perform pg_temp.denied('update public.membership_history set reason = ''edited''', 'member history cannot be edited', 'cannot be changed');

  -- export
  perform pg_temp.act(v_sec);
  v_j := public.member_export(v_choir, null);
  perform pg_temp.ok((select count(*) from jsonb_array_elements(v_j -> 'rows') e where e ->> 'full_name' in ('Ama Mensah', 'Esi Member', 'Yaw Pending')) = 3
    and not exists (select 1 from jsonb_array_elements(v_j -> 'rows') e where e ->> 'full_name' = 'Kofi Boateng') and (v_j ->> 'sensitive')::boolean and v_j -> 'rows' -> 0 ? 'address',
    'secretary exports the register with sensitive details (archived left out)', v_j::text);
  perform pg_temp.act(v_t);
  v_j := public.member_export(v_choir, null);
  perform pg_temp.ok((v_j ->> 'denied')::boolean and not (v_j ? 'rows'), 'treasurer''s export refused');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'member.export' and outcome = 'denied' and actor_id = v_t), 'refused export is audited');
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'member.export' and outcome = 'success' and actor_id = v_sec), 'export is audited');

  -- import
  perform pg_temp.act(v_sec);
  v_j := public.member_import(v_choir, jsonb_build_array(
    jsonb_build_object('full_name', 'Abena Owusu', 'email', 'abena@t.test', 'section', 'tenor', 'joined_on', '2020-02-01', 'member_number', 'AC-0900'),
    jsonb_build_object('full_name', 'Bad Email', 'email', 'not-an-email'),
    jsonb_build_object('full_name', 'Ama Mensah', 'phone', '0501112222'),
    jsonb_build_object('full_name', 'Wrong Section', 'section', 'Baritone')), true);
  perform pg_temp.ok((v_j ->> 'ok')::int = 1 and (v_j ->> 'left_out')::int = 3, 'import dry run: 1 good, 3 left out', v_j::text);
  perform pg_temp.ok(v_j -> 'rows' -> 2 ->> 'result' = 'duplicate' and v_j -> 'rows' -> 3 -> 'errors' ->> 0 like 'No section called%', 'dry run explains each row');
  perform pg_temp.ok((select count(*) from public.memberships where full_name = 'Abena Owusu') = 0, 'dry run saves nothing');
  v_j := public.member_import(v_choir, jsonb_build_array(
    jsonb_build_object('full_name', 'Abena Owusu', 'email', 'abena@t.test', 'section', 'tenor', 'joined_on', '2020-02-01', 'member_number', 'AC-0900'),
    jsonb_build_object('full_name', 'Ama Mensah', 'phone', '0501112222')), false, array[2]);
  perform pg_temp.ok((v_j ->> 'ok')::int = 2, 'import saves good rows and confirmed duplicates', v_j::text);
  perform pg_temp.ok((select member_number from public.memberships where full_name = 'Abena Owusu') = 'AC-0900', 'imported member keeps their existing number');
  perform pg_temp.act(v_t);
  perform pg_temp.denied(format($$select public.member_import(%L, '[]'::jsonb, true)$$, v_choir), 'treasurer cannot import');

  -- ---------------------------------------------------------------- applications
  perform pg_temp.act(v_ap);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.join_choirs()) e where e ->> 'id' = v_choir::text), 'applicant sees the listed choir');
  perform pg_temp.denied(format($$select public.application_submit(%L, '{"full_name":"Kwame Applicant","phone":"0241111111"}')$$, v_choir), 'consent is required', 'confirm');
  v_app := public.application_submit(v_choir, jsonb_build_object('full_name', 'Kwame Applicant', 'phone', '0241111111', 'consent', true, 'preferred_section_id', v_alto));
  perform pg_temp.denied(format($$select public.application_submit(%L, '{"full_name":"Kwame Applicant","phone":"0241111111","consent":true}')$$, v_choir), 'second open application refused', 'already have');
  perform pg_temp.ok((public.join_options(v_choir) -> 'open_application' ->> 'id') = v_app::text, 'applicant sees their open application');
  perform pg_temp.ok((select count(*) from public.membership_applications) = 1, 'applicant sees only their own application');
  perform pg_temp.act(v_t);
  perform pg_temp.ok((select count(*) from public.membership_applications) = 0, 'treasurer cannot see applications');
  perform pg_temp.denied(format($$select public.application_decide(%L, %L, 'approve', '')$$, v_choir, v_app), 'treasurer cannot decide applications');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok((select count(*) from public.membership_applications where choir_id = v_choir and id = v_app) = 1, 'secretary sees the application');
  perform pg_temp.denied(format($$select public.application_decide(%L, %L, 'request_changes', '')$$, v_choir, v_app), 'asking for changes needs a note', 'why');
  perform public.application_decide(v_choir, v_app, 'request_changes', 'Please add your singing experience');
  perform pg_temp.act(v_ap);
  perform public.application_resubmit(v_app, jsonb_build_object('full_name', 'Kwame Applicant', 'phone', '0241111111', 'consent', true, 'experience', '5 years in a church choir', 'preferred_section_id', v_alto));
  perform pg_temp.ok((select status from public.membership_applications where id = v_app) = 'submitted', 'applicant resubmits');
  perform pg_temp.act(v_sec);
  v_j := public.application_decide(v_choir, v_app, 'approve', 'Welcome');
  perform pg_temp.ok(v_j ->> 'status' = 'approved' and v_j ->> 'member_number' like 'AC-%', 'approval creates a membership with a number', v_j::text);
  perform pg_temp.ok((select section_id from public.memberships where id = (v_j ->> 'membership_id')::uuid) = v_alto, 'approved member placed in the section asked for');
  perform pg_temp.denied(format($$select public.application_decide(%L, %L, 'approve', '')$$, v_choir, v_app), 'decided application cannot be decided again', 'not waiting');
  perform pg_temp.act(v_ap);
  perform pg_temp.ok(public.my_membership(v_choir) is not null, 'approved applicant is now a member');
  perform pg_temp.denied(format($$select public.application_submit(%L, '{"full_name":"Kwame Applicant","phone":"0241111111","consent":true}')$$, v_choir), 'a member cannot apply again', 'already on');
  -- an officer cannot decide their own application
  perform pg_temp.act(v_sec);
  v_app2 := public.application_submit(v_choir, '{"full_name":"Sena Secretary","phone":"0242222222","consent":true}');
  perform pg_temp.denied(format($$select public.application_decide(%L, %L, 'approve', '')$$, v_choir, v_app2), 'nobody decides their own application', 'own application');
  perform pg_temp.allowed(format($$select public.application_withdraw(%L)$$, v_app2), 'applicant withdraws');
  perform pg_temp.act(v_c);
  perform public.choir_update(v_choir, '{"accepting_applications":false}');
  perform pg_temp.act(v_x);
  perform pg_temp.denied(format($$select public.application_submit(%L, '{"full_name":"Xavi Outsider","phone":"0243333333","consent":true}')$$, v_choir), 'closed choir refuses applications', 'not taking');

  -- ---------------------------------------------------------------- leadership and committees
  perform pg_temp.act(v_mem);
  v_j := public.leadership_get(v_choir);
  perform pg_temp.ok(jsonb_array_length(v_j -> 'positions') = 8, 'every choir starts with the 8 standard offices', jsonb_array_length(v_j -> 'positions')::text);
  perform pg_temp.ok(not (v_j -> 'can' ->> 'view_history')::boolean and jsonb_array_length(v_j -> 'history') = 0, 'a member sees no leadership history');
  perform pg_temp.act(v_x);
  perform pg_temp.denied(format($$select public.leadership_get(%L)$$, v_choir), 'outsider cannot see leadership', 'access');
  perform pg_temp.act(v_c);
  select (e ->> 'id')::uuid into v_pres from jsonb_array_elements(public.leadership_get(v_choir) -> 'positions') e where e ->> 'title' = 'President';
  v_term := public.term_save(v_choir, null, jsonb_build_object('position_id', v_pres, 'membership_id', v_ama, 'start_date', current_date - 30));
  perform pg_temp.denied(format($$select public.term_save(%L, null, jsonb_build_object('position_id', %L, 'membership_id', %L, 'start_date', current_date))$$, v_choir, v_pres, v_yaw),
    'one-seat office cannot be filled twice', 'already filled');
  perform pg_temp.denied(format($$select public.term_save(%L, null, jsonb_build_object('position_id', %L, 'membership_id', %L, 'start_date', current_date))$$, v_choir, v_pres, v_kofi),
    'archived member cannot be appointed', 'member of this choir');
  perform pg_temp.act(v_mem);
  v_j := public.leadership_get(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'positions') p, jsonb_array_elements(p -> 'holders') h where h ->> 'member_name' = 'Ama Mensah' and not h ? 'notes'),
    'members see who holds office, without officers'' notes');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.term_end(%L, %L, current_date - 40, '')$$, v_choir, v_term), 'term cannot end before it started', 'before');
  perform public.term_end(v_choir, v_term, current_date, 'Term completed');
  perform pg_temp.denied(format($$select public.position_delete(%L, %L)$$, v_choir, v_pres), 'office with history cannot be deleted', 'history');
  perform pg_temp.act(v_sec);
  v_j := public.leadership_get(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'history') e where e ->> 'member_name' = 'Ama Mensah' and e ->> 'end_reason' = 'Term completed'), 'secretary sees leadership history');
  perform pg_temp.allowed(format($$select public.term_save(%L, null, jsonb_build_object('position_id', %L, 'membership_id', %L, 'start_date', current_date))$$, v_choir, v_pres, v_yaw),
    'secretary appoints the next President (Secretary holds leadership.manage)');
  perform pg_temp.act(v_c);
  v_comm := public.committee_save(v_choir, null, '{"name":"Welfare Committee"}');
  v_seat := public.seat_save(v_choir, v_comm, v_ama, 'Chair', null);
  perform pg_temp.denied(format($$select public.seat_save(%L, %L, %L, '', null)$$, v_choir, v_comm, v_ama), 'same person cannot sit twice', 'already on');
  perform public.committee_save(v_choir, v_comm, '{"status":"dissolved"}');
  perform pg_temp.admin();
  perform pg_temp.ok((select status from public.committee_members where id = v_seat) = 'ended', 'dissolving a committee ends its seats');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.committee_delete(%L, %L)$$, v_choir, v_comm), 'committee with history cannot be deleted', 'Dissolve');
  perform pg_temp.denied(format($$select public.seat_save(%L, %L, %L, '', null)$$, v_choir, v_comm, v_yaw), 'cannot add to a dissolved committee', 'dissolved');
  perform pg_temp.act(v_t);
  perform pg_temp.denied(format($$select public.committee_save(%L, null, '{"name":"Shadow Committee"}')$$, v_choir), 'treasurer cannot manage committees');

  -- ---------------------------------------------------------------- patrons
  perform pg_temp.act(v_c);
  v_j := public.patron_save('choir', v_choir, null, '{"display_name":"Dr Kwaku Asante","patron_type":"individual","primary_phone":"024 555 0000","relationship_category":"Benefactor"}');
  v_pat := (v_j ->> 'id')::uuid;
  perform pg_temp.ok((v_j ->> 'created')::boolean, 'choir admin adds a patron');
  perform pg_temp.ok((select primary_phone from public.patron_phones where patron_id = v_pat) = '+233245550000', 'Ghanaian phone stored in international form');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok((select count(*) from public.patrons where id = v_pat) = 1 and (select count(*) from public.patron_phones where patron_id = v_pat) = 1, 'secretary sees the patron and phone');
  perform pg_temp.act(v_t);
  perform pg_temp.ok((select count(*) from public.patrons) = 0, 'treasurer cannot see patrons');
  perform pg_temp.act(v_c2);
  perform pg_temp.ok((select count(*) from public.patrons) = 0, 'a sister choir cannot see the patron until it is linked');
  v_j := public.patron_save('choir', v_choir2, null, '{"display_name":"Asante Kwaku Dr","primary_phone":"0200000009"}');
  perform pg_temp.ok(not (v_j ->> 'created')::boolean and v_j -> 'matches' -> 0 ->> 'id' = v_pat::text and not (v_j -> 'matches' -> 0 ? 'primary_phone'),
    'possible match in the organisation shown by name only', v_j::text);
  perform pg_temp.denied(format($$select public.patron_link(%L, %L, 'Somebody Else', '', '')$$, v_choir2, v_pat), 'linking needs the matching name or phone', 'does not match');
  perform pg_temp.allowed(format($$select public.patron_link(%L, %L, 'Kwaku Asante Dr', '', 'Sponsor')$$, v_choir2, v_pat), 'sister choir links the existing patron');
  perform pg_temp.ok((select count(*) from public.patrons where id = v_pat) = 1, 'linked patron now visible to the sister choir');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok((select count(*) from public.patrons) = 0, 'another organisation never sees the patron');
  v_j := public.patron_save('choir', v_choir3, null, '{"display_name":"Dr Kwaku Asante"}');
  perform pg_temp.ok((v_j ->> 'created')::boolean, 'no matching across organisations');
  perform pg_temp.act(v_o);
  perform pg_temp.ok((select count(*) from public.patrons where id = v_pat) = 1, 'organisation admin sees every patron in the organisation');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.patron_set_consent('choir', %L, %L, '{"consent_status":"given"}')$$, v_choir, v_pat), 'consent needs a source', 'how consent');
  perform public.patron_set_consent('choir', v_choir, v_pat, '{"consent_status":"withdrawn"}');
  perform pg_temp.ok((select do_not_contact from public.patrons where id = v_pat), 'withdrawn consent sets Do Not Contact');
  v_j := public.patron_export('choir', v_choir, 'directory');
  perform pg_temp.ok((v_j ->> 'denied')::boolean, 'choir admin cannot export patrons (explicit permission only)');
  perform pg_temp.act(v_s);
  v_j := public.patron_export('organisation', v_org, 'outreach');
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(v_j -> 'rows') e where e ->> 'display_name' = 'Dr Kwaku Asante'), 'outreach export leaves out Do Not Contact');
  v_j := public.patron_export('organisation', v_org, 'directory');
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'rows') e where e ->> 'display_name' = 'Dr Kwaku Asante' and e ? 'primary_phone'), 'directory export includes phones for a holder of view_phone');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'patron.export' and outcome = 'denied' and actor_id = v_c), 'refused patron export is audited');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.patron_archive('choir', %L, %L, true, '')$$, v_choir, v_pat), 'archiving a patron needs a reason', 'reason');
  perform pg_temp.denied(format($$select public.patron_save('choir', %L, %L, '{"display_name":"Hijack"}')$$, v_choir3, v_pat), 'cannot edit a patron through another choir');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'\n' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'\n' || v_report, '');
end
$test$;

-- Phase 5 database tests (notifications, announcements, attendance, meetings, documents).
--   node scripts/run-db-tests.mjs tests/phase5.sql
-- One statement that always ends by raising, so everything is rolled back (stored files too).
do $test$
declare
  v_sec uuid := gen_random_uuid(); v_pres uuid := gen_random_uuid(); v_lead uuid := gen_random_uuid(); v_tre uuid := gen_random_uuid();
  v_mem uuid := gen_random_uuid(); v_mem2 uuid := gen_random_uuid(); v_c3 uuid := gen_random_uuid();
  v_org uuid; v_choir uuid; v_sop uuid; v_alto uuid; v_org3 uuid; v_choir3 uuid; v_m1 uuid; v_m2 uuid; r_treasurer uuid;
  v_ev uuid; v_ev2 uuid; v_ev3 uuid; v_ann uuid; v_ann2 uuid; v_abs uuid; v_reg uuid; v_meet uuid; v_meet2 uuid; v_act uuid;
  v_doc uuid; v_doc2 uuid; v_doc3 uuid; v_txt text; v_txt2 text; v_txt3 text; v_j jsonb;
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
  from (values (v_sec, 'sec@t.test', 'Sena Secretary'), (v_pres, 'pres@t.test', 'Paul President'), (v_lead, 'lead@t.test', 'Lami Leader'),
               (v_tre, 'tre@t.test', 'Tobi Treasurer'), (v_mem, 'esi@t.test', 'Esi Soprano'), (v_mem2, 'abla@t.test', 'Abla Alto'),
               (v_c3, 'other@t.test', 'Kofi Other')) as u(id, email, name);
  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  select id into v_sop from public.sections where choir_id = v_choir and name = 'Soprano';
  select id into v_alto from public.sections where choir_id = v_choir and name = 'Alto';
  update public.role_assignments set status = 'revoked' where role_id = (select id from public.roles where is_system and code = 'super_admin') and status = 'active';
  insert into public.organisations (name, slug) values ('Other Test Parish', 'other-test-parish') returning id into v_org3;
  insert into public.choirs (organisation_id, name, slug) values (v_org3, 'Other Test Choir', 'other-test-choir') returning id into v_choir3;
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id, section_id)
  select x.u, r.id, 'choir', x.org, x.ch, x.sec from (values
    (v_sec, 'secretary', v_org, v_choir, null::uuid), (v_pres, 'president', v_org, v_choir, null), (v_lead, 'section_leader', v_org, v_choir, v_sop),
    (v_tre, 'treasurer', v_org, v_choir, null), (v_c3, 'choir_admin', v_org3, v_choir3, null)) as x(u, code, org, ch, sec)
  join public.roles r on r.is_system and r.code = x.code;
  select id into r_treasurer from public.roles where is_system and code = 'treasurer';
  insert into public.memberships (choir_id, organisation_id, user_id, full_name, status, section_id) values
    (v_choir, v_org, v_mem, 'Esi Soprano', 'active', v_sop), (v_choir, v_org, v_mem2, 'Abla Alto', 'active', v_alto),
    (v_choir, v_org, v_lead, 'Lami Leader', 'active', v_sop);
  select id into v_m1 from public.memberships where user_id = v_mem;
  select id into v_m2 from public.memberships where user_id = v_mem2;
  insert into public.notification_prefs (user_id, muted_kinds) values (v_mem2, array['event']);

  -- ---------------------------------------------------------------- notices from events
  perform pg_temp.act(v_sec);
  v_ev := (public.event_save(v_choir, null, jsonb_build_object('title', 'Carol rehearsal', 'category', 'Rehearsal', 'start_date', (now() at time zone 'Africa/Accra')::date + 2, 'start_time', '18:00')) ->> 'id')::uuid;
  perform public.event_set_status(v_choir, v_ev, 'publish');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'New event: Carol rehearsal' and link like '%' || v_ev || '%'), 'publishing an event notifies members');
  perform pg_temp.ok(public.notifications_unread() >= 1, 'the bell counts unread notices');
  perform public.notifications_mark_read(null);
  perform pg_temp.ok(public.notifications_unread() = 0, 'marking all read clears the count');
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(not exists (select 1 from public.notifications where title = 'New event: Carol rehearsal'), 'a member who muted event notices gets none');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok(not exists (select 1 from public.notifications where title = 'New event: Carol rehearsal'), 'the person who acted is not notified');
  perform public.event_set_status(v_choir, v_ev, 'cancel', 'Clash with parish event');
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'Cancelled: Carol rehearsal' and critical), 'a cancellation is critical and reaches even those who muted events');
  perform pg_temp.ok((select count(*) from public.notifications n where n.body ilike '%clash%') = 0, 'notices never carry the reason');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok(not exists (select 1 from public.notifications where title like '%Carol rehearsal%'), 'nobody outside the choir is notified');
  perform pg_temp.act(v_mem);
  perform public.notification_prefs_save(array['event', 'nonsense']);
  perform pg_temp.ok((select muted_kinds from public.notification_prefs where user_id = v_mem) = array['event'], 'only known kinds can be muted');

  -- ---------------------------------------------------------------- announcements
  perform pg_temp.act(v_lead);
  perform pg_temp.denied(format($$select public.announcement_save(%L, null, '{"title":"Whole choir news","body":"x"}')$$, v_choir), 'a section leader cannot write to the whole choir', 'own section');
  v_ann := public.announcement_save(v_choir, null, jsonb_build_object('title', 'Soprano sectional', 'body', 'Bring pencils', 'target_section_ids', jsonb_build_array(v_sop), 'requires_ack', true));
  perform pg_temp.denied(format($$select public.announcement_save(%L, null, jsonb_build_object('title','Alto news','target_section_ids',jsonb_build_array(%L)))$$, v_choir, v_alto), 'a section leader cannot write to another section', 'own section');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from public.announcements where id = v_ann), 'members do not see a draft announcement');
  perform pg_temp.act(v_lead);
  perform public.announcement_set_status(v_choir, v_ann, 'publish');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.announcements where id = v_ann), 'a Soprano sees the Soprano announcement');
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'Announcement: Soprano sectional'), 'and is notified');
  perform pg_temp.allowed(format($$select public.announcement_ack(%L, %L)$$, v_choir, v_ann), 'the member acknowledges it');
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(not exists (select 1 from public.announcements where id = v_ann), 'an Alto does not see the Soprano announcement');
  perform pg_temp.denied(format($$select public.announcement_ack(%L, %L)$$, v_choir, v_ann), 'nor acknowledge it', 'not found');
  perform pg_temp.act(v_sec);
  v_j := public.announcement_ack_list(v_choir, v_ann);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j) e where e ->> 'full_name' = 'Esi Soprano' and e ->> 'acknowledged_at' is not null)
    and not exists (select 1 from jsonb_array_elements(v_j) e where e ->> 'full_name' = 'Abla Alto'), 'officers see who has acknowledged among those it was for');
  v_ann2 := public.announcement_save(v_choir, null, jsonb_build_object('title', 'Later news', 'publish_at', to_char((now() + interval '2 days') at time zone 'Africa/Accra', 'YYYY-MM-DD"T"HH24:MI')));
  perform public.announcement_set_status(v_choir, v_ann2, 'publish');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from public.announcements where id = v_ann2), 'a scheduled announcement stays hidden until its time');
  perform pg_temp.ok(not exists (select 1 from public.notifications where title = 'Announcement: Later news'), 'and sends no notice yet');
  perform pg_temp.admin();
  update public.announcements set publish_at = now() - interval '1 minute' where id = v_ann2;
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(public.announcements_send_due(v_choir) = 1, 'once due, its notices go out the first time anyone opens announcements');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.announcements where id = v_ann2) and exists (select 1 from public.notifications where title = 'Announcement: Later news'), 'the member now sees it and was notified');
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.announcement_set_status(%L, %L, 'archive')$$, v_choir, v_ann), 'treasurer cannot manage announcements');

  -- ---------------------------------------------------------------- attendance
  perform pg_temp.admin();
  insert into public.events (choir_id, organisation_id, title, category, starts_at, ends_at, timezone, status)
  values (v_choir, v_org, 'Tonight rehearsal', 'Rehearsal', now() + interval '1 hour', now() + interval '3 hours', 'Africa/Accra', 'published') returning id into v_ev2;
  insert into public.events (choir_id, organisation_id, title, category, starts_at, ends_at, timezone, status)
  values (v_choir, v_org, 'Next week', 'Rehearsal', now() + interval '7 days', now() + interval '7 days 2 hours', 'Africa/Accra', 'published') returning id into v_ev3;
  perform pg_temp.act(v_mem);
  perform pg_temp.allowed(format($$select public.absence_request(%L, current_date, current_date + 1, 'Travelling for a funeral')$$, v_choir), 'a member asks to be excused');
  perform pg_temp.denied(format($$select public.absence_request(%L, current_date, current_date, 'Again')$$, v_choir), 'overlapping requests refused', 'already have');
  select id into v_abs from public.absence_requests where membership_id = v_m1;
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(not exists (select 1 from public.absence_requests where id = v_abs), 'another member cannot see the request or its reason');
  perform pg_temp.act(v_lead);
  perform pg_temp.denied(format($$select public.attendance_open(%L, %L)$$, v_choir, v_ev3), 'a register cannot open days ahead', 'three hours');
  v_reg := public.attendance_open(v_choir, v_ev2);
  v_j := public.attendance_get(v_choir, v_reg);
  perform pg_temp.ok(jsonb_array_length(v_j -> 'rows') = 2 and not exists (select 1 from jsonb_array_elements(v_j -> 'rows') r where r ->> 'name' = 'Abla Alto'), 'a section leader sees only their section''s rows');
  perform pg_temp.denied(format($$select public.attendance_mark(%L, %L, jsonb_build_array(jsonb_build_object('membership_id', %L, 'status', 'present')))$$, v_choir, v_reg, v_m2), 'a section leader cannot mark another section', 'not in your section');
  perform pg_temp.allowed(format($$select public.attendance_mark(%L, %L, jsonb_build_array(jsonb_build_object('membership_id', %L, 'status', 'late')))$$, v_choir, v_reg, v_m1), 'section leader marks a Soprano');
  perform pg_temp.denied(format($$select public.attendance_set_status(%L, %L, 'close')$$, v_choir, v_reg), 'a section leader cannot close the whole register');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok(jsonb_array_length(public.attendance_get(v_choir, v_reg) -> 'rows') = 3, 'the secretary sees the whole register');
  perform public.attendance_set_status(v_choir, v_reg, 'close');
  perform pg_temp.admin();
  perform pg_temp.ok((select marks -> v_m2::text ->> 'status' from public.attendance_sessions where id = v_reg) = 'absent', 'closing marks the unmarked absent');
  perform pg_temp.act(v_lead);
  perform pg_temp.denied(format($$select public.attendance_mark(%L, %L, jsonb_build_array(jsonb_build_object('membership_id', %L, 'status', 'present')))$$, v_choir, v_reg, v_m1), 'a closed register needs attendance.edit');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.attendance_mark(%L, %L, jsonb_build_array(jsonb_build_object('membership_id', %L, 'status', 'present')))$$, v_choir, v_reg, v_m2), 'correcting a closed register needs a reason', 'why');
  perform pg_temp.allowed(format($$select public.attendance_mark(%L, %L, jsonb_build_array(jsonb_build_object('membership_id', %L, 'status', 'present')), 'Signed in late')$$, v_choir, v_reg, v_m2), 'secretary corrects with a reason');
  -- the absence request is approved after the register closed: it turns into "excused"
  perform public.attendance_mark(v_choir, v_reg, jsonb_build_array(jsonb_build_object('membership_id', v_m1, 'status', 'absent')), 'Left early');
  v_j := public.absence_decide(v_choir, v_abs, 'approve', '');
  perform pg_temp.ok((v_j ->> 'registers_updated')::int = 1, 'approving an absence updates the register', v_j::text);
  perform pg_temp.admin();
  perform pg_temp.ok((select marks -> v_m1::text ->> 'status' from public.attendance_sessions where id = v_reg) = 'excused', 'the member is now excused');
  perform pg_temp.act(v_sec);
  perform public.attendance_set_status(v_choir, v_reg, 'lock');
  perform pg_temp.denied(format($$select public.attendance_mark(%L, %L, jsonb_build_array(jsonb_build_object('membership_id', %L, 'status', 'present')), 'x')$$, v_choir, v_reg, v_m1), 'a locked register cannot change', 'locked');
  perform pg_temp.act(v_mem);
  v_j := public.attendance_mine(v_choir);
  perform pg_temp.ok(v_j -> 'rows' -> 0 ->> 'status' = 'excused', 'the member sees their own mark');
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'Your absence request was approved'), 'and was told the request was approved');
  perform pg_temp.denied(format($$select public.attendance_get(%L, %L)$$, v_choir, v_reg), 'a member cannot open the whole register', 'not found');
  perform pg_temp.act(v_sec);
  v_j := public.attendance_report(v_choir, current_date - 1, current_date + 1);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j) e where e ->> 'name' = 'Abla Alto' and (e ->> 'present')::int = 1), 'the attendance report counts marks per member');
  perform pg_temp.act(v_mem2);
  perform public.absence_request(v_choir, current_date + 10, current_date + 12, 'Exams');
  select id into v_abs from public.absence_requests where membership_id = v_m2;
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.absence_decide(%L, %L, 'decline', '')$$, v_choir, v_abs), 'declining needs a note', 'why');

  -- ---------------------------------------------------------------- meetings
  perform pg_temp.act(v_sec);
  v_meet := public.meeting_save(v_choir, null, jsonb_build_object('title', 'AGM', 'date', current_date - 1, 'time', '16:00', 'agenda', '1. Accounts', 'attendee_ids', jsonb_build_array(v_m1)));
  v_meet2 := public.meeting_save(v_choir, null, jsonb_build_object('title', 'Executive meeting', 'visibility', 'officers', 'meeting_type', 'executive', 'date', current_date - 1, 'time', '18:00', 'attendee_ids', jsonb_build_array(v_m1)));
  perform public.meeting_minutes(v_choir, v_meet, 'save', 'Draft: the accounts were read and discussed at length.');
  perform pg_temp.act(v_mem2);
  v_j := public.meetings_list(v_choir);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j -> 'meetings') e where e ->> 'id' = v_meet::text)
    and not exists (select 1 from jsonb_array_elements(v_j -> 'meetings') e where e ->> 'id' = v_meet2::text), 'members see general meetings, not officers-only ones');
  perform pg_temp.ok(public.meeting_get(v_choir, v_meet) ->> 'minutes' = '', 'members do not see draft minutes');
  perform pg_temp.denied(format($$select public.meeting_get(%L, %L)$$, v_choir, v_meet2), 'an officers-only meeting looks like it does not exist', 'not found');
  perform pg_temp.act(v_mem);
  perform pg_temp.allowed(format($$select public.meeting_get(%L, %L)$$, v_choir, v_meet2), 'a named attendee sees the officers-only meeting');
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'Meeting: AGM'), 'attendees are notified of a new meeting');
  perform pg_temp.act(v_pres);
  perform pg_temp.denied(format($$select public.meeting_minutes(%L, %L, 'approve')$$, v_choir, v_meet), 'minutes must be submitted before approval', 'not waiting');
  perform pg_temp.act(v_sec);
  perform public.meeting_minutes(v_choir, v_meet, 'submit');
  perform pg_temp.denied(format($$select public.meeting_minutes(%L, %L, 'save', 'changed')$$, v_choir, v_meet), 'submitted minutes cannot be edited', 'returned or reopened');
  perform pg_temp.denied(format($$select public.meeting_minutes(%L, %L, 'approve')$$, v_choir, v_meet), 'the secretary cannot approve minutes (minutes.approve)');
  perform pg_temp.act(v_pres);
  perform public.meeting_minutes(v_choir, v_meet, 'approve');
  perform pg_temp.act(v_mem2);
  perform pg_temp.ok(public.meeting_get(v_choir, v_meet) ->> 'minutes' like 'Draft: the accounts%', 'approved minutes are open to members');
  perform pg_temp.act(v_sec);
  v_act := public.action_save(v_choir, v_meet, null, jsonb_build_object('description', 'Circulate the accounts', 'assigned_membership_id', v_m1, 'due_date', current_date + 7));
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.meetings_list(v_choir) -> 'my_actions') e where e ->> 'id' = v_act::text), 'the member sees the task assigned to them');
  perform pg_temp.allowed(format($$select public.action_save(%L, %L, %L, '{"status":"done"}')$$, v_choir, v_meet, v_act), 'and ticks it off');
  perform pg_temp.denied(format($$select public.action_save(%L, %L, %L, '{"description":"Hijack"}')$$, v_choir, v_meet, v_act), 'but cannot rewrite it', 'only mark your own task');
  perform pg_temp.act(v_mem2);
  perform pg_temp.denied(format($$select public.action_save(%L, %L, %L, '{"status":"open"}')$$, v_choir, v_meet, v_act), 'someone else cannot tick it');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.meeting_set_status(%L, %L, 'cancel', '')$$, v_choir, v_meet2), 'cancelling needs a reason', 'why');

  -- ---------------------------------------------------------------- documents
  perform pg_temp.act(v_sec);
  v_doc := public.document_save(v_choir, null, '{"title":"Choir constitution","category":"Constitution and rules","confidentiality":"members"}');
  perform pg_temp.denied(format($$select public.document_set_status(%L, %L, 'publish')$$, v_choir, v_doc), 'cannot publish before a file is uploaded', 'Upload');
  v_txt := 'docs/' || v_choir || '/' || v_doc || '/' || gen_random_uuid() || '-constitution.pdf';
  perform pg_temp.allowed(format($$insert into storage.objects (bucket_id, name, metadata) values ('choir-documents', %L, '{"mimetype":"application/pdf","size":2048}')$$, v_txt), 'secretary uploads the file');
  perform public.document_version_add(v_choir, v_doc, jsonb_build_object('storage_path', v_txt, 'file_name', 'constitution.pdf', 'checksum', 'c1'));
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.documents_list(v_choir) -> 'documents') e where e ->> 'id' = v_doc::text), 'members do not see a draft document');
  perform pg_temp.denied(format($$insert into storage.objects (bucket_id, name, metadata) values ('choir-documents', 'docs/%s/%s/x.pdf', '{}')$$, v_choir, v_doc), 'a member cannot upload', 'row-level security');
  perform pg_temp.act(v_sec);
  perform public.document_set_status(v_choir, v_doc, 'publish');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'New document: Choir constitution'), 'members are told about a published members'' document');
  v_j := public.document_open(v_choir, v_doc, null);
  perform pg_temp.ok(v_j ->> 'path' = v_txt, 'a member opens a members'' document');
  perform pg_temp.ok((select count(*) from storage.objects where bucket_id = 'choir-documents' and name = v_txt) = 1, 'and can then read that file for a moment');
  -- officers' document
  perform pg_temp.act(v_sec);
  v_doc2 := public.document_save(v_choir, null, '{"title":"Bank letter","category":"Finance","confidentiality":"officers"}');
  v_txt2 := 'docs/' || v_choir || '/' || v_doc2 || '/' || gen_random_uuid() || '-bank.pdf';
  insert into storage.objects (bucket_id, name, metadata) values ('choir-documents', v_txt2, '{"mimetype":"application/pdf","size":10}');
  perform public.document_version_add(v_choir, v_doc2, jsonb_build_object('storage_path', v_txt2, 'file_name', 'bank.pdf'));
  perform public.document_set_status(v_choir, v_doc2, 'publish');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.documents_list(v_choir) -> 'documents') e where e ->> 'id' = v_doc2::text), 'members do not see officers'' documents');
  perform pg_temp.act(v_tre);
  perform pg_temp.ok(public.document_open(v_choir, v_doc2, null) ? 'path', 'treasurer (documents.view and download) opens it');
  -- restricted document
  perform pg_temp.act(v_sec);
  v_doc3 := public.document_save(v_choir, null, '{"title":"Disciplinary file","category":"Letters","confidentiality":"restricted"}');
  v_txt3 := 'docs/' || v_choir || '/' || v_doc3 || '/' || gen_random_uuid() || '-file.pdf';
  insert into storage.objects (bucket_id, name, metadata) values ('choir-documents', v_txt3, '{"mimetype":"application/pdf","size":10}');
  perform public.document_version_add(v_choir, v_doc3, jsonb_build_object('storage_path', v_txt3, 'file_name', 'file.pdf'));
  perform public.document_set_status(v_choir, v_doc3, 'publish');
  perform public.document_set_access(v_choir, v_doc3, array[r_treasurer], array['pres@t.test']);
  perform pg_temp.denied(format($$select public.document_set_access(%L, %L, '{}', array['nobody@t.test'])$$, v_choir, v_doc3), 'access can only name people with accounts', 'No account');
  v_j := public.document_open(v_choir, v_doc3, null);
  perform pg_temp.ok((v_j ->> 'denied')::boolean, 'the access manager, not named, cannot open the restricted document');
  perform pg_temp.act(v_pres);
  perform pg_temp.ok(public.document_open(v_choir, v_doc3, null) ? 'path', 'a named person opens it');
  perform pg_temp.act(v_tre);
  perform pg_temp.ok(public.document_open(v_choir, v_doc3, null) ? 'path', 'a holder of a named role opens it');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.documents_list(v_choir) -> 'documents') e where e ->> 'id' = v_doc3::text), 'members do not know it exists');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'document.open_restricted' and outcome = 'denied' and actor_id = v_sec)
    and (select count(*) from public.audit_log where action = 'document.open_restricted' and outcome = 'success' and record_id = v_doc3::text) = 2, 'every restricted opening and refusal is audited');
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.document_save(%L, %L, '{"confidentiality":"members"}')$$, v_choir, v_doc3), 'changing who may open a document needs documents.manage_access', 'manages document access');
  perform pg_temp.act(v_c3);
  perform pg_temp.denied(format($$select public.document_open(%L, %L, null)$$, v_choir, v_doc), 'another organisation cannot open the choir''s documents', 'not found');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'\n' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'\n' || v_report, '');
end
$test$;

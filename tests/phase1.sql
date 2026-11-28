-- Phase 1 database tests: run against the linked project with
--   node scripts/run-db-tests.mjs tests/phase1.sql
-- Everything happens inside ONE statement that always ends by raising an exception, so every
-- user, organisation and audit row created here is rolled back. Nothing is left behind.
do $test$
declare
  v_s uuid := gen_random_uuid();   -- super admin
  v_s2 uuid := gen_random_uuid();  -- second super admin
  v_o uuid := gen_random_uuid();   -- org admin of the pilot organisation
  v_c uuid := gen_random_uuid();   -- choir admin of Angelic Choir
  v_sec uuid := gen_random_uuid(); -- secretary of Angelic Choir
  v_l uuid := gen_random_uuid();   -- section leader (Soprano)
  v_x uuid := gen_random_uuid();   -- outsider, no roles
  v_z uuid := gen_random_uuid();   -- suspended account with a role
  v_e uuid := gen_random_uuid();   -- expired choir admin
  v_c2 uuid := gen_random_uuid();  -- choir admin in another organisation
  v_org uuid; v_choir uuid; v_sop uuid; v_alto uuid;
  v_org2 uuid; v_choir2 uuid; v_choir3 uuid; v_sec3 uuid;
  r_super uuid; r_org uuid; r_cadmin uuid; r_sec uuid; r_lead uuid; r_custom uuid; r_assign_only uuid;
  v_id uuid; v_txt text; v_j jsonb; v_n int; v_b boolean;
  v_pass int; v_fail int; v_report text;
begin
  -- ---------------------------------------------------------------- harness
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
  -- Runs SQL; returns 'OK' or the error message.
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

  -- ---------------------------------------------------------------- fixtures (as postgres)
  insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data, created_at, updated_at)
  select u.id, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u.email,
         jsonb_build_object('full_name', u.name), now(), now()
  from (values (v_s, 'super@t.test', 'Sam Super'), (v_s2, 'super2@t.test', 'Sue Super'), (v_o, 'org@t.test', 'Olu Org'),
               (v_c, 'cadmin@t.test', 'Cora Admin'), (v_sec, 'sec@t.test', 'Sena Secretary'), (v_l, 'lead@t.test', 'Lami Leader'),
               (v_x, 'out@t.test', 'Xavi Outsider'), (v_z, 'susp@t.test', 'Zed Suspended'), (v_e, 'exp@t.test', 'Eve Expired'),
               (v_c2, 'other@t.test', 'Kofi Other')) as u(id, email, name);

  perform pg_temp.ok((select count(*) from public.profiles where email like '%@t.test') = 10, 'sign-up trigger creates a profile per user');
  perform pg_temp.ok((select full_name from public.profiles where id = v_s) = 'Sam Super', 'profile takes full name from sign-up');

  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  select id into v_sop from public.sections where choir_id = v_choir and name = 'Soprano';
  select id into v_alto from public.sections where choir_id = v_choir and name = 'Alto';
  perform pg_temp.ok(v_org is not null and v_choir is not null and v_sop is not null, 'pilot organisation, choir and sections are seeded');
  perform pg_temp.ok((select count(*) from public.permissions) = 86, 'permission catalogue seeded (86)');
  perform pg_temp.ok((select count(*) from public.roles where is_system) = 12, '12 built-in roles seeded');
  perform pg_temp.ok(not exists (select 1 from public.role_permissions rp join public.roles r on r.id = rp.role_id join public.permissions p on p.key = rp.permission_key
                                 where r.is_system and p.explicit_only), 'no built-in role holds an explicit-only permission');

  insert into public.organisations (name, slug) values ('Other Parish', 'other-parish') returning id into v_org2;
  insert into public.choirs (organisation_id, name, slug) values (v_org2, 'Other Choir', 'other-choir') returning id into v_choir2;

  select id into r_super from public.roles where is_system and code = 'super_admin';
  select id into r_org from public.roles where is_system and code = 'org_admin';
  select id into r_cadmin from public.roles where is_system and code = 'choir_admin';
  select id into r_sec from public.roles where is_system and code = 'secretary';
  select id into r_lead from public.roles where is_system and code = 'section_leader';

  -- Real Super Administrators are paused for the length of this (rolled-back) run, so the
  -- "last Super Administrator" checks start from a known state.
  update public.role_assignments set status = 'revoked' where role_id = r_super and status = 'active';

  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id, section_id, valid_until) values
    (v_s, r_super, 'platform', null, null, null, null),
    (v_o, r_org, 'organisation', v_org, null, null, null),
    (v_c, r_cadmin, 'choir', v_org, v_choir, null, null),
    (v_z, r_cadmin, 'choir', v_org, v_choir, null, null),
    (v_e, r_cadmin, 'choir', v_org, v_choir, null, current_date - 1),
    (v_c2, r_cadmin, 'choir', v_org2, v_choir2, null, null);
  update public.profiles set status = 'suspended' where id = v_z;

  -- ---------------------------------------------------------------- visitors
  perform pg_temp.act(null);
  perform pg_temp.ok((select count(*) from public.settings) > 0 and not exists (select 1 from public.settings where not is_public), 'visitor reads public settings only');
  perform pg_temp.denied('select * from public.organisations', 'visitor cannot read organisations');
  perform pg_temp.denied('select public.session_me()', 'visitor cannot call session_me');
  perform pg_temp.denied($$select public.org_create('{"name":"Hack"}')$$, 'visitor cannot create an organisation');

  -- ---------------------------------------------------------------- outsider
  perform pg_temp.act(v_x);
  v_j := public.session_me();
  perform pg_temp.ok(jsonb_array_length(v_j -> 'choirs') = 0 and jsonb_array_length(v_j -> 'organisations') = 0 and not (v_j ->> 'is_super_admin')::boolean,
    'outsider: session lists no choirs or organisations');
  perform pg_temp.ok((select count(*) from public.organisations) = 0, 'outsider sees no organisations');
  perform pg_temp.ok((select count(*) from public.choirs) = 0, 'outsider sees no choirs');
  perform pg_temp.ok((select count(*) from public.sections) = 0, 'outsider sees no sections');
  perform pg_temp.ok((select count(*) from public.profiles) = 1, 'outsider sees only their own profile');
  perform pg_temp.ok((select count(*) from public.audit_log) = 0, 'outsider sees no audit entries');
  perform pg_temp.ok(not exists (select 1 from public.settings where not is_public), 'outsider cannot read private settings');
  perform pg_temp.denied($$select public.org_create('{"name":"Hack Org"}')$$, 'outsider cannot create an organisation', 'permission');
  perform pg_temp.denied(format($$select public.choir_update(%L, '{"name":"Hacked"}')$$, v_choir), 'outsider cannot edit a choir by id', 'access');
  perform pg_temp.denied(format($$select public.choir_create(%L, '{"name":"Sneaky"}')$$, v_org), 'outsider cannot create a choir', 'access');
  perform pg_temp.denied(format($$select public.assignments_list('choir', %L)$$, v_choir), 'outsider cannot list role assignments');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'out@t.test', null, null, null, '')$$, r_cadmin, v_choir), 'outsider cannot give themselves a role');
  perform pg_temp.denied($$insert into public.organisations (name, slug) values ('Direct', 'direct')$$, 'direct INSERT into a table is refused', 'permission denied');
  perform pg_temp.denied(format($$update public.profiles set status = 'active' where id = %L$$, v_x), 'direct UPDATE of own profile is refused', 'permission denied');
  perform pg_temp.denied('select public._audit(''x'',''y'',null,null)', 'internal audit function is not callable', 'permission denied');
  perform pg_temp.allowed($$select public.profile_update('Xavier Outsider', '0241234567')$$, 'anyone can update their own profile');
  perform pg_temp.admin();
  perform pg_temp.ok((select full_name from public.profiles where id = v_x) = 'Xavier Outsider', 'profile update saved');

  -- ---------------------------------------------------------------- suspended / expired
  perform pg_temp.act(v_z);
  perform pg_temp.denied('select public.session_me()', 'suspended account is stopped', 'suspended');
  perform pg_temp.ok((select count(*) from public.choirs) = 0, 'suspended account sees no choirs despite holding a role');
  perform pg_temp.act(v_e);
  perform pg_temp.ok((select count(*) from public.choirs) = 0, 'expired role assignment gives no access');
  perform pg_temp.ok(jsonb_array_length(public.session_me() -> 'choirs') = 0, 'expired: session lists no choirs');

  -- ---------------------------------------------------------------- super admin
  perform pg_temp.act(v_s);
  v_j := public.session_me();
  perform pg_temp.ok((v_j ->> 'is_super_admin')::boolean, 'super admin flagged in session');
  perform pg_temp.ok(jsonb_array_length(v_j -> 'platform_perms') = 86, 'super admin holds every permission');
  perform pg_temp.ok(jsonb_array_length(v_j -> 'choirs') >= 2, 'super admin sees every choir');
  perform pg_temp.ok((select count(*) from public.profiles) >= 10, 'super admin can list users');
  perform pg_temp.ok(exists (select 1 from public.settings where not is_public), 'super admin reads private settings');
  v_id := public.org_create('{"name":"St Mary Parish","contact_email":"office@stmary.test"}');
  perform pg_temp.ok((select slug from public.organisations where id = v_id) = 'st-mary-parish', 'org_create derives the short name');
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'organisation.create' and record_id = v_id::text and actor_id = v_s), 'org creation is audited with the actor');
  perform pg_temp.denied($$select public.org_create('{"name":"St Mary Parish"}')$$, 'duplicate organisation short name refused', 'already uses');
  perform pg_temp.denied($$select public.org_create('{"name":"X"}')$$, 'too-short organisation name refused', 'name');
  perform pg_temp.denied($$select public.org_create('{"name":"Bad Tz","timezone":"Mars/Base"}')$$, 'unknown timezone refused', 'timezone');
  perform pg_temp.denied(format($$select public.org_set_status(%L, 'suspended', '')$$, v_id), 'suspending needs a reason', 'reason');
  perform pg_temp.allowed(format($$select public.org_set_status(%L, 'archived', 'Merged into another parish')$$, v_id), 'super admin archives an organisation');
  perform pg_temp.allowed($$select public.setting_update('tagline', 'Sing together')$$, 'super admin updates a setting');
  perform pg_temp.denied($$select public.setting_update('date_format', 'whenever')$$, 'select setting rejects a value outside its options', 'options');
  perform pg_temp.denied($$select public.setting_update('app_name', '')$$, 'required setting cannot be emptied', 'empty');
  perform pg_temp.denied($$select public.setting_update('nonexistent', 'x')$$, 'unknown setting refused', 'Unknown');
  perform pg_temp.denied(format($$select public.user_set_status(%L, 'suspended', 'testing')$$, v_s), 'cannot suspend yourself', 'own account');
  perform pg_temp.allowed(format($$select public.user_set_status(%L, 'suspended', 'Left the parish')$$, v_x), 'super admin suspends an account');
  perform pg_temp.allowed(format($$select public.user_set_status(%L, 'active', '')$$, v_x), 'super admin reactivates an account');
  perform pg_temp.denied(format($$select public.role_revoke(%L, 'bye')$$, (select id from public.role_assignments where user_id = v_s and role_id = r_super)),
    'the last Super Administrator cannot be removed', 'last Super');
  perform pg_temp.allowed(format($$select public.role_assign(%L, 'platform', null, 'super2@t.test', null, null, null, 'Backup admin')$$, r_super), 'super admin appoints a second super admin');
  perform pg_temp.denied(format($$select public.role_save('platform', null, %L, 'Super', '', array['users.view'])$$, r_super), 'the Super Administrator role cannot be edited', 'every permission');
  perform pg_temp.allowed(format($$select public.role_save('platform', null, %L, 'Treasurer', 'Finance officer.', (select array_agg(permission_key) from public.role_permissions where role_id = %L) || array['members.view_sensitive'])$$, r_sec, r_sec),
    'super admin edits a built-in role');

  -- ---------------------------------------------------------------- organisation admin
  perform pg_temp.act(v_o);
  v_j := public.session_me();
  perform pg_temp.ok(jsonb_array_length(v_j -> 'organisations') = 1 and v_j -> 'organisations' -> 0 ->> 'slug' = 'ctk-accra', 'org admin: session lists own organisation only');
  perform pg_temp.ok((select count(*) from public.organisations) = 1, 'org admin sees only own organisation');
  perform pg_temp.ok((select count(*) from public.choirs where id = v_choir2) = 0, 'org admin cannot see another organisation''s choir');
  perform pg_temp.ok((select count(*) from public.choirs where id = v_choir) = 1, 'org admin sees choirs in own organisation');
  perform pg_temp.allowed(format($$select public.org_update(%L, '{"contact_phone":"0302 000 000"}')$$, v_org), 'org admin edits own organisation');
  perform pg_temp.denied(format($$select public.org_update(%L, '{"slug":"ctk"}')$$, v_org), 'org admin cannot change the organisation short name', 'platform administrator');
  perform pg_temp.denied(format($$select public.org_update(%L, '{"name":"Taken over"}')$$, v_org2), 'org admin cannot edit another organisation', 'access');
  perform pg_temp.denied(format($$select public.org_set_status(%L, 'suspended', 'no')$$, v_org), 'org admin cannot suspend own organisation (platform only)');
  v_choir3 := public.choir_create(v_org, '{"name":"St Cecilia Choir","member_no_prefix":"SC-"}');
  perform pg_temp.ok((select count(*) from public.sections where choir_id = v_choir3) = 4, 'new choir starts with 4 voice sections');
  perform pg_temp.denied(format($$select public.choir_create(%L, '{"name":"Sneaky"}')$$, v_org2), 'org admin cannot create a choir in another organisation', 'access');
  perform pg_temp.denied(format($$select public.choir_create(%L, '{"name":"St Cecilia Choir"}')$$, v_org), 'duplicate choir short name refused', 'already uses');
  perform pg_temp.allowed(format($$select public.choir_set_status(%L, 'suspended', 'Paused for review')$$, v_choir3), 'org admin suspends a choir');
  perform pg_temp.ok((select count(*) from public.choirs where id = v_choir3) = 1, 'org admin still sees a suspended choir');
  perform pg_temp.ok(exists (select 1 from public.audit_log where choir_id = v_choir3 and action = 'choir.status'), 'org admin reads the choir audit log');

  -- ---------------------------------------------------------------- choir admin
  perform pg_temp.admin();
  select id into v_sec3 from public.sections where choir_id = v_choir3 limit 1; -- read as admin: the choir admin cannot see it
  perform pg_temp.act(v_c);
  v_j := public.session_me();
  perform pg_temp.ok(jsonb_array_length(v_j -> 'choirs') = 1 and v_j -> 'choirs' -> 0 ->> 'id' = v_choir::text, 'choir admin: session lists own choir only');
  perform pg_temp.ok(jsonb_array_length(v_j -> 'organisations') = 0, 'choir admin holds no organisation permissions');
  perform pg_temp.ok((select count(*) from public.organisations) = 1, 'choir admin sees the organisation of their choir');
  perform pg_temp.ok((select count(*) from public.choirs) = 1, 'choir admin sees only their choir');
  perform pg_temp.ok((select count(*) from public.sections where choir_id = v_choir) = 4, 'choir admin sees the choir''s sections');
  perform pg_temp.ok((select count(*) from public.sections where choir_id = v_choir3) = 0, 'choir admin cannot see a sister choir''s sections');
  perform pg_temp.allowed(format($$select public.choir_update(%L, '{"description":"The parish''s 9am choir","member_no_digits":5}')$$, v_choir), 'choir admin edits choir details');
  perform pg_temp.denied(format($$select public.choir_update(%L, '{"member_no_digits":12}')$$, v_choir), 'member number digits are limited', 'digits');
  perform pg_temp.denied(format($$select public.choir_update(%L, '{"name":"Mine now"}')$$, v_choir3), 'choir admin cannot edit a sister choir', 'access');
  perform pg_temp.denied(format($$select public.choir_set_status(%L, 'archived', 'bye')$$, v_choir), 'choir admin cannot archive their own choir');
  perform pg_temp.denied(format($$select public.choir_create(%L, '{"name":"Breakaway"}')$$, v_org), 'choir admin cannot create choirs');
  v_id := public.section_save(v_choir, null, '{"name":"Instrumentalists","section_type":"instrument"}');
  perform pg_temp.ok((select section_type from public.sections where id = v_id) = 'instrument', 'choir admin adds a section');
  perform pg_temp.denied(format($$select public.section_save(%L, null, '{"name":"soprano"}')$$, v_choir), 'duplicate section name refused (any case)', 'already has');
  perform pg_temp.allowed(format($$select public.section_save(%L, %L, '{"active":false}')$$, v_choir, v_id), 'choir admin deactivates a section');
  perform pg_temp.denied(format($$select public.section_save(%L, %L, '{"name":"Moved"}')$$, v_choir, v_sec3),
    'cannot edit another choir''s section through own choir', 'not found');
  perform pg_temp.allowed(format($$select public.section_delete(%L, %L)$$, v_choir, v_id), 'choir admin deletes an unused section');

  -- custom roles
  r_custom := public.role_save('choir', v_choir, null, 'Librarian', 'Looks after music folders', array['dashboard.view', 'members.view', 'songs.manage_local']);
  perform pg_temp.ok((select count(*) from public.role_permissions where role_id = r_custom) = 3, 'choir admin creates a custom role');
  perform pg_temp.ok((select choir_id from public.roles where id = r_custom) = v_choir, 'custom role belongs to the choir');
  perform pg_temp.denied(format($$select public.role_save('choir', %L, null, 'Exporter', '', array['patrons.export'])$$, v_choir), 'explicit-only permission refused to a non-super admin', 'Super Administrator');
  perform pg_temp.denied(format($$select public.role_save('choir', %L, null, 'Boss', '', array['choirs.administer'])$$, v_choir), 'organisation-level permission refused in a choir role', 'cannot be part');
  perform pg_temp.denied(format($$select public.role_save('choir', %L, null, 'librarian', '', array['members.view'])$$, v_choir), 'duplicate role name refused', 'already a role');
  perform pg_temp.denied(format($$select public.role_save('choir', %L, %L, 'Secretary', '', array['members.view'])$$, v_choir, r_sec), 'choir admin cannot edit a built-in role', 'built-in');
  perform pg_temp.denied(format($$select public.role_save('choir', %L, %L, 'Stolen', '', array['members.view'])$$, v_choir3, r_custom), 'cannot edit a custom role through another choir');

  -- assignments
  perform pg_temp.allowed(format($$select public.role_assign(%L, 'choir', %L, 'SEC@t.test', null, null, null, 'Elected at AGM')$$, r_sec, v_choir), 'choir admin appoints a secretary (email case ignored)');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'sec@t.test', null, null, null, '')$$, r_sec, v_choir), 'duplicate role assignment refused', 'already holds');
  perform pg_temp.allowed(format($$select public.role_assign(%L, 'choir', %L, 'lead@t.test', %L, null, null, '')$$, r_lead, v_choir, v_sop), 'choir admin appoints a Soprano section leader');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'lead@t.test', %L, null, null, '')$$, r_lead, v_choir, v_sec3),
    'section from another choir refused', 'Section not found');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'out@t.test', null, null, null, '')$$, r_org, v_choir), 'organisation role cannot be given at choir level', 'level');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'nobody@t.test', null, null, null, '')$$, r_sec, v_choir), 'unknown email refused with sign-up hint', 'sign up');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'out@t.test', null, null, '2020-01-01', '')$$, r_sec, v_choir), 'end date in the past refused', 'passed');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'organisation', %L, 'out@t.test', null, null, null, '')$$, r_org, v_org), 'choir admin cannot give organisation roles');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'platform', null, 'cadmin@t.test', null, null, null, '')$$, r_super), 'choir admin cannot make anyone super admin');
  perform pg_temp.allowed(format($$select public.role_assign(%L, 'choir', %L, 'out@t.test', null, null, null, '')$$, r_custom, v_choir), 'choir admin gives a custom role');
  v_j := public.assignments_list('choir', v_choir);
  -- active: choir admin, suspended + expired admins (still active records), secretary, leader, custom
  perform pg_temp.ok(jsonb_array_length(v_j) = 6, 'assignments list shows the choir''s active roles', jsonb_array_length(v_j)::text);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(v_j) e where e ->> 'section_name' = 'Soprano' and e ->> 'user_name' = 'Lami Leader'), 'assignments list names the person and section');
  perform pg_temp.ok((select count(*) from public.role_assignments) = 6 and not exists (select 1 from public.role_assignments where choir_id is distinct from v_choir),
    'choir admin reads this choir''s assignments only', (select count(*) from public.role_assignments)::text);

  -- ---------------------------------------------------------------- secretary (no access-control permissions)
  perform pg_temp.act(v_sec);
  v_j := public.session_me();
  perform pg_temp.ok(v_j -> 'choirs' -> 0 -> 'perms' ? 'members.approve' and not (v_j -> 'choirs' -> 0 -> 'perms' ? 'roles.manage'), 'secretary holds secretary permissions, not role management');
  perform pg_temp.ok(v_j -> 'choirs' -> 0 -> 'perms' ? 'members.view_sensitive', 'built-in role edit by super admin took effect');
  perform pg_temp.denied(format($$select public.role_save('choir', %L, null, 'Mine', '', array['members.view'])$$, v_choir), 'secretary cannot create roles');
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'out@t.test', null, null, null, '')$$, r_sec, v_choir), 'secretary cannot give roles');
  perform pg_temp.denied(format($$select public.assignments_list('choir', %L)$$, v_choir), 'secretary cannot list role holders');
  perform pg_temp.ok((select count(*) from public.audit_log) = 0, 'secretary cannot read the audit log');
  perform pg_temp.denied(format($$select public.section_save(%L, null, '{"name":"Hackers"}')$$, v_choir), 'secretary cannot manage sections');
  perform pg_temp.ok((select count(*) from public.roles where id = r_custom) = 0, 'secretary cannot see the choir''s custom roles');

  -- ---------------------------------------------------------------- section leader
  perform pg_temp.act(v_l);
  perform pg_temp.ok((select count(*) from public.choirs) = 1, 'section leader can open the choir');
  perform pg_temp.ok(not public.has_choir_perm(v_choir, 'members.view'), 'section leader has no choir-wide member access');
  perform pg_temp.ok(public.has_choir_perm(v_choir, 'members.view', v_sop), 'section leader has member access in Soprano');
  perform pg_temp.ok(not public.has_choir_perm(v_choir, 'members.view', v_alto), 'section leader has no member access in Alto');
  v_j := public.session_me();
  perform pg_temp.ok(v_j -> 'choirs' -> 0 -> 'section_perms' -> v_sop::text ? 'attendance.mark', 'session lists section-limited permissions');

  -- ---------------------------------------------------------------- escalation through custom roles
  perform pg_temp.act(v_c);
  r_assign_only := public.role_save('choir', v_choir, null, 'Appointer', '', array['permissions.assign', 'roles.view', 'members.view']);
  perform public.role_assign(r_assign_only, 'choir', v_choir, 'out@t.test', null, null, null, '');
  perform pg_temp.act(v_x);
  perform pg_temp.denied(format($$select public.role_assign(%L, 'choir', %L, 'out@t.test', null, null, null, '')$$, r_cadmin, v_choir), 'cannot give a role holding permissions you lack', 'hold yourself');
  perform pg_temp.allowed(format($$select public.role_assign(%L, 'choir', %L, 'other@t.test', null, null, null, '')$$, r_custom, v_choir), 'can give a role whose permissions you hold'); -- Librarian has members.view, dashboard.view? no
  perform pg_temp.act(v_c);
  perform pg_temp.allowed(format($$select public.role_revoke(%L, 'Term ended')$$,
    (select id from public.role_assignments where user_id = v_x and role_id = r_assign_only and status = 'active')), 'choir admin revokes a role');
  perform pg_temp.act(v_x);
  perform pg_temp.ok(not public.has_choir_perm(v_choir, 'permissions.assign'), 'revoked role stops working at once');

  -- ---------------------------------------------------------------- choir status
  perform pg_temp.act(v_s);
  perform public.choir_set_status(v_choir, 'suspended', 'Testing suspension');
  perform pg_temp.act(v_c);
  perform pg_temp.ok((select count(*) from public.choirs) = 0, 'choir admin loses access while the choir is suspended');
  perform pg_temp.act(v_o);
  perform pg_temp.ok((select count(*) from public.choirs where id = v_choir) = 1, 'org admin keeps access to a suspended choir');
  perform pg_temp.act(v_s);
  perform public.org_set_status(v_org, 'suspended', 'Testing');
  perform pg_temp.act(v_o);
  perform pg_temp.ok((select count(*) from public.organisations) = 0, 'org admin loses access while the organisation is suspended');
  perform pg_temp.act(v_s);
  perform pg_temp.ok((select count(*) from public.organisations where id = v_org) = 1, 'super admin still sees a suspended organisation');

  -- ---------------------------------------------------------------- audit log is append-only
  perform pg_temp.admin();
  perform pg_temp.denied('update public.audit_log set summary = ''edited''', 'audit log cannot be edited, even by the database owner', 'cannot be changed');
  perform pg_temp.denied('delete from public.audit_log', 'audit log cannot be deleted, even by the database owner', 'cannot be changed');
  perform pg_temp.ok((select count(*) from public.audit_log where actor_id in (v_s, v_o, v_c, v_x)) >= 15, 'actions were audited');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'\n' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'\n' || v_report, '');
end
$test$;

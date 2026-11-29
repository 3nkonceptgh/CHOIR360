-- Phase 6 database tests (finance, welfare, assets, training).
--   node scripts/run-db-tests.mjs tests/phase6.sql
-- One statement that always ends by raising, so everything is rolled back.
do $test$
declare
  v_tre uuid := gen_random_uuid(); v_pres uuid := gen_random_uuid(); v_sec uuid := gen_random_uuid(); v_wo uuid := gen_random_uuid();
  v_wo2 uuid := gen_random_uuid(); v_inv uuid := gen_random_uuid(); v_mem uuid := gen_random_uuid(); v_pc uuid := gen_random_uuid();
  v_sa uuid := gen_random_uuid(); v_oadm uuid := gen_random_uuid(); v_c3 uuid := gen_random_uuid();
  v_org uuid; v_choir uuid; v_sop uuid; v_org3 uuid; v_choir3 uuid; v_m1 uuid; v_m2 uuid; v_pat uuid;
  v_acc uuid; v_ct uuid; v_tx uuid; v_tx2 uuid; v_tx3 uuid; v_tx4 uuid; v_tx5 uuid; v_rev uuid; v_bud uuid; v_sup uuid;
  v_case uuid; v_sact uuid; v_ast uuid; v_crs uuid; v_ses uuid; v_j jsonb;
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
               (v_wo, 'wo@t.test', 'Wale Welfare'), (v_wo2, 'wo2@t.test', 'Wuni Welfare'), (v_inv, 'inv@t.test', 'Ike Inventory'),
               (v_mem, 'esi@t.test', 'Esi Soprano'), (v_pc, 'pc@t.test', 'Pat Coordinator'), (v_sa, 'sa@t.test', 'Sam Super'),
               (v_oadm, 'oadm@t.test', 'Ola OrgAdmin'), (v_c3, 'other@t.test', 'Kofi Other')) as u(id, email, name);
  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  select id into v_sop from public.sections where choir_id = v_choir and name = 'Soprano';
  update public.role_assignments set status = 'revoked' where role_id = (select id from public.roles where is_system and code = 'super_admin') and status = 'active';
  insert into public.organisations (name, slug) values ('Other Test Parish', 'other-test-parish') returning id into v_org3;
  insert into public.choirs (organisation_id, name, slug) values (v_org3, 'Other Test Choir', 'other-test-choir') returning id into v_choir3;
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id, section_id)
  select x.u, r.id, x.scope, x.org, x.ch, null from (values
    (v_tre, 'treasurer', 'choir', v_org, v_choir), (v_pres, 'president', 'choir', v_org, v_choir), (v_sec, 'secretary', 'choir', v_org, v_choir),
    (v_wo, 'welfare_officer', 'choir', v_org, v_choir), (v_wo2, 'welfare_officer', 'choir', v_org, v_choir), (v_inv, 'inventory_training', 'choir', v_org, v_choir),
    (v_pc, 'patron_coordinator', 'choir', v_org, v_choir), (v_c3, 'choir_admin', 'choir', v_org3, v_choir3),
    (v_sa, 'super_admin', 'platform', null::uuid, null::uuid), (v_oadm, 'org_admin', 'organisation', v_org, null)) as x(u, code, scope, org, ch)
  join public.roles r on r.is_system and r.code = x.code;
  insert into public.memberships (choir_id, organisation_id, user_id, full_name, status, section_id, joined_on) values
    (v_choir, v_org, v_mem, 'Esi Soprano', 'active', v_sop, date_trunc('year', current_date)::date),
    (v_choir, v_org, v_wo, 'Wale Welfare', 'active', v_sop, null);
  select id into v_m1 from public.memberships where user_id = v_mem;
  select id into v_m2 from public.memberships where user_id = v_wo;
  insert into public.patrons (organisation_id, display_name) values (v_org, 'Dr Test Patron') returning id into v_pat;
  insert into public.patron_affiliations (patron_id, organisation_id, choir_id) values (v_pat, v_org, v_choir);

  -- ---------------------------------------------------------------- finance setup
  perform pg_temp.act(v_tre);
  v_acc := public.finance_account_save(v_choir, null, '{"name":"Main cash box","account_type":"cash","opening_balance_minor":10000}');
  perform pg_temp.ok(v_acc is not null, 'the treasurer adds an account');
  perform pg_temp.denied(format($$select public.finance_account_save(%L, null, '{"name":"main CASH box"}')$$, v_choir), 'account names are unique', 'already');
  v_ct := public.contribution_type_save(v_choir, null, jsonb_build_object('name', 'Monthly dues', 'kind', 'dues', 'amount_expected_minor', 500, 'frequency', 'monthly',
    'applies_from', date_trunc('year', current_date)::date));
  perform pg_temp.ok(v_ct is not null, 'the treasurer adds a contribution type');
  perform pg_temp.denied(format($$select public.finance_settings_save(%L, 100, array['Cash'])$$, v_choir), 'only a choir manager changes the approval limit');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.finance_account_save(%L, null, '{"name":"Secret box"}')$$, v_choir), 'the secretary cannot add accounts');
  perform pg_temp.ok(not exists (select 1 from public.finance_accounts), 'the secretary sees no accounts');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.contribution_types where id = v_ct), 'members see contribution types');
  perform pg_temp.ok(not exists (select 1 from public.finance_accounts), 'members see no accounts');

  -- ---------------------------------------------------------------- entries and approval
  perform pg_temp.act(v_tre);
  v_tx := public.finance_entry_save(v_choir, null, jsonb_build_object('transaction_type', 'income', 'category', 'Dues', 'amount_minor', 1500, 'account_id', v_acc,
    'membership_id', v_m1, 'contribution_type_id', v_ct, 'payment_method', 'Cash', 'transaction_date', current_date));
  perform pg_temp.ok((select status = 'draft' and number = '' from public.finance_transactions where id = v_tx), 'a new entry is an unnumbered draft');
  perform pg_temp.denied(format($$select public.finance_entry_save(%L, null, '{"transaction_type":"income","category":"Robes and uniforms","amount_minor":5}')$$, v_choir), 'the category must suit the type', 'category');
  perform pg_temp.denied(format($$select public.finance_entry_save(%L, null, '{"transaction_type":"income","category":"Dues","amount_minor":0}')$$, v_choir), 'amounts must be above zero', 'above zero');
  perform pg_temp.denied(format($$select public.finance_entry_save(%L, null, '{"transaction_type":"income","category":"Dues","amount_minor":5,"payment_method":"Bitcoin"}')$$, v_choir), 'only the choir''s payment methods', 'payment methods');
  perform pg_temp.denied(format($$select public.finance_entry_save(%L, null, jsonb_build_object('transaction_type','income','category','Dues','amount_minor',5,'transaction_date',current_date + 3))$$, v_choir), 'no future dates');
  v_j := public.finance_entry_decide(v_choir, v_tx, 'submit');
  perform pg_temp.ok(v_j ->> 'status' = 'pending_approval' and v_j ->> 'number' ~ '^TX-[0-9]{4}-00001', 'submitting numbers the entry and waits for approval (limit 0)', v_j::text);
  perform pg_temp.denied(format($$select public.finance_entry_decide(%L, %L, 'approve')$$, v_choir, v_tx), 'the recorder cannot approve their own entry', 'another officer');
  perform pg_temp.denied(format($$select public.finance_entry_save(%L, %L, '{"amount_minor":99}')$$, v_choir, v_tx), 'a submitted entry cannot be edited', 'draft or returned');
  perform pg_temp.act(v_pres);
  perform pg_temp.ok(exists (select 1 from public.notifications where title like 'Finance entry to approve%'), 'the approver is notified');
  perform pg_temp.denied(format($$select public.finance_entry_decide(%L, %L, 'return')$$, v_choir, v_tx), 'returning needs a reason', 'say why');
  perform public.finance_entry_decide(v_choir, v_tx, 'return', 'Wrong date');
  perform pg_temp.act(v_tre);
  perform pg_temp.allowed(format($$select public.finance_entry_save(%L, %L, '{"amount_minor":2000}')$$, v_choir, v_tx), 'the recorder edits a returned entry');
  v_j := public.finance_entry_decide(v_choir, v_tx, 'submit');
  perform pg_temp.ok(v_j ->> 'number' ~ '00001', 'resubmitting keeps the same number');
  perform pg_temp.act(v_pres);
  perform public.finance_entry_decide(v_choir, v_tx, 'approve');
  perform pg_temp.ok((select status = 'approved' and approved_by = v_pres from public.finance_transactions where id = v_tx), 'a second officer approves');
  perform pg_temp.admin();
  perform pg_temp.denied(format($$update public.finance_transactions set amount_minor = 1 where id = %L$$, v_tx), 'an approved entry cannot be changed even directly', 'reverse it');
  perform pg_temp.denied(format($$delete from public.finance_transactions where id = %L$$, v_tx), 'nor deleted', 'cannot be deleted');
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$update public.finance_transactions set amount_minor = 1 where id = %L$$, v_tx), 'the browser has no write access to entries');
  v_j := public.finance_summary(v_choir);
  perform pg_temp.ok((v_j -> 'accounts' -> 0 ->> 'balance_minor')::bigint = 12000 and (v_j -> 'this_year' ->> 'income_minor')::bigint = 2000, 'the balance is opening plus approved income', v_j::text);

  -- statement
  perform pg_temp.act(v_mem);
  v_j := public.finance_statement(v_choir);
  perform pg_temp.ok((v_j -> 'lines' -> 0 ->> 'paid_minor')::bigint = 2000
    and (v_j -> 'lines' -> 0 ->> 'expected_minor')::bigint = 500 * extract(month from current_date)::int, 'a member sees their own statement (expected vs paid)', v_j::text);
  perform pg_temp.denied(format($$select public.finance_statement(%L, %L)$$, v_choir, v_m2), 'but not another member''s');
  perform pg_temp.ok(not exists (select 1 from public.finance_transactions), 'members see no finance entries');
  perform pg_temp.act(v_sec);
  perform pg_temp.denied(format($$select public.finance_summary(%L)$$, v_choir), 'the secretary cannot see the books');
  perform pg_temp.act(v_tre);
  perform pg_temp.ok((public.finance_statement(v_choir, v_m1) ->> 'member') = 'Esi Soprano', 'finance officers see any member''s statement');

  -- reversal
  perform pg_temp.denied(format($$select public.finance_entry_reverse(%L, %L, '')$$, v_choir, v_tx), 'a reversal needs a reason', 'why');
  v_rev := public.finance_entry_reverse(v_choir, v_tx, 'Recorded against the wrong member');
  perform pg_temp.ok((select entry = 'reversal' and status = 'pending_approval' and reversal_of_id = v_tx and number ~ '00002' from public.finance_transactions where id = v_rev), 'reversing raises a numbered linked reversal awaiting approval');
  perform pg_temp.denied(format($$select public.finance_entry_reverse(%L, %L, 'again')$$, v_choir, v_tx), 'only one reversal may wait at a time', 'already waiting');
  perform pg_temp.act(v_pres);
  perform public.finance_entry_decide(v_choir, v_rev, 'approve');
  perform pg_temp.ok((select reversed and reversed_by_id = v_rev from public.finance_transactions where id = v_tx), 'approving the reversal marks the original reversed');
  v_j := public.finance_summary(v_choir);
  perform pg_temp.ok((v_j -> 'accounts' -> 0 ->> 'balance_minor')::bigint = 10000, 'and the balance returns to the opening amount', v_j::text);
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.finance_entry_reverse(%L, %L, 'x')$$, v_choir, v_tx), 'a reversed entry cannot be reversed again', 'already been reversed');
  perform pg_temp.denied(format($$select public.finance_entry_reverse(%L, %L, 'x')$$, v_choir, v_rev), 'nor can a reversal', 'only an approved');

  -- threshold
  perform pg_temp.admin();
  update public.choirs set fin_threshold_minor = 1000 where id = v_choir;
  perform pg_temp.act(v_tre);
  v_tx2 := public.finance_entry_save(v_choir, null, jsonb_build_object('transaction_type', 'expense', 'category', 'Refreshments', 'amount_minor', 300, 'account_id', v_acc));
  v_j := public.finance_entry_decide(v_choir, v_tx2, 'submit');
  perform pg_temp.ok(v_j ->> 'status' = 'approved' and (select auto_approved from public.finance_transactions where id = v_tx2), 'below the approval limit an entry is approved on submission');
  v_tx3 := public.finance_entry_save(v_choir, null, jsonb_build_object('transaction_type', 'expense', 'category', 'Refreshments', 'amount_minor', 300));
  perform pg_temp.ok(public.finance_entry_decide(v_choir, v_tx3, 'submit') ->> 'status' = 'pending_approval', 'but not without an account');
  perform pg_temp.act(v_pres);
  perform pg_temp.denied(format($$select public.finance_entry_decide(%L, %L, 'approve')$$, v_choir, v_tx3), 'approving needs an account', 'account');
  perform pg_temp.allowed(format($$select public.finance_entry_decide(%L, %L, 'approve', '', %L)$$, v_choir, v_tx3, v_acc), 'the approver chooses the account');
  perform pg_temp.act(v_tre);
  v_tx4 := public.finance_entry_save(v_choir, null, jsonb_build_object('transaction_type', 'expense', 'category', 'Refreshments', 'amount_minor', 50));
  perform pg_temp.allowed(format($$select public.finance_entry_discard(%L, %L)$$, v_choir, v_tx4), 'an unsubmitted draft can be discarded');
  perform pg_temp.act(v_pres);
  perform pg_temp.denied(format($$select public.finance_entry_save(%L, null, '{"transaction_type":"income","category":"Dues","amount_minor":5}')$$, v_choir), 'the president cannot record entries');

  -- budgets
  perform pg_temp.act(v_tre);
  v_bud := public.budget_save(v_choir, null, jsonb_build_object('name', 'Budget this year', 'period_start', date_trunc('year', current_date)::date,
    'period_end', (date_trunc('year', current_date) + interval '1 year - 1 day')::date,
    'lines', jsonb_build_array(jsonb_build_object('transaction_type', 'expense', 'category', 'Refreshments', 'amount_minor', 5000))));
  perform pg_temp.denied(format($$select public.budget_set_status(%L, %L, 'approve')$$, v_choir, v_bud), 'the person who prepared a budget cannot approve it');
  perform pg_temp.act(v_pres);
  perform public.budget_set_status(v_choir, v_bud, 'approve');
  v_j := public.budget_report(v_choir, v_bud);
  perform pg_temp.ok(v_j ->> 'status' = 'approved' and (v_j -> 'lines' -> 0 ->> 'actual_minor')::bigint = 600, 'the budget report shows actual approved spending', v_j::text);
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.budget_save(%L, %L, '{"name":"Changed"}')$$, v_choir, v_bud), 'an approved budget cannot be edited', 'draft');

  -- patron support
  perform pg_temp.act(v_pc);
  v_sup := public.patron_support_save(v_choir, null, jsonb_build_object('patron_id', v_pat, 'support_type', 'pledge', 'commitment_minor', 7000));
  perform pg_temp.ok(exists (select 1 from public.patron_support where id = v_sup) and not exists (select 1 from public.finance_transactions), 'the patron coordinator records a pledge without seeing finance');
  perform pg_temp.act(v_tre);
  v_tx5 := public.finance_entry_save(v_choir, null, jsonb_build_object('transaction_type', 'income', 'category', 'Patron support', 'amount_minor', 7000, 'account_id', v_acc,
    'patron_id', v_pat, 'patron_support_id', v_sup));
  perform public.finance_entry_decide(v_choir, v_tx5, 'submit');
  perform pg_temp.act(v_pres);
  perform public.finance_entry_decide(v_choir, v_tx5, 'approve');
  perform pg_temp.ok((select status = 'received' and finance_transaction_id = v_tx5 from public.patron_support where id = v_sup), 'approving the linked entry marks the pledge received');
  perform pg_temp.act(v_pc);
  perform pg_temp.denied(format($$select public.patron_support_save(%L, %L, '{"commitment_minor":1}')$$, v_choir, v_sup), 'a paid pledge cannot be changed', 'paid');
  perform pg_temp.act(v_c3);
  perform pg_temp.denied(format($$select public.finance_summary(%L)$$, v_choir), 'another organisation sees nothing of the books');

  -- export
  perform pg_temp.act(v_tre);
  perform pg_temp.ok(jsonb_array_length(public.finance_export(v_choir) -> 'rows') >= 5 and not (public.finance_export(v_choir) ? 'denied'), 'the treasurer exports the books');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok((public.finance_export(v_choir) ->> 'denied')::boolean, 'the secretary is refused');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'finance.export' and outcome = 'denied' and actor_id = v_sec)
    and exists (select 1 from public.audit_log where action = 'finance.export' and outcome = 'success' and actor_id = v_tre), 'every export and refusal is recorded');

  -- ---------------------------------------------------------------- welfare
  perform pg_temp.act(v_wo);
  v_j := public.welfare_create(v_choir, jsonb_build_object('subject_membership_id', v_m1, 'case_type', 'Bereavement', 'summary', 'Loss of a parent, needs support'));
  v_case := (v_j ->> 'id')::uuid;
  perform pg_temp.ok(v_j ->> 'case_number' ~ '^WC-[0-9]{4}-0001', 'a welfare officer opens a numbered case', v_j::text);
  perform pg_temp.ok(jsonb_array_length(public.welfare_list(v_choir) -> 'cases') = 1, 'the opener sees the case');
  perform pg_temp.ok(public.welfare_get(v_choir, v_case) ->> 'summary' like 'Loss%', 'and can open it');
  perform pg_temp.act(v_wo2);
  perform pg_temp.ok(jsonb_array_length(public.welfare_list(v_choir) -> 'cases') = 0 and (public.welfare_list(v_choir) ->> 'other_count')::int = 1, 'another welfare officer only sees that a case exists');
  perform pg_temp.denied(format($$select public.welfare_get(%L, %L)$$, v_choir, v_case), 'and cannot open it', 'not found');
  perform pg_temp.act(v_pres);
  perform pg_temp.denied(format($$select public.welfare_get(%L, %L)$$, v_choir, v_case), 'the president cannot open a case not shared with them', 'not found');
  perform pg_temp.act(v_oadm);
  perform pg_temp.denied(format($$select public.welfare_list(%L)$$, v_choir), 'organisation roles give no welfare access');
  perform pg_temp.act(v_sa);
  perform pg_temp.denied(format($$select public.welfare_get(%L, %L)$$, v_choir, v_case), 'not even the Super Administrator opens a case without emergency access', 'not found');
  perform pg_temp.ok(jsonb_array_length(public.welfare_list(v_choir) -> 'emergency_candidates') = 1
    and not (public.welfare_list(v_choir) -> 'emergency_candidates' -> 0 ? 'subject_name'), 'the Super Administrator''s list shows numbers only');
  perform pg_temp.denied(format($$select public.welfare_emergency(%L, %L, 'short')$$, v_choir, v_case), 'emergency access needs a full justification', 'full sentence');
  perform pg_temp.ok((public.welfare_emergency(v_choir, v_case, 'Member reported at risk; officers unreachable today.') ->> 'ok')::boolean, 'emergency access is granted with a justification');
  perform pg_temp.ok(public.welfare_get(v_choir, v_case) -> 'can' ->> 'emergency' = 'true', 'and opens the case for 24 hours');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok((public.welfare_emergency(v_choir, v_case, 'I would like to look at this case please.') ->> 'denied')::boolean, 'anyone else is refused emergency access');
  perform pg_temp.denied(format($$select public.welfare_list(%L)$$, v_choir), 'and the secretary has no welfare area at all');
  perform pg_temp.act(v_wo);
  perform pg_temp.ok(exists (select 1 from public.notifications where title like 'Emergency access was used%' and critical), 'the people running the case are told of emergency access');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'welfare.emergency_access' and outcome = 'denied' and actor_id = v_sec)
    and exists (select 1 from public.audit_log where action = 'welfare.emergency_access' and outcome = 'success' and actor_id = v_sa), 'emergency access and its refusal are audited');
  perform pg_temp.ok(not exists (select 1 from public.audit_log where module = 'welfare' and (summary ilike '%Esi%' or record_label ilike '%Esi%')), 'welfare audit rows never name the person');
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'welfare.view' and actor_id = v_wo), 'every opening of a case is audited');

  -- sharing
  perform pg_temp.act(v_wo);
  perform pg_temp.denied(format($$select public.welfare_grant(%L, %L, %L, 'view')$$, v_choir, v_case, v_sec), 'a case can only be shared with welfare roles', 'includes welfare');
  perform public.welfare_grant(v_choir, v_case, v_pres, 'view');
  perform pg_temp.denied(format($$select public.welfare_grant(%L, %L, %L, 'manage')$$, v_choir, v_case, v_pres), 'the president can read, not run, cases', 'not run');
  perform pg_temp.act(v_pres);
  perform pg_temp.ok(public.welfare_get(v_choir, v_case) -> 'can' ->> 'manage' = 'false', 'the president now reads the case');
  perform pg_temp.denied(format($$select public.welfare_action_add(%L, %L, '{"action_type":"visit","notes":"Visited"}')$$, v_choir, v_case), 'but cannot change it', 'read this case');
  perform pg_temp.act(v_wo);
  perform pg_temp.allowed(format($$select public.welfare_action_add(%L, %L, '{"action_type":"visit","notes":"Visited the family"}')$$, v_choir, v_case), 'the officer records a visit');
  perform pg_temp.ok(public.welfare_get(v_choir, v_case) ->> 'status' = 'in_progress', 'the case moves to in progress');
  perform pg_temp.denied(format($$select public.welfare_revoke(%L, %L, %L)$$, v_choir, v_case,
    (select x ->> 'id' from jsonb_array_elements(public.welfare_get(v_choir, v_case) -> 'access') x where (x ->> 'is_me')::boolean)), 'the last person running a case cannot be removed', 'always be able');

  -- support
  v_sact := public.welfare_support_propose(v_choir, v_case, 50000, 'Funeral contribution');
  perform pg_temp.denied(format($$select public.welfare_support_decide(%L, %L, %L, 'approve')$$, v_choir, v_case, v_sact), 'the proposer cannot approve their own support', 'another person');
  perform pg_temp.denied(format($$select public.welfare_close(%L, %L, 'Supported', 'standard')$$, v_choir, v_case), 'a case with an open proposal cannot close', 'open support');
  perform pg_temp.act(v_pres);
  v_j := public.welfare_support_decide(v_choir, v_case, v_sact, 'approve');
  perform pg_temp.ok(v_j ->> 'status' = 'approved' and v_j ->> 'payment_number' like 'TX-%', 'a second person approves support and a payment goes to finance', v_j::text);
  perform pg_temp.admin();
  perform pg_temp.ok((select status = 'pending_approval' and source = 'welfare' and description not ilike '%Esi%' and payer_name not ilike '%Esi%' and category = 'Welfare support'
    from public.finance_transactions where number = v_j ->> 'payment_number'), 'the payment waits for finance approval and carries the case number only');
  perform pg_temp.act(v_pres);
  perform pg_temp.denied(format($$select public.finance_entry_decide(%L, (select id from public.finance_transactions where number = %L), 'approve', '', %L)$$, v_choir, v_j ->> 'payment_number', v_acc),
    'the person who approved the support cannot also approve its payment', 'another officer');
  perform pg_temp.act(v_wo);
  perform public.welfare_close(v_choir, v_case, 'Family supported', 'standard');
  perform pg_temp.ok(public.welfare_get(v_choir, v_case) ->> 'status' = 'closed', 'the case closes with an outcome');
  perform pg_temp.denied(format($$select public.welfare_action_add(%L, %L, '{"action_type":"note","notes":"More"}')$$, v_choir, v_case), 'a closed case cannot change', 'closed');
  v_j := public.welfare_summary(v_choir);
  perform pg_temp.ok(v_j ->> 'opened' = 'fewer than 3', 'the summary hides small counts', v_j::text);
  perform pg_temp.ok((public.welfare_export(v_choir) ->> 'denied')::boolean, 'welfare export is explicit-only (not in the officer role)');
  perform pg_temp.admin();
  perform pg_temp.ok(not exists (select 1 from pg_class c where c.relname in ('welfare_cases', 'welfare_access', 'welfare_actions')
    and has_table_privilege('authenticated', c.oid, 'select')), 'welfare tables are closed to the browser');

  -- ---------------------------------------------------------------- assets
  perform pg_temp.act(v_inv);
  v_j := public.asset_save(v_choir, null, '{"name":"Green robe","category":"Robes and uniforms","value_minor":20000}');
  v_ast := (v_j ->> 'id')::uuid;
  perform pg_temp.ok(v_j ->> 'asset_code' ~ '^AST-[0-9]{4}', 'an item gets a code', v_j::text);
  perform pg_temp.denied(format($$select public.asset_save(%L, null, jsonb_build_object('name','Other robe','category','Robes and uniforms','asset_code',%L))$$, v_choir, v_j ->> 'asset_code'), 'codes are unique', 'already');
  perform public.asset_issue(v_choir, v_ast, v_m1, current_date + 30);
  perform pg_temp.denied(format($$select public.asset_issue(%L, %L, %L)$$, v_choir, v_ast, v_m2), 'an issued item cannot be issued again', 'assigned');
  perform pg_temp.denied(format($$select public.asset_maintain(%L, %L, '{"description":"Cleaning","status":"maintenance"}')$$, v_choir, v_ast), 'an issued item must come back before maintenance', 'receive');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.asset_assignments where membership_id = v_m1 and status = 'out') and not exists (select 1 from public.assets),
    'a member sees what is issued to them, not the register');
  perform pg_temp.ok(exists (select 1 from public.notifications where title like 'Green robe%issued to you'), 'and is told about it');
  perform pg_temp.act(v_inv);
  perform pg_temp.ok(public.asset_receive(v_choir, v_ast, 'damaged') = 'maintenance', 'an item returned damaged goes to maintenance');
  perform pg_temp.denied(format($$select public.asset_maintain(%L, %L, '{"description":"Repair","cost_minor":1500,"record_expense":true}')$$, v_choir, v_ast),
    'raising an expense needs finance.record too', 'finance entries');
  perform pg_temp.allowed(format($$select public.asset_maintain(%L, %L, '{"description":"Repair","cost_minor":1500,"status":"available","condition":"good"}')$$, v_choir, v_ast), 'maintenance is logged');
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.asset_maintain(%L, %L, '{"description":"x"}')$$, v_choir, v_ast), 'the treasurer only views assets');
  perform pg_temp.act(v_inv);
  perform pg_temp.denied(format($$select public.asset_set_status(%L, %L, 'retire')$$, v_choir, v_ast), 'retiring needs a reason', 'reason');
  perform public.asset_set_status(v_choir, v_ast, 'retire', 'Worn out');
  perform pg_temp.ok((select status from public.assets where id = v_ast) = 'retired', 'an item is retired');

  -- ---------------------------------------------------------------- training
  v_crs := public.training_course_save(v_choir, null, jsonb_build_object('title', 'Sight-reading basics', 'category', 'Sight-reading', 'status', 'active', 'target_section_ids', jsonb_build_array(v_sop)));
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.training_courses where id = v_crs), 'members see active courses');
  perform pg_temp.act(v_inv);
  v_ses := public.training_session_save(v_choir, null, jsonb_build_object('course_id', v_crs, 'date', current_date + 7, 'time', '16:00', 'location', 'Hall'));
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.notifications where title = 'Training: Sight-reading basics'), 'a scheduled session notifies the sections it is for');
  perform pg_temp.act(v_inv);
  perform pg_temp.denied(format($$select public.training_session_record(%L, %L, 'attendance', jsonb_build_array(jsonb_build_object('membership_id', %L, 'mark', 'present')))$$, v_choir, v_ses, v_m1),
    'attendance waits until the session has happened', 'not taken place');
  perform pg_temp.admin();
  update public.training_sessions set starts_at = now() - interval '1 hour' where id = v_ses;
  perform pg_temp.act(v_inv);
  perform pg_temp.ok(public.training_session_record(v_choir, v_ses, 'attendance', jsonb_build_array(jsonb_build_object('membership_id', v_m1, 'mark', 'present'))) = 'held', 'attendance is recorded');
  perform pg_temp.ok(public.training_complete(v_choir, v_crs, array[v_m1]) = 1 and public.training_complete(v_choir, v_crs, array[v_m1]) = 0, 'completions are recorded once');
  perform pg_temp.denied(format($$select public.training_complete(%L, %L, array[gen_random_uuid()])$$, v_choir, v_crs), 'completions only for members of the choir', 'not a member');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from public.training_completions where membership_id = v_m1) and exists (select 1 from public.training_marks where membership_id = v_m1), 'a member sees their own training record');
  perform pg_temp.act(v_tre);
  perform pg_temp.denied(format($$select public.training_course_save(%L, null, '{"title":"X course","category":"Other"}')$$, v_choir), 'training needs training.manage');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok(not exists (select 1 from public.assets) and not exists (select 1 from public.training_completions), 'another organisation sees none of it');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'\n' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'\n' || v_report, '');
end
$test$;

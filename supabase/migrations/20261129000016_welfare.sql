-- CHOIR360 Phase 6b: welfare (confidential cases, kept apart from everything else).
--
-- The rule that matters: a case is visible ONLY to people holding an explicit, unexpired
-- welfare_access row on it. No role, however senior, sees a case by itself.
--   * The person who opens a case, and the officer it is assigned to, are named on it (manage).
--   * Someone running the case can name others (view or manage), optionally until a date.
--   * Welfare permissions count only from roles held IN THIS CHOIR (not section-limited, not
--     organisation or platform roles). The Super Administrator is no exception, except:
--   * "Emergency access": the Super Administrator, one case, a written justification, 24 hours,
--     audited, and the people running the case are told.
-- Nothing identifying leaves a case: audit rows and notices carry the case number only; support
-- sent to finance carries the case number only; the summary hides counts below 3.
-- Tables have NO direct select: everything is read through the welfare_* functions.
--   open -> assigned -> in_progress -> resolved -> closed (outcome and retention class)

create table public.welfare_cases (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  case_number text not null,
  subject_membership_id uuid references public.memberships (id) on delete set null,
  subject_name text not null default '',
  case_type text not null,
  summary text not null check (char_length(summary) between 5 and 4000),
  sensitivity text not null default 'standard' check (sensitivity in ('standard', 'high')),
  status text not null default 'open' check (status in ('open', 'assigned', 'in_progress', 'resolved', 'closed')),
  assigned_to uuid references public.profiles (id) on delete set null,
  assigned_name text not null default '',
  outcome text not null default '' check (char_length(outcome) <= 2000),
  retention text not null default 'standard' check (retention in ('standard', 'extended', 'review')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz,
  created_by uuid,
  created_by_name text not null default '',
  updated_at timestamptz not null default now()
);
create unique index welfare_cases_number_key on public.welfare_cases (choir_id, case_number);
create trigger welfare_cases_touch before update on public.welfare_cases for each row execute function public._touch_updated_at();

create table public.welfare_access (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.welfare_cases (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  person_name text not null default '',
  level text not null check (level in ('manage', 'view', 'emergency')),
  reason text not null default '' check (char_length(reason) <= 500),
  expires_at timestamptz,
  status text not null default 'active' check (status in ('active', 'revoked')),
  granted_by_name text not null default '',
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);
create index welfare_access_user_idx on public.welfare_access (user_id, case_id);

create table public.welfare_actions (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.welfare_cases (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  action_type text not null check (action_type in ('note', 'contact', 'visit', 'referral', 'other', 'support')),
  action_date date not null default current_date,
  notes text not null check (char_length(notes) between 2 and 4000),
  amount_minor bigint not null default 0 check (amount_minor >= 0),
  support_status text not null default 'none' check (support_status in ('none', 'proposed', 'approved', 'declined')),
  decided_by uuid,
  decided_by_name text not null default '',
  decided_at timestamptz,
  decision_note text not null default '' check (char_length(decision_note) <= 1000),
  finance_transaction_id uuid references public.finance_transactions (id) on delete set null,
  created_by uuid,
  created_by_name text not null default '',
  created_at timestamptz not null default now()
);

alter table public.welfare_cases enable row level security;
alter table public.welfare_access enable row level security;
alter table public.welfare_actions enable row level security;
-- No grants and no policies: closed to the browser.

-- ---------------------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------------------

create function public._welfare_types() returns text[] language sql immutable set search_path = '' as $$
  select array['Bereavement', 'Illness', 'Hospitalisation', 'Maternity', 'Financial hardship', 'Family matter', 'Celebration', 'Other']
$$;

/** Permissions a person holds from whole-choir roles in this very choir (the only ones welfare counts). */
create function public._choir_role_perms(p_user uuid, p_choir uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct rp.permission_key), '{}')
  from public.role_assignments a
  join public.roles r on r.id = a.role_id
  join public.role_permissions rp on rp.role_id = r.id
  join public.profiles p on p.id = a.user_id
  join public.choirs c on c.id = a.choir_id
  join public.organisations o on o.id = c.organisation_id
  where a.user_id = p_user and a.choir_id = p_choir and a.scope = 'choir' and a.section_id is null
    and a.status = 'active' and r.status = 'active' and r.scope_level = 'choir' and p.status = 'active'
    and c.status = 'active' and o.status = 'active'
    and (a.valid_from is null or a.valid_from <= current_date) and (a.valid_until is null or a.valid_until >= current_date)
$$;

create function public._welfare_live(a public.welfare_access) returns boolean language sql stable set search_path = '' as $$
  select a.status = 'active' and (a.expires_at is null or a.expires_at > now())
$$;

/**
 * Reaches a case for the caller, or raises "Case not found." exactly as if it did not exist.
 * p_need 'manage' raises a plain refusal for someone who may read but not change it.
 */
create function public._welfare_reach(p_choir uuid, p_id uuid, p_need text,
  out case_id uuid, out my_level text, out can_manage boolean, out is_emergency boolean, out perms text[])
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  g public.welfare_access;
begin
  select w.id into case_id from public.welfare_cases w where w.id = p_id and w.choir_id = p_choir;
  if case_id is null then perform public._invalid('Case not found.'); end if;
  select * into g from public.welfare_access a where a.case_id = p_id and a.user_id = v_uid and public._welfare_live(a)
  order by case a.level when 'manage' then 0 when 'emergency' then 1 else 2 end limit 1;
  perms := public._choir_role_perms(v_uid, p_choir);
  is_emergency := g.level = 'emergency' and public.is_super_admin();
  if g.id is null or (not coalesce(is_emergency, false) and not ('welfare.view_assigned' = any (perms))) then
    perform public._invalid('Case not found.');
  end if;
  is_emergency := coalesce(is_emergency, false);
  my_level := g.level;
  can_manage := is_emergency or (g.level = 'manage' and 'welfare.manage' = any (perms));
  if p_need = 'manage' and not can_manage then perform public._deny('You can read this case but not change it.'); end if;
end $$;

create function public._welfare_log(p_case uuid, p_action text, p_summary text, p_reason text default '', p_outcome text default 'success') returns void
language plpgsql security definer set search_path = '' as $$
declare
  w public.welfare_cases;
begin
  select * into w from public.welfare_cases where id = p_case;
  perform public._audit('welfare.' || p_action, 'welfare', w.organisation_id, w.choir_id, 'welfare_case', w.id::text, w.case_number, p_summary, p_reason, '{}', p_outcome);
end $$;

/** People who may be named on a case: active profiles holding welfare.view_assigned from a whole-choir role here. */
create function public._welfare_eligible(p_choir uuid)
returns table (user_id uuid, name text, email text, can_manage boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, coalesce(nullif(p.full_name, ''), p.email), p.email, 'welfare.manage' = any (public._choir_role_perms(p.id, p_choir))
  from public.profiles p
  where p.status = 'active' and exists (select 1 from public.role_assignments a where a.user_id = p.id and a.choir_id = p_choir and a.scope = 'choir' and a.status = 'active')
    and 'welfare.view_assigned' = any (public._choir_role_perms(p.id, p_choir))
  order by 2
$$;

create function public._welfare_grant_to(p_case uuid, p_user uuid, p_level text, p_until timestamptz default null, p_reason text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  w public.welfare_cases;
begin
  select * into w from public.welfare_cases where id = p_case;
  update public.welfare_access a set status = 'revoked', revoked_at = now()
  where a.case_id = p_case and a.user_id = p_user and a.level <> 'emergency' and public._welfare_live(a);
  insert into public.welfare_access (case_id, choir_id, user_id, person_name, level, expires_at, reason, granted_by_name)
  values (p_case, w.choir_id, p_user, (select coalesce(nullif(full_name, ''), email) from public.profiles where id = p_user), p_level, p_until,
          left(coalesce(p_reason, ''), 500), public._me_name());
end $$;

create function public._welfare_row(w public.welfare_cases, g_level text, g_until timestamptz) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id', w.id, 'case_number', w.case_number, 'subject_membership_id', w.subject_membership_id, 'subject_name', w.subject_name,
    'case_type', w.case_type, 'sensitivity', w.sensitivity, 'status', w.status, 'assigned_name', w.assigned_name, 'opened_at', w.opened_at,
    'closed_at', w.closed_at, 'my_level', coalesce(g_level, ''), 'my_access_until', g_until)
$$;

-- ---------------------------------------------------------------------------------------
-- Reading
-- ---------------------------------------------------------------------------------------

create function public.welfare_list(p_choir uuid, p_closed boolean default false) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_perms text[] := public._choir_role_perms(v_uid, p_choir);
  v_super boolean := public.is_super_admin();
begin
  if not exists (select 1 from unnest(v_perms) k where k like 'welfare.%') and not v_super then perform public._deny(); end if;
  return (
    with mine as (
      select distinct on (a.case_id) a.case_id, a.level, a.expires_at from public.welfare_access a
      where a.choir_id = p_choir and a.user_id = v_uid and public._welfare_live(a)
      order by a.case_id, case a.level when 'manage' then 0 when 'emergency' then 1 else 2 end
    ), vis as (
      select w as wc, (w).id as id, (w).status as status, (w).opened_at as opened_at, m.level as g_level, m.expires_at as g_until from public.welfare_cases w join mine m on m.case_id = w.id
      where w.choir_id = p_choir and ('welfare.view_assigned' = any (v_perms) or (m.level = 'emergency' and v_super))
    )
    select jsonb_build_object(
      'cases', coalesce((select jsonb_agg(public._welfare_row(v.wc, v.g_level, v.g_until) order by v.opened_at desc)
                         from vis v where (v.status = 'closed') = coalesce(p_closed, false)), '[]'),
      'closed_count', (select count(*) from vis where status = 'closed'),
      -- Officers who run welfare see that other cases exist, never what they are.
      'other_count', case when 'welfare.manage' = any (v_perms) or v_super
                       then (select count(*) from public.welfare_cases w where w.choir_id = p_choir and w.id not in (select id from vis)) else 0 end,
      -- The Super Administrator's emergency list: numbers and dates only.
      'emergency_candidates', case when v_super then coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'case_number', w.case_number, 'status', w.status, 'opened_at', w.opened_at) order by w.opened_at desc)
                         from public.welfare_cases w where w.choir_id = p_choir and w.id not in (select id from vis)), '[]') else '[]' end,
      'can', jsonb_build_object('create', 'welfare.create' = any (v_perms), 'summary', v_perms && array['welfare.manage', 'welfare.approve_support'],
                                'export', 'welfare.export_restricted' = any (v_perms), 'emergency', v_super))
  );
end $$;

create function public.welfare_options(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_perms text[] := public._choir_role_perms(v_uid, p_choir);
begin
  if not (v_perms && array['welfare.create', 'welfare.manage']) then perform public._deny(); end if;
  return jsonb_build_object(
    'case_types', to_jsonb(public._welfare_types()),
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'full_name', m.full_name, 'member_number', m.member_number) order by m.full_name)
                         from public.memberships m where m.choir_id = p_choir and not m.archived), '[]'),
    'officers', coalesce((select jsonb_agg(jsonb_build_object('id', e.user_id, 'name', e.name, 'manage', e.can_manage)) from public._welfare_eligible(p_choir) e), '[]'),
    'currency', (select currency from public.choirs where id = p_choir));
end $$;

/** Opens a case. Every opening is a sensitive read, and is recorded. */
create function public.welfare_get(p_choir uuid, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  g public.welfare_access;
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'view');
  select * into w from public.welfare_cases where id = p_id;
  select * into g from public.welfare_access a where a.case_id = p_id and a.user_id = v_uid and public._welfare_live(a)
  order by case a.level when 'manage' then 0 when 'emergency' then 1 else 2 end limit 1;
  perform public._welfare_log(w.id, case when r.is_emergency then 'view_emergency' else 'view' end, 'Case opened');
  return public._welfare_row(w, g.level, g.expires_at) || jsonb_build_object(
    'summary', w.summary, 'outcome', w.outcome, 'retention', w.retention, 'created_by_name', w.created_by_name,
    'assigned_to', w.assigned_to, 'currency', (select currency from public.choirs where id = p_choir),
    'actions', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'action_type', a.action_type, 'action_date', a.action_date, 'notes', a.notes,
        'amount_minor', a.amount_minor, 'support_status', a.support_status, 'decided_by_name', a.decided_by_name, 'decision_note', a.decision_note,
        'created_by_name', a.created_by_name, 'created_by_me', a.created_by = v_uid, 'at', a.created_at,
        'payment', (select jsonb_build_object('number', t.number, 'status', t.status) from public.finance_transactions t where t.id = a.finance_transaction_id))
        order by a.created_at desc) from public.welfare_actions a where a.case_id = w.id), '[]'),
    'access', case when r.can_manage then coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'person_name', x.person_name, 'level', x.level, 'expires_at', x.expires_at,
        'granted_by_name', x.granted_by_name, 'reason', case when x.level = 'emergency' then x.reason else '' end, 'is_me', x.user_id = v_uid) order by x.created_at)
        from public.welfare_access x where x.case_id = w.id and public._welfare_live(x)), '[]') else '[]' end,
    'can', jsonb_build_object('manage', r.can_manage and w.status <> 'closed',
        'approve_support', ('welfare.approve_support' = any (r.perms) or r.is_emergency) and w.status <> 'closed', 'emergency', r.is_emergency));
end $$;

-- ---------------------------------------------------------------------------------------
-- Opening and running a case
-- ---------------------------------------------------------------------------------------

create function public.welfare_create(p_choir uuid, p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  m public.memberships;
  w public.welfare_cases;
  v_type text := btrim(coalesce(p ->> 'case_type', ''));
  v_summary text := btrim(coalesce(p ->> 'summary', ''));
  v_assignee uuid;
  v_key text := format('wc:%s:%s', p_choir, extract(year from current_date));
  n bigint;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not ('welfare.create' = any (public._choir_role_perms(v_uid, p_choir))) then perform public._deny(); end if;
  if not (v_type = any (public._welfare_types())) then perform public._invalid('Choose a type from the list.'); end if;
  if char_length(v_summary) < 5 then perform public._invalid('Write a short summary (at least 5 characters).'); end if;
  if char_length(v_summary) > 4000 then perform public._invalid('The summary is too long.'); end if;
  select * into m from public.memberships where id::text = coalesce(p ->> 'subject_membership_id', '') and choir_id = p_choir and not archived;
  if m.id is null then perform public._invalid('Choose a member of this choir.'); end if;
  if coalesce(p ->> 'assigned_to', '') <> '' then
    select e.user_id into v_assignee from public._welfare_eligible(p_choir) e where e.user_id::text = p ->> 'assigned_to' and e.can_manage;
    if v_assignee is null then perform public._invalid('Choose an officer who runs welfare cases in this choir.'); end if;
  end if;
  insert into public.counters (key, value) values (v_key, 0) on conflict (key) do nothing;
  update public.counters set value = value + 1 where key = v_key returning value into n;
  insert into public.welfare_cases (choir_id, organisation_id, case_number, subject_membership_id, subject_name, case_type, summary, sensitivity, status,
    assigned_to, assigned_name, created_by, created_by_name)
  values (p_choir, c.organisation_id, format('WC-%s-%s', extract(year from current_date), lpad(n::text, 4, '0')), m.id, m.full_name, v_type, v_summary,
    case when p ->> 'sensitivity' = 'high' then 'high' else 'standard' end, case when v_assignee is null then 'open' else 'assigned' end,
    v_assignee, coalesce((select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_assignee), ''), v_uid, public._me_name())
  returning * into w;
  perform public._welfare_grant_to(w.id, v_uid, 'manage');
  if v_assignee is not null and v_assignee <> v_uid then
    perform public._welfare_grant_to(w.id, v_assignee, 'manage');
    perform public._notify(array[v_assignee], p_choir, 'welfare', format('Welfare case %s was assigned to you', w.case_number), '',
      format('/app/c/%s/welfare/%s', p_choir, w.id), w.sensitivity = 'high');
  end if;
  perform public._welfare_log(w.id, 'open', 'Welfare case opened');
  return jsonb_build_object('id', w.id, 'case_number', w.case_number);
end $$;

create function public.welfare_update(p_choir uuid, p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  v_type text; v_summary text; v_status text; v_sens text;
  v_assignee uuid; v_changes text[] := '{}';
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'manage');
  select * into w from public.welfare_cases where id = p_id for update;
  if w.status = 'closed' then perform public._invalid('This case is closed.'); end if;
  v_type := coalesce(nullif(btrim(p ->> 'case_type'), ''), w.case_type);
  v_summary := coalesce(nullif(btrim(p ->> 'summary'), ''), w.summary);
  v_status := coalesce(nullif(p ->> 'status', ''), w.status);
  v_sens := case when p ? 'sensitivity' then case when p ->> 'sensitivity' = 'high' then 'high' else 'standard' end else w.sensitivity end;
  if not (v_type = any (public._welfare_types())) then perform public._invalid('Choose a type from the list.'); end if;
  if char_length(v_summary) < 5 or char_length(v_summary) > 4000 then perform public._invalid('The summary must be 5 to 4000 characters.'); end if;
  if v_status not in ('open', 'assigned', 'in_progress', 'resolved') then perform public._invalid('Use "Close case" to close it.'); end if;
  if coalesce(p ->> 'assigned_to', '') <> '' and (p ->> 'assigned_to') is distinct from w.assigned_to::text then
    select e.user_id into v_assignee from public._welfare_eligible(p_choir) e where e.user_id::text = p ->> 'assigned_to' and e.can_manage;
    if v_assignee is null then perform public._invalid('Choose an officer who runs welfare cases in this choir.'); end if;
    perform public._welfare_grant_to(w.id, v_assignee, 'manage');
    if v_status = 'open' then v_status := 'assigned'; end if;
    v_changes := v_changes || 'Reassigned'::text;
    perform public._notify(array[v_assignee], p_choir, 'welfare', format('Welfare case %s was assigned to you', w.case_number), '', format('/app/c/%s/welfare/%s', p_choir, w.id));
  end if;
  if v_status <> w.status then v_changes := v_changes || format('Status: %s -> %s', w.status, v_status); end if;
  if v_sens <> w.sensitivity then v_changes := v_changes || ('Sensitivity: ' || v_sens); end if;
  update public.welfare_cases set case_type = v_type, summary = v_summary, status = v_status, sensitivity = v_sens,
    assigned_to = coalesce(v_assignee, assigned_to),
    assigned_name = coalesce((select coalesce(nullif(full_name, ''), email) from public.profiles where id = v_assignee), assigned_name)
  where id = w.id;
  perform public._welfare_log(w.id, 'update', coalesce(nullif(array_to_string(v_changes, '; '), ''), 'Details changed'));
end $$;

create function public.welfare_action_add(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  v_type text := coalesce(p ->> 'action_type', '');
  v_notes text := btrim(coalesce(p ->> 'notes', ''));
  v_id uuid;
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'manage');
  select * into w from public.welfare_cases where id = p_id;
  if w.status = 'closed' then perform public._invalid('This case is closed.'); end if;
  if v_type not in ('note', 'contact', 'visit', 'referral', 'other') then perform public._invalid('Choose what was done.'); end if;
  if char_length(v_notes) < 2 or char_length(v_notes) > 4000 then perform public._invalid('Write the notes (2 to 4000 characters).'); end if;
  insert into public.welfare_actions (case_id, choir_id, action_type, action_date, notes, created_by, created_by_name)
  values (w.id, p_choir, v_type, coalesce(public._date(p, 'action_date', null, 'Date'), current_date), v_notes, v_uid, public._me_name()) returning id into v_id;
  if w.status in ('open', 'assigned') then update public.welfare_cases set status = 'in_progress' where id = w.id; end if;
  perform public._welfare_log(w.id, 'action', initcap(v_type) || ' recorded');
  return v_id;
end $$;

-- ---------------------------------------------------------------------------------------
-- Support: a second person decides; payment goes through finance with the case number only
-- ---------------------------------------------------------------------------------------

create function public.welfare_support_propose(p_choir uuid, p_id uuid, p_amount_minor bigint, p_notes text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  v_notes text := btrim(coalesce(p_notes, ''));
  v_id uuid;
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'manage');
  select * into w from public.welfare_cases where id = p_id;
  if w.status = 'closed' then perform public._invalid('This case is closed.'); end if;
  if p_amount_minor is null or p_amount_minor <= 0 then perform public._invalid('Enter an amount above zero.'); end if;
  if p_amount_minor > 100000000000 then perform public._invalid('That amount is too large.'); end if;
  if char_length(v_notes) < 3 or char_length(v_notes) > 4000 then perform public._invalid('Say what the support is for.'); end if;
  insert into public.welfare_actions (case_id, choir_id, action_type, notes, amount_minor, support_status, created_by, created_by_name)
  values (w.id, p_choir, 'support', v_notes, p_amount_minor, 'proposed', v_uid, public._me_name()) returning id into v_id;
  perform public._welfare_log(w.id, 'propose_support', format('Support of %s proposed', p_amount_minor));
  perform public._notify((select array_agg(distinct a.user_id) from public.welfare_access a where a.case_id = w.id and public._welfare_live(a)), p_choir, 'welfare',
    format('Support proposed on welfare case %s', w.case_number), '', format('/app/c/%s/welfare/%s', p_choir, w.id));
  return v_id;
end $$;

create function public.welfare_support_decide(p_choir uuid, p_id uuid, p_action uuid, p_decision text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  c public.choirs;
  a public.welfare_actions;
  v_note text := left(btrim(coalesce(p_note, '')), 1000);
  v_tx uuid; v_number text;
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'view');
  if not ('welfare.approve_support' = any (r.perms) or r.is_emergency) then perform public._deny(); end if;
  select * into w from public.welfare_cases where id = p_id;
  if w.status = 'closed' then perform public._invalid('This case is closed.'); end if;
  select * into a from public.welfare_actions where id = p_action and case_id = w.id and action_type = 'support' for update;
  if a.id is null then perform public._invalid('Support proposal not found.'); end if;
  if a.support_status <> 'proposed' then perform public._invalid('This proposal has already been decided.'); end if;
  if a.created_by = v_uid then perform public._deny('You proposed this support, so another person must decide it.'); end if;
  if p_decision = 'decline' then
    if v_note = '' then perform public._invalid('Say why.'); end if;
    update public.welfare_actions set support_status = 'declined', decided_by = v_uid, decided_by_name = public._me_name(), decided_at = now(), decision_note = v_note where id = a.id;
    perform public._welfare_log(w.id, 'decline_support', 'Support declined');
    return jsonb_build_object('status', 'declined');
  elsif p_decision <> 'approve' then
    perform public._invalid('Choose a decision.');
  end if;
  -- The payment carries the case number only: no name, no reason. Finance approves it separately.
  select * into c from public.choirs where id = p_choir;
  insert into public.finance_transactions (choir_id, organisation_id, transaction_type, category, payer_name, amount_minor, currency, transaction_date,
    description, status, number, submitted_at, source, source_ref, created_by, created_by_name)
  values (p_choir, c.organisation_id, 'expense', 'Welfare support', 'Welfare support', a.amount_minor, c.currency, current_date,
    'Welfare support for case ' || w.case_number, 'pending_approval', public._fin_next_number(p_choir), now(), 'welfare', w.case_number, v_uid, public._me_name())
  returning id, number into v_tx, v_number;
  update public.welfare_actions set support_status = 'approved', decided_by = v_uid, decided_by_name = public._me_name(), decided_at = now(),
    decision_note = v_note, finance_transaction_id = v_tx where id = a.id;
  perform public._welfare_log(w.id, 'approve_support', format('Support of %s approved; payment %s sent to finance for approval', a.amount_minor, v_number));
  perform public._notify(public._holders(p_choir, 'finance.approve'), p_choir, 'finance', 'Finance entry to approve: ' || v_number, 'Expense · Welfare support',
    format('/app/c/%s/finance', p_choir));
  return jsonb_build_object('status', 'approved', 'payment_number', v_number);
end $$;

-- ---------------------------------------------------------------------------------------
-- Who may see the case
-- ---------------------------------------------------------------------------------------

create function public.welfare_grant(p_choir uuid, p_id uuid, p_user uuid, p_level text, p_until date default null, p_reason text default '') returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  e record;
  v_level text := case when p_level = 'manage' then 'manage' else 'view' end;
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'manage');
  select * into w from public.welfare_cases where id = p_id;
  if w.status = 'closed' then perform public._invalid('This case is closed.'); end if;
  if p_until is not null and p_until < current_date then perform public._invalid('Choose a date from today on.'); end if;
  select * into e from public._welfare_eligible(p_choir) x where x.user_id = p_user;
  if e.user_id is null then perform public._invalid('Choose someone whose role in this choir includes welfare.'); end if;
  if v_level = 'manage' and not e.can_manage then perform public._invalid('This person''s role lets them read welfare cases, not run them.'); end if;
  perform public._welfare_grant_to(w.id, p_user, v_level,
    case when p_until is null then null else ((p_until + 1)::timestamp at time zone (select timezone from public.choirs where id = p_choir)) end, p_reason);
  perform public._welfare_log(w.id, 'grant_access', format('%s may now %s the case%s', e.name, case when v_level = 'manage' then 'run' else 'read' end,
    case when p_until is null then '' else ' until ' || p_until end));
  perform public._notify(array[p_user], p_choir, 'welfare', format('Welfare case %s was shared with you', w.case_number), '', format('/app/c/%s/welfare/%s', p_choir, w.id));
end $$;

create function public.welfare_revoke(p_choir uuid, p_id uuid, p_access uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  x public.welfare_access;
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'manage');
  select * into x from public.welfare_access a where a.id = p_access and a.case_id = p_id and public._welfare_live(a);
  if x.id is null then perform public._invalid('Access not found.'); end if;
  if x.level = 'manage' and (select count(*) from public.welfare_access a where a.case_id = p_id and a.level = 'manage' and public._welfare_live(a)) <= 1 then
    perform public._invalid('Someone must always be able to run the case. Name another person first.');
  end if;
  update public.welfare_access set status = 'revoked', revoked_at = now() where id = x.id;
  perform public._welfare_log(p_id, 'revoke_access', x.person_name || ' no longer has access');
end $$;

create function public.welfare_close(p_choir uuid, p_id uuid, p_outcome text, p_retention text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  w public.welfare_cases;
  v_outcome text := btrim(coalesce(p_outcome, ''));
begin
  select * into r from public._welfare_reach(p_choir, p_id, 'manage');
  select * into w from public.welfare_cases where id = p_id for update;
  if w.status = 'closed' then perform public._invalid('This case is already closed.'); end if;
  if char_length(v_outcome) < 3 or char_length(v_outcome) > 2000 then perform public._invalid('Write the outcome (3 to 2000 characters).'); end if;
  if coalesce(p_retention, '') not in ('standard', 'extended', 'review') then perform public._invalid('Choose how long to keep the record.'); end if;
  if exists (select 1 from public.welfare_actions where case_id = w.id and support_status = 'proposed') then
    perform public._invalid('Decide the open support proposal before closing the case.');
  end if;
  update public.welfare_cases set status = 'closed', closed_at = now(), outcome = v_outcome, retention = p_retention where id = w.id;
  perform public._welfare_log(w.id, 'close', 'Closed; record kept: ' || p_retention);
end $$;

/**
 * Emergency access ("break glass"): Super Administrator only, one case, 24 hours, a written
 * justification, audited, and everyone running the case is told. A refusal returns
 * {denied:true} so its audit row survives.
 */
create function public.welfare_emergency(p_choir uuid, p_id uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  w public.welfare_cases;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
  v_until timestamptz := now() + interval '24 hours';
begin
  select * into w from public.welfare_cases where id = p_id and choir_id = p_choir;
  if not public.is_super_admin() then
    perform public._audit('welfare.emergency_access', 'welfare', (select organisation_id from public.choirs where id = p_choir), p_choir, 'welfare_case', '', '',
      'Emergency welfare access attempted without the Super Administrator role', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  if w.id is null then perform public._invalid('Case not found.'); end if;
  if char_length(v_reason) < 15 then
    perform public._invalid('Write why emergency access is needed (at least a full sentence). It is recorded and shown to the people running the case.');
  end if;
  insert into public.welfare_access (case_id, choir_id, user_id, person_name, level, reason, expires_at, granted_by_name)
  values (w.id, p_choir, v_uid, public._me_name(), 'emergency', v_reason, v_until, 'Emergency access');
  perform public._welfare_log(w.id, 'emergency_access', 'Platform emergency access for 24 hours', v_reason);
  perform public._notify((select array_agg(distinct a.user_id) from public.welfare_access a where a.case_id = w.id and a.level = 'manage' and public._welfare_live(a)),
    p_choir, 'welfare', format('Emergency access was used on welfare case %s', w.case_number), '', format('/app/c/%s/welfare/%s', p_choir, w.id), true);
  return jsonb_build_object('ok', true, 'expires_at', v_until);
end $$;

-- ---------------------------------------------------------------------------------------
-- Summary (counts only, small numbers hidden) and export
-- ---------------------------------------------------------------------------------------

create function public._mask(n bigint) returns text language sql immutable set search_path = '' as $$
  select case when n = 0 then '0' when n < 3 then 'fewer than 3' else n::text end
$$;

create function public.welfare_summary(p_choir uuid, p_year int default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_year int := coalesce(p_year, extract(year from current_date)::int);
begin
  if not (public._choir_role_perms(v_uid, p_choir) && array['welfare.manage', 'welfare.approve_support']) then perform public._deny(); end if;
  return jsonb_build_object('year', v_year,
    'opened', public._mask((select count(*) from public.welfare_cases where choir_id = p_choir and extract(year from opened_at) = v_year)),
    'closed', public._mask((select count(*) from public.welfare_cases where choir_id = p_choir and extract(year from closed_at) = v_year)),
    'open_now', public._mask((select count(*) from public.welfare_cases where choir_id = p_choir and status <> 'closed')),
    'by_status', (select jsonb_agg(jsonb_build_object('label', s, 'count', public._mask((select count(*) from public.welfare_cases where choir_id = p_choir and status = s))))
                  from unnest(array['open', 'assigned', 'in_progress', 'resolved', 'closed']) s),
    'by_type', coalesce((select jsonb_agg(jsonb_build_object('label', t, 'count', public._mask(n))) from (
        select t, (select count(*) from public.welfare_cases where choir_id = p_choir and case_type = t and extract(year from opened_at) = v_year) n
        from unnest(public._welfare_types()) t) x where n > 0), '[]'));
end $$;

/** welfare.export_restricted (explicit only), and even then only the cases the caller is named on. */
create function public.welfare_export(p_choir uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid := (select organisation_id from public.choirs where id = p_choir);
  v_rows jsonb;
begin
  if not ('welfare.export_restricted' = any (public._choir_role_perms(v_uid, p_choir))) then
    perform public._audit('welfare.export', 'welfare', v_org, p_choir, 'welfare_case', '', '', 'Welfare export refused: no permission', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('case_number', w.case_number, 'subject_name', w.subject_name, 'case_type', w.case_type, 'sensitivity', w.sensitivity,
      'status', w.status, 'assigned_name', w.assigned_name, 'opened', w.opened_at::date, 'closed', w.closed_at::date, 'retention', w.retention) order by w.opened_at desc), '[]')
  into v_rows from public.welfare_cases w
  where w.choir_id = p_choir and exists (select 1 from public.welfare_access a where a.case_id = w.id and a.user_id = v_uid and public._welfare_live(a));
  perform public._audit('welfare.export', 'welfare', v_org, p_choir, 'welfare_case', '', '', format('%s welfare case records exported', jsonb_array_length(v_rows)));
  return jsonb_build_object('rows', v_rows);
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

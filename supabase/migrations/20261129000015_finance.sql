-- CHOIR360 Phase 6a: finance.
--
-- Money is whole minor units (pesewas, cents) in bigint, never fractions.
-- Entries: draft -> pending_approval -> approved | returned (back to draft edits) | rejected.
--   * The approver is NEVER the person who recorded the entry.
--   * Choir setting fin_threshold_minor: entries below it are approved on submission
--     (0 = every entry needs a second person).
--   * Numbers TX-YYYY-00001 are given on SUBMISSION (discarded drafts leave no gaps).
--   * Approved entries are never edited or deleted. finance.reverse raises a linked reversal
--     entry, approved like any entry; the original is marked reversed once it is approved.
-- finance.view sees the books; a recorder without it sees only their own entries. A member
-- sees only their own statement (contributions expected vs. paid).
-- Patron support: pledges, gifts in kind, and donations linked to finance entries
-- (patrons.view_support_records). A linked pledge becomes "received" when its entry is approved.

alter table public.choirs add column fin_threshold_minor bigint not null default 0 check (fin_threshold_minor >= 0);
alter table public.choirs add column fin_methods text[] not null default array['Cash', 'Bank transfer', 'Mobile Money', 'Cheque'];

create table public.finance_accounts (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 100),
  account_type text not null default 'cash' check (account_type in ('cash', 'bank', 'mobile_money', 'other')),
  account_ref text not null default '' check (char_length(account_ref) <= 100),
  opening_balance_minor bigint not null default 0,
  opening_date date not null default current_date,
  status text not null default 'active' check (status in ('active', 'closed')),
  created_at timestamptz not null default now()
);
create unique index finance_accounts_name_key on public.finance_accounts (choir_id, lower(name));

create table public.contribution_types (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 100),
  kind text not null default 'dues' check (kind in ('dues', 'levy', 'donation', 'other')),
  amount_expected_minor bigint not null default 0 check (amount_expected_minor >= 0),
  frequency text not null default 'monthly' check (frequency in ('monthly', 'quarterly', 'annual', 'one_off', 'none')),
  applies_from date not null default date_trunc('year', current_date)::date,
  description text not null default '' check (char_length(description) <= 500),
  active boolean not null default true,
  created_at timestamptz not null default now()
);
create unique index contribution_types_name_key on public.contribution_types (choir_id, lower(name));

create table public.patron_support (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  patron_id uuid not null references public.patrons (id) on delete restrict,
  support_type text not null default 'pledge' check (support_type in ('pledge', 'donation', 'sponsorship', 'in_kind', 'other')),
  description text not null default '' check (char_length(description) <= 500),
  commitment_minor bigint not null default 0 check (commitment_minor >= 0),
  support_date date not null default current_date,
  status text not null default 'pledged' check (status in ('pledged', 'received', 'cancelled')),
  notes text not null default '' check (char_length(notes) <= 1000),
  finance_transaction_id uuid,
  created_by_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.finance_transactions (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  organisation_id uuid not null references public.organisations (id) on delete cascade,
  number text not null default '',
  entry text not null default 'normal' check (entry in ('normal', 'reversal')),
  transaction_type text not null check (transaction_type in ('income', 'expense')),
  category text not null check (char_length(category) between 1 and 60),
  contribution_type_id uuid references public.contribution_types (id) on delete set null,
  membership_id uuid references public.memberships (id) on delete set null,
  payer_name text not null default '' check (char_length(payer_name) <= 150),
  patron_id uuid references public.patrons (id) on delete set null,
  patron_support_id uuid references public.patron_support (id) on delete set null,
  account_id uuid references public.finance_accounts (id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0 and amount_minor <= 100000000000),
  currency text not null,
  transaction_date date not null,
  payment_method text not null default '' check (char_length(payment_method) <= 40),
  reference text not null default '' check (char_length(reference) <= 120),
  description text not null default '' check (char_length(description) <= 1000),
  status text not null default 'draft' check (status in ('draft', 'pending_approval', 'returned', 'approved', 'rejected')),
  reversed boolean not null default false,
  reversed_by_id uuid,
  reversal_of_id uuid references public.finance_transactions (id) on delete restrict,
  reversal_reason text not null default '' check (char_length(reversal_reason) <= 500),
  source text not null default 'finance' check (source in ('finance', 'welfare', 'asset', 'booking')),
  source_ref text not null default '',
  created_by uuid,
  created_by_name text not null default '',
  submitted_at timestamptz,
  approved_by uuid,
  approved_by_name text not null default '',
  approved_at timestamptz,
  auto_approved boolean not null default false,
  review_note text not null default '' check (char_length(review_note) <= 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index finance_tx_choir_idx on public.finance_transactions (choir_id, transaction_date desc);
create unique index finance_tx_number_key on public.finance_transactions (choir_id, number) where number <> '';
create trigger finance_tx_touch before update on public.finance_transactions for each row execute function public._touch_updated_at();
alter table public.patron_support add constraint patron_support_tx_fk foreign key (finance_transaction_id) references public.finance_transactions (id) on delete set null;

/** Approved entries can never be edited (except being marked reversed) or deleted, by anyone. */
create function public._finance_guard() returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'DELETE' then
    if old.status = 'approved' or old.number <> '' then raise exception 'A submitted or approved finance entry cannot be deleted.'; end if;
    return old;
  end if;
  if old.status = 'approved' then
    if (to_jsonb(new) - 'reversed' - 'reversed_by_id' - 'updated_at') is distinct from (to_jsonb(old) - 'reversed' - 'reversed_by_id' - 'updated_at') then
      raise exception 'An approved finance entry cannot be changed. Reverse it instead.';
    end if;
  end if;
  return new;
end $$;
create trigger finance_tx_guard before update or delete on public.finance_transactions for each row execute function public._finance_guard();

create table public.finance_evidence (
  id uuid primary key default gen_random_uuid(),
  transaction_id uuid not null references public.finance_transactions (id) on delete restrict,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  storage_path text not null,
  file_name text not null default '',
  size_bytes bigint not null default 0,
  uploaded_by_name text not null default '',
  created_at timestamptz not null default now()
);

create table public.budgets (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  name text not null check (char_length(name) between 2 and 100),
  period_start date not null,
  period_end date not null,
  lines jsonb not null default '[]',
  status text not null default 'draft' check (status in ('draft', 'approved', 'archived')),
  prepared_by uuid,
  prepared_by_name text not null default '',
  approved_by_name text not null default '',
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  constraint budgets_period check (period_end >= period_start and period_end <= period_start + 400)
);

-- ---------------------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------------------

alter table public.finance_accounts enable row level security;
alter table public.contribution_types enable row level security;
alter table public.patron_support enable row level security;
alter table public.finance_transactions enable row level security;
alter table public.finance_evidence enable row level security;
alter table public.budgets enable row level security;
grant select on public.finance_accounts, public.contribution_types, public.patron_support, public.finance_transactions, public.finance_evidence, public.budgets to authenticated;

create policy finance_accounts_read on public.finance_accounts for select to authenticated
  using (public.choir_perms(choir_id) && array['finance.view', 'finance.record', 'finance.approve']);
-- Members see contribution types (what they are expected to pay).
create policy contribution_types_read on public.contribution_types for select to authenticated using (public.can_see_choir(choir_id));
create policy patron_support_read on public.patron_support for select to authenticated
  using (public.has_choir_perm(choir_id, 'patrons.view_support_records') or public.has_choir_perm(choir_id, 'finance.view'));
create policy finance_tx_read on public.finance_transactions for select to authenticated using (
  public.has_choir_perm(choir_id, 'finance.view') or public.has_choir_perm(choir_id, 'finance.approve')
  or (created_by = (select auth.uid()) and public.has_choir_perm(choir_id, 'finance.record'))
);
create policy finance_evidence_read on public.finance_evidence for select to authenticated
  using (exists (select 1 from public.finance_transactions t where t.id = transaction_id));
create policy budgets_read on public.budgets for select to authenticated
  using (public.choir_perms(choir_id) && array['finance.view', 'finance.manage_budgets']);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('finance-evidence', 'finance-evidence', false, 10485760, array['application/pdf', 'image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

/** Upload path fin/<choir>/<transaction>/...: finance.record, entry still editable by the caller. */
create function public.can_upload_finance_file(p_path text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  t public.finance_transactions;
begin
  if split_part(p_path, '/', 1) <> 'fin' then return false; end if;
  begin
    select * into t from public.finance_transactions where id = split_part(p_path, '/', 3)::uuid and choir_id = split_part(p_path, '/', 2)::uuid;
  exception when others then return false;
  end;
  return t.id is not null and t.status in ('draft', 'returned', 'pending_approval') and public.has_choir_perm(t.choir_id, 'finance.record');
end $$;
create policy finance_evidence_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'finance-evidence' and public.can_upload_finance_file(name));
create policy finance_evidence_read_file on storage.objects for select to authenticated
  using (bucket_id = 'finance-evidence' and public.may_read_file(bucket_id, name));

-- ---------------------------------------------------------------------------------------
-- Setup: settings, accounts, contribution types
-- ---------------------------------------------------------------------------------------

create function public.finance_settings_save(p_choir uuid, p_threshold_minor bigint, p_methods text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_methods text[];
begin
  if not public.has_choir_perm(p_choir, 'choirs.manage') then perform public._deny(); end if;
  if p_threshold_minor is null or p_threshold_minor < 0 then perform public._invalid('The approval limit cannot be negative.'); end if;
  select coalesce(array_agg(distinct left(btrim(m), 40)) filter (where btrim(m) <> ''), '{}') into v_methods from unnest(coalesce(p_methods, '{}')) m;
  if cardinality(v_methods) = 0 then perform public._invalid('Keep at least one payment method.'); end if;
  update public.choirs set fin_threshold_minor = p_threshold_minor, fin_methods = v_methods where id = p_choir;
  perform public._audit('finance.settings', 'finance', (select organisation_id from public.choirs where id = p_choir), p_choir, 'choir', p_choir::text, '',
    format('Approval limit %s; methods: %s', p_threshold_minor, array_to_string(v_methods, ', ')));
end $$;

create function public.finance_account_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  a public.finance_accounts;
  v_name text; v_type text; v_status text;
begin
  if not public.has_choir_perm(p_choir, 'finance.manage_budgets') then perform public._deny(); end if;
  if p_id is not null then
    select * into a from public.finance_accounts where id = p_id and choir_id = p_choir;
    if a.id is null then perform public._invalid('Account not found.'); end if;
  end if;
  v_name := public._txt(p, 'name', coalesce(a.name, ''), 100);
  v_type := coalesce(nullif(p ->> 'account_type', ''), a.account_type, 'cash');
  v_status := coalesce(nullif(p ->> 'status', ''), a.status, 'active');
  if char_length(v_name) < 2 then perform public._invalid('Give the account a name.'); end if;
  if v_type not in ('cash', 'bank', 'mobile_money', 'other') then perform public._invalid('Unknown account type.'); end if;
  if v_status not in ('active', 'closed') then perform public._invalid('Unknown status.'); end if;
  if exists (select 1 from public.finance_accounts where choir_id = p_choir and lower(name) = lower(v_name) and id is distinct from p_id) then perform public._invalid('There is already an account with that name.'); end if;
  if p_id is null then
    insert into public.finance_accounts (choir_id, name, account_type, account_ref, opening_balance_minor, opening_date)
    values (p_choir, v_name, v_type, public._txt(p, 'account_ref', '', 100), coalesce((p ->> 'opening_balance_minor')::bigint, 0),
            coalesce(public._date(p, 'opening_date', null, 'Opening date'), current_date))
    returning * into a;
  else
    -- The opening balance is fixed once entries use the account.
    if (p ? 'opening_balance_minor') and (p ->> 'opening_balance_minor')::bigint is distinct from a.opening_balance_minor
       and exists (select 1 from public.finance_transactions where account_id = a.id and status = 'approved') then
      perform public._invalid('The opening balance can''t change once approved entries use this account.');
    end if;
    update public.finance_accounts set name = v_name, account_type = v_type, account_ref = public._txt(p, 'account_ref', a.account_ref, 100), status = v_status,
      opening_balance_minor = coalesce((p ->> 'opening_balance_minor')::bigint, a.opening_balance_minor) where id = a.id;
  end if;
  perform public._audit('finance.account', 'finance', (select organisation_id from public.choirs where id = p_choir), p_choir, 'finance_account', a.id::text, v_name,
    case when p_id is null then 'Account added' else 'Account updated' end);
  return a.id;
exception when invalid_text_representation then
  perform public._invalid('Please check the amounts entered.');
end $$;

create function public.contribution_type_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.contribution_types;
  v_name text; v_kind text; v_freq text; v_amount bigint;
begin
  if not public.has_choir_perm(p_choir, 'finance.manage_budgets') then perform public._deny(); end if;
  if p_id is not null then
    select * into c from public.contribution_types where id = p_id and choir_id = p_choir;
    if c.id is null then perform public._invalid('Contribution type not found.'); end if;
  end if;
  v_name := public._txt(p, 'name', coalesce(c.name, ''), 100);
  v_kind := coalesce(nullif(p ->> 'kind', ''), c.kind, 'dues');
  v_freq := coalesce(nullif(p ->> 'frequency', ''), c.frequency, 'monthly');
  v_amount := coalesce((p ->> 'amount_expected_minor')::bigint, c.amount_expected_minor, 0);
  if char_length(v_name) < 2 then perform public._invalid('Give it a name.'); end if;
  if v_kind not in ('dues', 'levy', 'donation', 'other') then perform public._invalid('Unknown kind.'); end if;
  if v_freq not in ('monthly', 'quarterly', 'annual', 'one_off', 'none') then perform public._invalid('Unknown frequency.'); end if;
  if v_amount < 0 then perform public._invalid('The amount cannot be negative.'); end if;
  if exists (select 1 from public.contribution_types where choir_id = p_choir and lower(name) = lower(v_name) and id is distinct from p_id) then perform public._invalid('There is already one with that name.'); end if;
  if p_id is null then
    insert into public.contribution_types (choir_id, name, kind, amount_expected_minor, frequency, applies_from, description, active)
    values (p_choir, v_name, v_kind, v_amount, v_freq, coalesce(public._date(p, 'applies_from', null, 'Applies from', false), date_trunc('year', current_date)::date),
            public._txt(p, 'description', '', 500), coalesce((p ->> 'active')::boolean, true))
    returning * into c;
  else
    update public.contribution_types set name = v_name, kind = v_kind, amount_expected_minor = v_amount, frequency = v_freq,
      applies_from = coalesce(public._date(p, 'applies_from', c.applies_from, 'Applies from', false), c.applies_from),
      description = public._txt(p, 'description', c.description, 500), active = coalesce((p ->> 'active')::boolean, c.active) where id = c.id;
  end if;
  return c.id;
exception when invalid_text_representation then
  perform public._invalid('Please check the amounts entered.');
end $$;

-- ---------------------------------------------------------------------------------------
-- Entries
-- ---------------------------------------------------------------------------------------

create function public._fin_categories(p_type text) returns text[]
language sql immutable set search_path = '' as $$
  select case p_type
    when 'income' then array['Dues', 'Levies', 'Donations', 'Patron support', 'Offertory share', 'Event income', 'Booking fees', 'Sales', 'Grants', 'Other income']
    else array['Music and scores', 'Robes and uniforms', 'Instruments and equipment', 'Maintenance and repairs', 'Transport', 'Refreshments', 'Events',
               'Welfare support', 'Honoraria', 'Administration', 'Bank charges', 'Other expenses'] end
$$;

/** Create (p_id null) or edit a draft/returned entry the caller recorded. */
create function public.finance_entry_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  c public.choirs;
  t public.finance_transactions;
  v_type text; v_cat text; v_amount bigint; v_date date; v_method text;
  v_account uuid; v_member uuid; v_ctype uuid; v_patron uuid; v_support uuid;
begin
  select * into c from public.choirs where id = p_choir;
  if c.id is null or not public.has_choir_perm(p_choir, 'finance.record') then perform public._deny(); end if;
  if p_id is not null then
    select * into t from public.finance_transactions where id = p_id and choir_id = p_choir;
    if t.id is null then perform public._invalid('Entry not found.'); end if;
    if t.status not in ('draft', 'returned') then perform public._invalid('Only a draft or returned entry can be edited.'); end if;
    if t.created_by is distinct from v_uid then perform public._deny('Only the person who recorded this entry can edit it.'); end if;
    if t.entry = 'reversal' then perform public._invalid('A reversal cannot be edited.'); end if;
  end if;
  v_type := coalesce(nullif(p ->> 'transaction_type', ''), t.transaction_type);
  if v_type not in ('income', 'expense') then perform public._invalid('Choose income or expense.'); end if;
  v_cat := public._txt(p, 'category', coalesce(t.category, ''), 60);
  if not (v_cat = any (public._fin_categories(v_type))) then perform public._invalid('Choose a category from the list.'); end if;
  v_amount := coalesce((p ->> 'amount_minor')::bigint, t.amount_minor);
  if v_amount is null or v_amount <= 0 then perform public._invalid('Enter an amount above zero.'); end if;
  if v_amount > 100000000000 then perform public._invalid('That amount is too large.'); end if;
  v_date := coalesce(public._date(p, 'transaction_date', t.transaction_date, 'Date'), current_date);
  v_method := public._txt(p, 'payment_method', coalesce(t.payment_method, ''), 40);
  if v_method <> '' and not (v_method = any (c.fin_methods)) then perform public._invalid('Choose one of the choir''s payment methods.'); end if;
  if coalesce(p ->> 'account_id', '') <> '' then
    select id into v_account from public.finance_accounts where id::text = p ->> 'account_id' and choir_id = p_choir and status = 'active';
    if v_account is null then perform public._invalid('Choose an open account of this choir.'); end if;
  end if;
  if coalesce(p ->> 'membership_id', '') <> '' then
    select id into v_member from public.memberships where id::text = p ->> 'membership_id' and choir_id = p_choir;
    if v_member is null then perform public._invalid('Choose a member of this choir.'); end if;
  end if;
  if coalesce(p ->> 'contribution_type_id', '') <> '' then
    select id into v_ctype from public.contribution_types where id::text = p ->> 'contribution_type_id' and choir_id = p_choir;
    if v_ctype is null then perform public._invalid('Choose a contribution type of this choir.'); end if;
    if v_type <> 'income' then perform public._invalid('A contribution is income.'); end if;
  end if;
  if coalesce(p ->> 'patron_id', '') <> '' then
    select pa.id into v_patron from public.patrons pa join public.patron_affiliations af on af.patron_id = pa.id and af.choir_id = p_choir and af.status = 'active'
    where pa.id::text = p ->> 'patron_id';
    if v_patron is null then perform public._invalid('Choose a patron of this choir.'); end if;
  end if;
  if coalesce(p ->> 'patron_support_id', '') <> '' then
    select id into v_support from public.patron_support where id::text = p ->> 'patron_support_id' and choir_id = p_choir and patron_id = v_patron and status = 'pledged';
    if v_support is null then perform public._invalid('Choose an open pledge of that patron.'); end if;
  end if;
  if p_id is null then
    insert into public.finance_transactions (choir_id, organisation_id, transaction_type, category, contribution_type_id, membership_id, payer_name, patron_id,
      patron_support_id, account_id, amount_minor, currency, transaction_date, payment_method, reference, description, created_by, created_by_name)
    values (p_choir, c.organisation_id, v_type, v_cat, v_ctype, v_member, public._txt(p, 'payer_name', '', 150), v_patron, v_support, v_account, v_amount,
      c.currency, v_date, v_method, public._txt(p, 'reference', '', 120), public._txt(p, 'description', '', 1000), v_uid, public._me_name())
    returning * into t;
  else
    update public.finance_transactions set transaction_type = v_type, category = v_cat, contribution_type_id = v_ctype, membership_id = v_member,
      payer_name = public._txt(p, 'payer_name', t.payer_name, 150), patron_id = v_patron, patron_support_id = v_support, account_id = v_account,
      amount_minor = v_amount, transaction_date = v_date, payment_method = v_method, reference = public._txt(p, 'reference', t.reference, 120),
      description = public._txt(p, 'description', t.description, 1000)
    where id = t.id;
  end if;
  return t.id;
exception when invalid_text_representation then
  perform public._invalid('Please check the amounts entered.');
end $$;

create function public._fin_next_number(p_choir uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_key text := format('tx:%s:%s', p_choir, extract(year from current_date));
  n bigint;
begin
  insert into public.counters (key, value) values (v_key, 0) on conflict (key) do nothing;
  update public.counters set value = value + 1 where key = v_key returning value into n;
  return format('TX-%s-%s', extract(year from current_date), lpad(n::text, 5, '0'));
end $$;

/** Approves an entry (internal): marks a reversed original, and a linked pledge received. */
create function public._fin_approve(p_id uuid, p_by uuid, p_by_name text, p_auto boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  t public.finance_transactions;
begin
  update public.finance_transactions set status = 'approved', approved_by = p_by, approved_by_name = p_by_name, approved_at = now(), auto_approved = p_auto
  where id = p_id returning * into t;
  if t.entry = 'reversal' and t.reversal_of_id is not null then
    update public.finance_transactions set reversed = true, reversed_by_id = t.id where id = t.reversal_of_id;
    update public.patron_support set status = 'pledged', finance_transaction_id = null where finance_transaction_id = t.reversal_of_id;
  elsif t.patron_support_id is not null then
    update public.patron_support set status = 'received', finance_transaction_id = t.id where id = t.patron_support_id;
  end if;
end $$;

/** submit (finance.submit, the recorder) | approve | return | reject (finance.approve, never the recorder) */
create function public.finance_entry_decide(p_choir uuid, p_id uuid, p_action text, p_note text default '', p_account uuid default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.finance_transactions;
  c public.choirs;
  v_note text := left(btrim(coalesce(p_note, '')), 500);
  v_to text;
begin
  select * into c from public.choirs where id = p_choir;
  select * into t from public.finance_transactions where id = p_id and choir_id = p_choir for update;
  if t.id is null then perform public._invalid('Entry not found.'); end if;
  if p_action = 'submit' then
    if not public.has_choir_perm(p_choir, 'finance.submit') then perform public._deny(); end if;
    if t.created_by is distinct from v_uid then perform public._deny('Only the person who recorded this entry can submit it.'); end if;
    if t.status not in ('draft', 'returned') then perform public._invalid('This entry has already been submitted.'); end if;
    update public.finance_transactions set status = 'pending_approval', submitted_at = now(),
      number = case when number = '' then public._fin_next_number(p_choir) else number end where id = t.id returning * into t;
    if c.fin_threshold_minor > 0 and t.amount_minor < c.fin_threshold_minor and t.account_id is not null and t.entry = 'normal' then
      perform public._fin_approve(t.id, null, 'Approved automatically (below the approval limit)', true);
      v_to := 'approved';
    else
      v_to := 'pending_approval';
      perform public._notify(public._holders(p_choir, 'finance.approve'), p_choir, 'finance', 'Finance entry to approve: ' || t.number,
        initcap(t.transaction_type) || ' · ' || t.category, format('/app/c/%s/finance', p_choir));
    end if;
  elsif p_action in ('approve', 'return', 'reject') then
    if not public.has_choir_perm(p_choir, 'finance.approve') then perform public._deny(); end if;
    if t.status <> 'pending_approval' then perform public._invalid('This entry is not waiting for approval.'); end if;
    if t.created_by = v_uid then perform public._deny('You recorded this entry, so another officer must decide it.'); end if;
    if p_action in ('return', 'reject') and v_note = '' then perform public._invalid('Say why.'); end if;
    if p_action = 'approve' then
      if p_account is not null then
        if not exists (select 1 from public.finance_accounts where id = p_account and choir_id = p_choir and status = 'active') then perform public._invalid('Choose an open account of this choir.'); end if;
        update public.finance_transactions set account_id = p_account where id = t.id;
      elsif t.account_id is null then
        perform public._invalid('Choose the account the money was paid into or out of.');
      end if;
      update public.finance_transactions set review_note = v_note where id = t.id;
      perform public._fin_approve(t.id, v_uid, public._me_name(), false);
      v_to := 'approved';
    else
      v_to := case when p_action = 'return' then 'returned' else 'rejected' end;
      update public.finance_transactions set status = v_to, review_note = v_note, approved_by = v_uid, approved_by_name = public._me_name(), approved_at = now() where id = t.id;
    end if;
    if t.created_by is not null then
      perform public._notify(array[t.created_by], p_choir, 'finance', format('Finance entry %s %s', t.number, case v_to when 'approved' then 'approved' when 'returned' then 'returned to you' else 'rejected' end),
        '', format('/app/c/%s/finance', p_choir));
    end if;
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('finance.' || p_action, 'finance', c.organisation_id, p_choir, 'finance_transaction', t.id::text, t.number,
    format('%s %s %s: %s -> %s', initcap(t.transaction_type), t.amount_minor, t.currency, t.status, v_to), v_note);
  return jsonb_build_object('status', v_to, 'number', (select number from public.finance_transactions where id = t.id));
end $$;

/** Deletes the caller's own unsubmitted draft (never numbered). */
create function public.finance_entry_discard(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.finance_transactions;
begin
  select * into t from public.finance_transactions where id = p_id and choir_id = p_choir;
  if t.id is null or t.created_by is distinct from v_uid or t.status <> 'draft' or t.number <> '' then perform public._invalid('Only your own unsubmitted draft can be discarded.'); end if;
  if exists (select 1 from public.finance_evidence where transaction_id = t.id) then perform public._invalid('This draft has evidence attached; submit it or ask an officer.'); end if;
  delete from public.finance_transactions where id = t.id;
end $$;

/** Corrects an approved entry by a linked reversal (finance.reverse), which then needs approval. */
create function public.finance_entry_reverse(p_choir uuid, p_id uuid, p_reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  t public.finance_transactions;
  v_id uuid;
  v_reason text := left(btrim(coalesce(p_reason, '')), 500);
begin
  if not public.has_choir_perm(p_choir, 'finance.reverse') then perform public._deny(); end if;
  select * into t from public.finance_transactions where id = p_id and choir_id = p_choir for update;
  if t.id is null then perform public._invalid('Entry not found.'); end if;
  if t.status <> 'approved' or t.entry = 'reversal' then perform public._invalid('Only an approved entry can be reversed.'); end if;
  if t.reversed then perform public._invalid('This entry has already been reversed.'); end if;
  if exists (select 1 from public.finance_transactions where reversal_of_id = t.id and status in ('draft', 'pending_approval', 'returned')) then
    perform public._invalid('A reversal of this entry is already waiting.');
  end if;
  if v_reason = '' then perform public._invalid('Say why the entry is being reversed.'); end if;
  insert into public.finance_transactions (choir_id, organisation_id, entry, transaction_type, category, contribution_type_id, membership_id, payer_name, patron_id,
    account_id, amount_minor, currency, transaction_date, payment_method, reference, description, status, reversal_of_id, reversal_reason, number, submitted_at,
    source, source_ref, created_by, created_by_name)
  values (p_choir, t.organisation_id, 'reversal', t.transaction_type, t.category, t.contribution_type_id, t.membership_id, t.payer_name, t.patron_id,
    t.account_id, t.amount_minor, t.currency, current_date, t.payment_method, t.number, 'Reversal of ' || t.number, 'pending_approval', t.id, v_reason,
    public._fin_next_number(p_choir), now(), t.source, t.source_ref, v_uid, public._me_name())
  returning id into v_id;
  perform public._notify(public._holders(p_choir, 'finance.approve'), p_choir, 'finance', 'Reversal to approve: ' || t.number, '', format('/app/c/%s/finance', p_choir));
  perform public._audit('finance.reverse', 'finance', t.organisation_id, p_choir, 'finance_transaction', t.id::text, t.number, 'Reversal raised', v_reason);
  return v_id;
end $$;

/** Registers a receipt just uploaded to finance-evidence/fin/<choir>/<entry>/... */
create function public.finance_evidence_add(p_choir uuid, p_id uuid, p_path text, p_file_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  o record;
  v_id uuid;
begin
  if not public.can_upload_finance_file(p_path) or split_part(p_path, '/', 3) <> p_id::text or split_part(p_path, '/', 2) <> p_choir::text then perform public._deny(); end if;
  select so.name, so.metadata into o from storage.objects so where so.bucket_id = 'finance-evidence' and so.name = p_path;
  if o.name is null then perform public._invalid('The upload did not finish. Try again.'); end if;
  insert into public.finance_evidence (transaction_id, choir_id, storage_path, file_name, size_bytes, uploaded_by_name)
  values (p_id, p_choir, p_path, left(coalesce(p_file_name, ''), 255), coalesce((o.metadata ->> 'size')::bigint, 0), public._me_name()) returning id into v_id;
  return v_id;
end $$;

create function public.finance_evidence_open(p_choir uuid, p_evidence uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  e public.finance_evidence;
  t public.finance_transactions;
begin
  select * into e from public.finance_evidence where id = p_evidence and choir_id = p_choir;
  select * into t from public.finance_transactions where id = e.transaction_id;
  if e.id is null or not (public.has_choir_perm(p_choir, 'finance.view') or public.has_choir_perm(p_choir, 'finance.approve') or t.created_by = v_uid) then
    perform public._invalid('Not found.');
  end if;
  insert into public.file_open_grants (user_id, bucket, path, expires_at) values (v_uid, 'finance-evidence', e.storage_path, now() + interval '2 minutes');
  return jsonb_build_object('bucket', 'finance-evidence', 'path', e.storage_path, 'file_name', e.file_name);
end $$;

-- ---------------------------------------------------------------------------------------
-- Balances, statements, budgets, patron support
-- ---------------------------------------------------------------------------------------

/** Signed effect of an approved entry on an account (a reversal counts against its type). */
create function public._fin_signed(t public.finance_transactions) returns bigint
language sql immutable set search_path = '' as $$
  select case when t.status <> 'approved' then 0
    else (case when t.transaction_type = 'income' then 1 else -1 end) * (case when t.entry = 'reversal' then -1 else 1 end) * t.amount_minor end
$$;

create function public.finance_summary(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if not (public.has_choir_perm(p_choir, 'finance.view') or public.has_choir_perm(p_choir, 'finance.approve')) then perform public._deny(); end if;
  return jsonb_build_object(
    'currency', (select currency from public.choirs where id = p_choir),
    'accounts', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'account_type', a.account_type, 'status', a.status,
        'balance_minor', a.opening_balance_minor + coalesce((select sum(public._fin_signed(t)) from public.finance_transactions t where t.account_id = a.id), 0)) order by a.name)
      from public.finance_accounts a where a.choir_id = p_choir), '[]'),
    'this_year', (select jsonb_build_object(
        'income_minor', coalesce(sum(public._fin_signed(t)) filter (where t.transaction_type = 'income'), 0),
        'expense_minor', -coalesce(sum(public._fin_signed(t)) filter (where t.transaction_type = 'expense'), 0))
      from public.finance_transactions t where t.choir_id = p_choir and t.transaction_date >= date_trunc('year', current_date)),
    'waiting', (select count(*) from public.finance_transactions where choir_id = p_choir and status = 'pending_approval'));
end $$;

/** Expected contributions vs. paid, for one membership. */
create function public._fin_statement(p_choir uuid, p_membership uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  with m as (select * from public.memberships where id = p_membership and choir_id = p_choir),
  ct as (
    select c.*, greatest(date_trunc('year', current_date)::date, c.applies_from, coalesce((select joined_on from m), c.applies_from)) as start_on
    from public.contribution_types c where c.choir_id = p_choir and c.active and c.frequency <> 'none'
  )
  select jsonb_build_object('member', (select full_name from m), 'currency', (select currency from public.choirs where id = p_choir),
    'lines', coalesce(jsonb_agg(jsonb_build_object('contribution_type_id', ct.id, 'name', ct.name, 'frequency', ct.frequency, 'amount_minor', ct.amount_expected_minor,
      'periods', p.periods, 'expected_minor', p.periods * ct.amount_expected_minor,
      'paid_minor', coalesce((select sum(public._fin_signed(t)) from public.finance_transactions t
                              where t.choir_id = p_choir and t.membership_id = p_membership and t.contribution_type_id = ct.id
                                and t.transaction_date >= ct.start_on), 0)) order by ct.name), '[]'))
  from ct cross join lateral (select case
      when ct.start_on > current_date then 0
      when ct.frequency = 'monthly' then (extract(year from age(date_trunc('month', current_date), date_trunc('month', ct.start_on))) * 12
                                          + extract(month from age(date_trunc('month', current_date), date_trunc('month', ct.start_on))))::int + 1
      when ct.frequency = 'quarterly' then ((extract(year from current_date) - extract(year from ct.start_on)) * 4
                                            + extract(quarter from current_date) - extract(quarter from ct.start_on))::int + 1
      when ct.frequency = 'annual' then (extract(year from current_date) - extract(year from ct.start_on))::int + 1
      else 1 end as periods) p
  where exists (select 1 from m)
$$;

create function public.finance_statement(p_choir uuid, p_membership uuid default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_mid uuid := coalesce(p_membership, public.my_membership(p_choir));
begin
  if v_mid is null then perform public._invalid('No membership to show.'); end if;
  if v_mid is distinct from public.my_membership(p_choir) and not public.has_choir_perm(p_choir, 'finance.view') then
    perform public._deny();
  end if;
  return public._fin_statement(p_choir, v_mid);
end $$;

create function public.budget_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  b public.budgets;
  ln jsonb;
  v_lines jsonb := '[]';
  v_start date; v_end date;
begin
  if not public.has_choir_perm(p_choir, 'finance.manage_budgets') then perform public._deny(); end if;
  if p_id is not null then
    select * into b from public.budgets where id = p_id and choir_id = p_choir;
    if b.id is null then perform public._invalid('Budget not found.'); end if;
    if b.status <> 'draft' then perform public._invalid('Only a draft budget can be edited.'); end if;
  end if;
  v_start := public._date(p, 'period_start', b.period_start, 'Start', false);
  v_end := public._date(p, 'period_end', b.period_end, 'End', false);
  if v_start is null or v_end is null or v_end < v_start then perform public._invalid('Choose the period (the end on or after the start).'); end if;
  if v_end > v_start + 400 then perform public._invalid('A budget covers at most about a year.'); end if;
  for ln in select * from jsonb_array_elements(coalesce(p -> 'lines', b.lines, '[]')) loop
    if coalesce(ln ->> 'transaction_type', '') not in ('income', 'expense') or not ((ln ->> 'category') = any (public._fin_categories(ln ->> 'transaction_type'))) then
      perform public._invalid('Every line needs income or expense and a category from the list.');
    end if;
    if coalesce((ln ->> 'amount_minor')::bigint, -1) < 0 then perform public._invalid('Budget amounts cannot be negative.'); end if;
    v_lines := v_lines || jsonb_build_object('transaction_type', ln ->> 'transaction_type', 'category', ln ->> 'category', 'amount_minor', (ln ->> 'amount_minor')::bigint,
                                             'note', left(coalesce(ln ->> 'note', ''), 200));
  end loop;
  if p_id is null then
    insert into public.budgets (choir_id, name, period_start, period_end, lines, prepared_by, prepared_by_name)
    values (p_choir, public._txt(p, 'name', '', 100), v_start, v_end, v_lines, v_uid, public._me_name()) returning * into b;
  else
    update public.budgets set name = public._txt(p, 'name', b.name, 100), period_start = v_start, period_end = v_end, lines = v_lines where id = b.id;
  end if;
  if char_length((select name from public.budgets where id = b.id)) < 2 then perform public._invalid('Give the budget a name.'); end if;
  return b.id;
exception when invalid_text_representation then
  perform public._invalid('Please check the amounts entered.');
end $$;

/** approve (finance.approve, never the person who prepared it) | archive (finance.manage_budgets) */
create function public.budget_set_status(p_choir uuid, p_id uuid, p_action text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  b public.budgets;
begin
  select * into b from public.budgets where id = p_id and choir_id = p_choir;
  if b.id is null then perform public._invalid('Budget not found.'); end if;
  if p_action = 'approve' then
    if not public.has_choir_perm(p_choir, 'finance.approve') then perform public._deny(); end if;
    if b.status <> 'draft' then perform public._invalid('Only a draft budget can be approved.'); end if;
    if b.prepared_by = v_uid then perform public._deny('You prepared this budget, so another officer must approve it.'); end if;
    update public.budgets set status = 'approved', approved_by_name = public._me_name(), approved_at = now() where id = b.id;
  elsif p_action = 'archive' then
    if not public.has_choir_perm(p_choir, 'finance.manage_budgets') then perform public._deny(); end if;
    update public.budgets set status = 'archived' where id = b.id;
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._audit('budget.' || p_action, 'finance', (select organisation_id from public.choirs where id = p_choir), p_choir, 'budget', b.id::text, b.name, 'Budget ' || p_action);
end $$;

/** A budget with actual approved amounts per line. */
create function public.budget_report(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  b public.budgets;
begin
  if not (public.choir_perms(p_choir) && array['finance.view', 'finance.manage_budgets']) then perform public._deny(); end if;
  select * into b from public.budgets where id = p_id and choir_id = p_choir;
  if b.id is null then perform public._invalid('Budget not found.'); end if;
  return to_jsonb(b) || jsonb_build_object('lines', coalesce((select jsonb_agg(l || jsonb_build_object('actual_minor',
      abs(coalesce((select sum(public._fin_signed(t)) from public.finance_transactions t where t.choir_id = p_choir and t.transaction_type = l ->> 'transaction_type'
                    and t.category = l ->> 'category' and t.transaction_date between b.period_start and b.period_end), 0)))) from jsonb_array_elements(b.lines) l), '[]'));
end $$;

create function public.patron_support_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  s public.patron_support;
  v_patron uuid; v_type text; v_status text;
begin
  if not public.has_choir_perm(p_choir, 'patrons.view_support_records') then perform public._deny(); end if;
  if p_id is not null then
    select * into s from public.patron_support where id = p_id and choir_id = p_choir;
    if s.id is null then perform public._invalid('Not found.'); end if;
    if s.finance_transaction_id is not null then perform public._invalid('This pledge has been paid through finance and can''t be changed.'); end if;
  end if;
  select pa.id into v_patron from public.patrons pa join public.patron_affiliations af on af.patron_id = pa.id and af.choir_id = p_choir and af.status = 'active'
  where pa.id::text = coalesce(p ->> 'patron_id', s.patron_id::text);
  if v_patron is null then perform public._invalid('Choose a patron of this choir.'); end if;
  v_type := coalesce(nullif(p ->> 'support_type', ''), s.support_type, 'pledge');
  v_status := coalesce(nullif(p ->> 'status', ''), s.status, 'pledged');
  if v_type not in ('pledge', 'donation', 'sponsorship', 'in_kind', 'other') then perform public._invalid('Unknown kind of support.'); end if;
  if v_status not in ('pledged', 'received', 'cancelled') then perform public._invalid('Unknown status.'); end if;
  if p_id is null then
    insert into public.patron_support (choir_id, patron_id, support_type, description, commitment_minor, support_date, status, notes, created_by_name)
    values (p_choir, v_patron, v_type, public._txt(p, 'description', '', 500), coalesce((p ->> 'commitment_minor')::bigint, 0),
            coalesce(public._date(p, 'support_date', null, 'Date', false), current_date), v_status, public._txt(p, 'notes', '', 1000), public._me_name())
    returning * into s;
  else
    update public.patron_support set patron_id = v_patron, support_type = v_type, description = public._txt(p, 'description', s.description, 500),
      commitment_minor = coalesce((p ->> 'commitment_minor')::bigint, s.commitment_minor), status = v_status, notes = public._txt(p, 'notes', s.notes, 1000) where id = s.id;
  end if;
  perform public._audit('patron.support', 'patrons', (select organisation_id from public.choirs where id = p_choir), p_choir, 'patron_support', s.id::text,
    (select display_name from public.patrons where id = v_patron), format('Support recorded (%s)', v_type));
  return s.id;
exception when invalid_text_representation then
  perform public._invalid('Please check the amounts entered.');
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

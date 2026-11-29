-- Fix: editing a returned finance entry with a partial change kept the amount but cleared
-- its account, member, contribution type and patron links. Links now stay unless sent.

/** Create (p_id null) or edit a draft/returned entry the caller recorded. */
create or replace function public.finance_entry_save(p_choir uuid, p_id uuid, p jsonb) returns uuid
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
  v_account := t.account_id; v_member := t.membership_id; v_ctype := t.contribution_type_id; v_patron := t.patron_id; v_support := t.patron_support_id;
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
  if p ? 'account_id' then v_account := null; end if;
  if coalesce(p ->> 'account_id', '') <> '' then
    select id into v_account from public.finance_accounts where id::text = p ->> 'account_id' and choir_id = p_choir and status = 'active';
    if v_account is null then perform public._invalid('Choose an open account of this choir.'); end if;
  end if;
  if p ? 'membership_id' then v_member := null; end if;
  if coalesce(p ->> 'membership_id', '') <> '' then
    select id into v_member from public.memberships where id::text = p ->> 'membership_id' and choir_id = p_choir;
    if v_member is null then perform public._invalid('Choose a member of this choir.'); end if;
  end if;
  if p ? 'contribution_type_id' then v_ctype := null; end if;
  if coalesce(p ->> 'contribution_type_id', '') <> '' then
    select id into v_ctype from public.contribution_types where id::text = p ->> 'contribution_type_id' and choir_id = p_choir;
    if v_ctype is null then perform public._invalid('Choose a contribution type of this choir.'); end if;
  end if;
  if p ? 'patron_id' then v_patron := null; end if;
  if coalesce(p ->> 'patron_id', '') <> '' then
    select pa.id into v_patron from public.patrons pa join public.patron_affiliations af on af.patron_id = pa.id and af.choir_id = p_choir and af.status = 'active'
    where pa.id::text = p ->> 'patron_id';
    if v_patron is null then perform public._invalid('Choose a patron of this choir.'); end if;
  end if;
  if p ? 'patron_support_id' then v_support := null; end if;
  if coalesce(p ->> 'patron_support_id', '') <> '' then
    select id into v_support from public.patron_support where id::text = p ->> 'patron_support_id' and choir_id = p_choir and patron_id = v_patron and status = 'pledged';
    if v_support is null then perform public._invalid('Choose an open pledge of that patron.'); end if;
  end if;
  if v_ctype is not null and v_type <> 'income' then perform public._invalid('A contribution is income.'); end if;
  if v_support is not null and v_patron is null then perform public._invalid('Choose the patron of that pledge.'); end if;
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

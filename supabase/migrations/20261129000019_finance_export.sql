-- Finance export (finance.export): approved and pending entries in a date range, every export
-- recorded. A refusal returns {denied:true} so its audit row survives.

create function public.finance_export(p_choir uuid, p_from date default null, p_to date default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid := (select organisation_id from public.choirs where id = p_choir);
  v_rows jsonb;
begin
  if not public.has_choir_perm(p_choir, 'finance.export') then
    perform public._audit('finance.export', 'finance', v_org, p_choir, 'finance_transaction', '', '', 'Finance export refused: no permission', '', '{}', 'denied');
    return jsonb_build_object('denied', true);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('number', t.number, 'date', t.transaction_date,
      'type', t.transaction_type || case when t.entry = 'reversal' then ' reversal' else '' end, 'category', t.category,
      'amount', round(t.amount_minor / 100.0, 2), 'currency', t.currency, 'account', coalesce(a.name, ''), 'method', t.payment_method, 'reference', t.reference,
      'payer', t.payer_name, 'member', coalesce(m.full_name, ''), 'description', t.description,
      'status', case when t.reversed then 'reversed' else t.status end, 'recorded_by', t.created_by_name, 'approved_by', t.approved_by_name)
      order by t.transaction_date, t.number), '[]')
  into v_rows
  from public.finance_transactions t
  left join public.finance_accounts a on a.id = t.account_id
  left join public.memberships m on m.id = t.membership_id
  where t.choir_id = p_choir and t.number <> ''
    and (p_from is null or t.transaction_date >= p_from) and (p_to is null or t.transaction_date <= p_to);
  perform public._audit('finance.export', 'finance', v_org, p_choir, 'finance_transaction', '', '',
    format('%s finance entries exported%s', jsonb_array_length(v_rows), coalesce(format(' (%s to %s)', p_from, p_to), '')));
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

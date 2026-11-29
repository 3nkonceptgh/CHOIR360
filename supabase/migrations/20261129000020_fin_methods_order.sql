-- Saving the approval rules sorted the payment methods alphabetically; keep the order typed.
-- Puts the pilot choir's untouched default list back in its original order.

create or replace function public.finance_settings_save(p_choir uuid, p_threshold_minor bigint, p_methods text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_methods text[];
begin
  if not public.has_choir_perm(p_choir, 'choirs.manage') then perform public._deny(); end if;
  if p_threshold_minor is null or p_threshold_minor < 0 then perform public._invalid('The approval limit cannot be negative.'); end if;
  -- Keep the order typed; drop blanks and repeats (first one wins).
  select coalesce(array_agg(x.m order by x.ord), '{}') into v_methods from (
    select distinct on (lower(left(btrim(u.m), 40))) left(btrim(u.m), 40) as m, u.ord
    from unnest(coalesce(p_methods, '{}')) with ordinality as u(m, ord)
    where btrim(u.m) <> '' order by lower(left(btrim(u.m), 40)), u.ord) x;
  if cardinality(v_methods) = 0 then perform public._invalid('Keep at least one payment method.'); end if;
  update public.choirs set fin_threshold_minor = p_threshold_minor, fin_methods = v_methods where id = p_choir;
  perform public._audit('finance.settings', 'finance', (select organisation_id from public.choirs where id = p_choir), p_choir, 'choir', p_choir::text, '',
    format('Approval limit %s; methods: %s', p_threshold_minor, array_to_string(v_methods, ', ')));
end $$;

update public.choirs set fin_methods = array['Cash', 'Bank transfer', 'Mobile Money', 'Cheque']
where fin_methods = array['Bank transfer', 'Cash', 'Cheque', 'Mobile Money'];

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

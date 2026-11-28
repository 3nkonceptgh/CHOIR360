-- Standard function access, re-applied after each phase (every migration that adds functions
-- ends by running this same block):
--   * nobody (PUBLIC, visitors) can run any function by default;
--   * signed-in users can run the actions and access helpers (names not starting with "_");
--     each action checks permissions itself;
--   * internal building blocks (names starting with "_") are callable only by other functions;
--   * visitors can run only what the public-settings policy evaluates.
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

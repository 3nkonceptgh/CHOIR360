-- Fix: the storage read policy queried file_open_grants directly, which signed-in users may
-- not read (policies run with the caller's rights). The check now runs inside a function
-- that may read it; the table itself stays closed.
create function public.may_read_file(p_bucket text, p_path text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.file_open_grants g
                 where g.user_id = auth.uid() and g.bucket = p_bucket and g.path = p_path and g.expires_at > now())
$$;

drop policy song_files_read on storage.objects;
create policy song_files_read on storage.objects for select to authenticated
  using (bucket_id = 'song-files' and public.may_read_file(bucket_id, name));

-- Standard function access (see 20261129000004_function_grants.sql)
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

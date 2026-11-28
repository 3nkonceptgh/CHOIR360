-- Fix: composite fields of a record (r.s.x) must be read as (r.s).x in PL/pgSQL.

create or replace function public.song_grantee_options(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.approve');
  if (r.s).owner_scope = 'platform' then
    return jsonb_build_object(
      'organisations', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.organisations where status = 'active'), '[]'),
      'choirs', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name || ' (' || o.name || ')') order by o.name, c.name)
                          from public.choirs c join public.organisations o on o.id = c.organisation_id where c.status = 'active'), '[]'));
  end if;
  return jsonb_build_object('organisations', '[]'::jsonb,
    'choirs', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.choirs
                        where organisation_id = (r.s).owner_organisation_id and status = 'active' and id is distinct from (r.s).owner_choir_id), '[]'));
end $$;

create or replace function public.song_grant(p_choir uuid, p_id uuid, p_type text, p_grantee uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v_name text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.approve');
  if (r.s).visibility <> 'restricted' then perform public._invalid('Set the song''s sharing to Restricted first.'); end if;
  if p_type = 'organisation' then
    if (r.s).owner_scope <> 'platform' then perform public._invalid('Choose a choir of the song''s own organisation.'); end if;
    select name into v_name from public.organisations where id = p_grantee;
  elsif p_type = 'choir' then
    select name into v_name from public.choirs where id = p_grantee and ((r.s).owner_scope = 'platform' or organisation_id = (r.s).owner_organisation_id);
  end if;
  if v_name is null then perform public._invalid('Choose a choir of the song''s own organisation.'); end if;
  if exists (select 1 from public.song_grants where song_id = (r.s).id and grantee_type = p_type and grantee_id = p_grantee and status = 'active') then
    perform public._invalid('This song is already shared with them.');
  end if;
  insert into public.song_grants (song_id, grantee_type, grantee_id, grantee_name, granted_by_name) values ((r.s).id, p_type, p_grantee, v_name, public._me_name());
  perform public._song_change((r.s).id, 'grant', 'Shared with ' || v_name, (r.s).revision);
  perform public._song_audit(r.s, p_choir, 'song.grant', 'Shared with ' || v_name);
end $$;

create or replace function public.song_revoke_grant(p_choir uuid, p_id uuid, p_grant uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  g public.song_grants;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.approve');
  select * into g from public.song_grants where id = p_grant and song_id = (r.s).id and status = 'active';
  if g.id is null then perform public._invalid('Not found.'); end if;
  update public.song_grants set status = 'revoked' where id = g.id;
  perform public._song_change((r.s).id, 'grant_revoked', 'No longer shared with ' || g.grantee_name, (r.s).revision);
  perform public._song_audit(r.s, p_choir, 'song.revoke_grant', 'No longer shared with ' || g.grantee_name);
end $$;

create or replace function public.song_version_save(p_choir uuid, p_id uuid, p_version uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v public.song_versions;
  v_label text; v_status text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.edit');
  if (r.s).status = 'archived' then perform public._invalid('This song is archived.'); end if;
  if p_version is not null then
    select * into v from public.song_versions where id = p_version and song_id = (r.s).id;
    if v.id is null then perform public._invalid('Choose one of this song''s versions.'); end if;
  end if;
  v_label := public._txt(p, 'version_label', coalesce(v.version_label, ''), 80);
  v_status := public._txt(p, 'status', coalesce(v.status, 'active'), 20);
  if v_label = '' then perform public._invalid('Give the version a label, e.g. "SATB, 2024 edition".'); end if;
  if v_status not in ('active', 'superseded', 'archived') then perform public._invalid('Unknown status.'); end if;
  if p_version is not null and v_status <> 'active' and not exists (select 1 from public.song_versions where song_id = (r.s).id and id <> v.id and status = 'active') then
    perform public._invalid('A song needs at least one active version.');
  end if;
  if p_version is null then
    insert into public.song_versions (song_id, version_number, version_label, language, arrangement, version_notes, created_by_name)
    values ((r.s).id, (select coalesce(max(version_number), 0) + 1 from public.song_versions where song_id = (r.s).id), v_label,
            public._txt(p, 'language', '', 40), public._txt(p, 'arrangement', '', 60), public._txt(p, 'version_notes', '', 1000), public._me_name())
    returning * into v;
    perform public._song_change((r.s).id, 'version_added', 'Version added: ' || v_label, (r.s).revision);
  else
    update public.song_versions set version_label = v_label, status = v_status, language = public._txt(p, 'language', v.language, 40),
      arrangement = public._txt(p, 'arrangement', v.arrangement, 60), version_notes = public._txt(p, 'version_notes', v.version_notes, 1000)
    where id = v.id;
    perform public._song_change((r.s).id, 'version_updated', 'Version updated: ' || v_label, (r.s).revision);
  end if;
  if (r.s).status = 'published' then update public.songs set material_changed_at = now() where id = (r.s).id; end if;
  perform public._song_audit(r.s, p_choir, 'song.version', 'Version saved: ' || v_label);
  return v.id;
end $$;

create or replace function public.song_asset_add(p_choir uuid, p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v public.song_versions;
  v_type text := coalesce(p ->> 'asset_type', '');
  v_path text := coalesce(p ->> 'storage_path', '');
  v_url text := btrim(coalesce(p ->> 'external_url', ''));
  v_title text := public._txt(p, 'title', '', 120);
  v_access text := case when p ->> 'access_scope' = 'restricted' then 'restricted' else 'standard' end;
  o record;
  v_id uuid;
  v_twin text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.upload_asset');
  if (r.s).status = 'archived' then perform public._invalid('This song is archived.'); end if;
  select * into v from public.song_versions where id::text = coalesce(p ->> 'song_version_id', '') and song_id = (r.s).id and status <> 'archived';
  if v.id is null then perform public._invalid('Choose one of this song''s versions.'); end if;
  if v_type not in ('score', 'audio', 'document', 'video_link') then perform public._invalid('Choose the kind of file.'); end if;
  if v_type = 'video_link' then
    if v_url !~ '^https://[^[:space:]]+' or char_length(v_url) > 500 then perform public._invalid('Enter a full https:// link.'); end if;
    if v_title = '' then perform public._invalid('Give the link a title.'); end if;
    v_path := '';
  else
    if split_part(v_path, '/', 1) <> 'songs' or split_part(v_path, '/', 2) <> (r.s).id::text then perform public._invalid('The file was not uploaded for this song.'); end if;
    select so.name, so.metadata into o from storage.objects so where so.bucket_id = 'song-files' and so.name = v_path;
    if o.name is null then perform public._invalid('The upload did not finish. Try again.'); end if;
    if coalesce(p ->> 'checksum', '') <> '' then
      select coalesce(nullif(title, ''), file_name) into v_twin from public.song_assets
      where song_version_id = v.id and checksum = p ->> 'checksum' and status = 'active' limit 1;
      if v_twin is not null then perform public._invalid(format('This exact file is already attached to this version as "%s".', v_twin)); end if;
    end if;
    v_url := '';
  end if;
  insert into public.song_assets (song_id, song_version_id, asset_type, title, voice_part, file_name, storage_path, external_url, mime_type, size_bytes,
    checksum, access_scope, copyright_note, uploaded_by_name)
  values ((r.s).id, v.id, v_type, v_title, public._txt(p, 'voice_part', '', 40), left(coalesce(p ->> 'file_name', ''), 255), v_path, v_url,
    coalesce(o.metadata ->> 'mimetype', ''), coalesce((o.metadata ->> 'size')::bigint, 0), left(coalesce(p ->> 'checksum', ''), 80), v_access,
    public._txt(p, 'copyright_note', '', 300), public._me_name())
  returning id into v_id;
  if (r.s).status = 'published' then update public.songs set material_changed_at = now() where id = (r.s).id; end if;
  perform public._song_change((r.s).id, 'file_added', format('%s added to "%s": %s%s', case when v_type = 'video_link' then 'Link' else 'File' end,
    v.version_label, coalesce(nullif(v_title, ''), p ->> 'file_name', ''), case when v_access = 'restricted' then ' (restricted)' else '' end), (r.s).revision);
  perform public._song_audit(r.s, p_choir, 'song.add_file', format('%s (%s%s)', coalesce(nullif(v_title, ''), p ->> 'file_name', ''), v_type,
    case when v_access = 'restricted' then ', restricted' else '' end));
  return v_id;
end $$;

create or replace function public.song_asset_update(p_choir uuid, p_id uuid, p_asset uuid, p jsonb, p_remove boolean default false) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  x public.song_assets;
  v_access text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.upload_asset');
  select * into x from public.song_assets where id = p_asset and song_id = (r.s).id and status = 'active';
  if x.id is null then perform public._invalid('File not found.'); end if;
  if p_remove then
    update public.song_assets set status = 'removed', removed_reason = public._txt(p, 'reason', '', 300) where id = x.id;
    perform public._song_change((r.s).id, 'file_removed', 'Removed: ' || coalesce(nullif(x.title, ''), x.file_name), (r.s).revision);
    perform public._song_audit(r.s, p_choir, 'song.remove_file', coalesce(nullif(x.title, ''), x.file_name), public._txt(p, 'reason', '', 300));
    return;
  end if;
  v_access := case when coalesce(p ->> 'access_scope', x.access_scope) = 'restricted' then 'restricted' else 'standard' end;
  update public.song_assets set title = public._txt(p, 'title', x.title, 120), voice_part = public._txt(p, 'voice_part', x.voice_part, 40),
    copyright_note = public._txt(p, 'copyright_note', x.copyright_note, 300), access_scope = v_access where id = x.id;
  if v_access <> x.access_scope then
    perform public._song_change((r.s).id, 'file_access', format('%s is now %s', coalesce(nullif(x.title, ''), x.file_name), v_access), (r.s).revision);
    perform public._song_audit(r.s, p_choir, 'song.file_access', format('%s: %s -> %s', coalesce(nullif(x.title, ''), x.file_name), x.access_scope, v_access));
  end if;
end $$;

create or replace function public.song_asset_open(p_choir uuid, p_id uuid, p_asset uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  x public.song_assets;
  v_ok boolean;
begin
  select * into r from public._song_reach(p_choir, p_id);
  select * into x from public.song_assets where id = p_asset and song_id = (r.s).id and (status = 'active' or r.editorial);
  if x.id is null then perform public._invalid('File not found.'); end if;
  if x.asset_type = 'video_link' then return jsonb_build_object('url', x.external_url); end if;
  if x.access_scope = 'restricted' then
    v_ok := 'songs.download_restricted' = any (r.own) or (p_choir is not null and public.has_choir_perm(p_choir, 'songs.download_restricted'));
    perform public._song_audit(r.s, p_choir, 'song.open_restricted_file', coalesce(nullif(x.title, ''), x.file_name), '', case when v_ok then 'success' else 'denied' end);
    if not v_ok then return jsonb_build_object('denied', true); end if;
  end if;
  delete from public.file_open_grants where expires_at < now() - interval '1 hour';
  insert into public.file_open_grants (user_id, bucket, path, expires_at) values (v_uid, 'song-files', x.storage_path, now() + interval '2 minutes');
  return jsonb_build_object('bucket', 'song-files', 'path', x.storage_path, 'file_name', x.file_name, 'mime_type', x.mime_type);
end $$;

create or replace function public.song_follow(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into r from public._song_reach(p_choir, p_id);
  if r.link_id is not null then perform public._invalid('This song is already in your choir''s library.'); end if;
  if (r.s).status <> 'published' or not r.shared then perform public._invalid('Only a published song that is shared with your choir can be added to its library.'); end if;
  insert into public.choir_song_links (choir_id, song_id, followed_by_name, preferred_version_id)
  values (p_choir, (r.s).id, public._me_name(), (select id from public.song_versions where song_id = (r.s).id and status = 'active' order by version_number limit 1));
  perform public._audit('song.follow', 'songs', (select organisation_id from public.choirs where id = p_choir), p_choir, 'song', (r.s).id::text, (r.s).title, 'Added to the choir''s library');
end $$;

create or replace function public.song_local_save(p_choir uuid, p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  l public.choir_song_links;
  v_status text; v_pref uuid; v_tags text[];
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into r from public._song_reach(p_choir, p_id);
  select * into l from public.choir_song_links where id = r.link_id;
  if l.id is null then perform public._invalid('Add the song to your choir''s library first.'); end if;
  v_status := public._txt(p, 'local_status', l.local_status, 20);
  if v_status not in ('proposed', 'learning', 'repertoire', 'retired') then perform public._invalid('Unknown status.'); end if;
  v_pref := l.preferred_version_id;
  if p ? 'preferred_version_id' then
    if coalesce(p ->> 'preferred_version_id', '') = '' then v_pref := null;
    else
      select id into v_pref from public.song_versions where id::text = p ->> 'preferred_version_id' and song_id = (r.s).id and status <> 'archived';
      if v_pref is null then perform public._invalid('Choose one of this song''s versions.'); end if;
    end if;
  end if;
  if p ? 'local_tags' then
    select coalesce(array_agg(distinct left(btrim(t), 40)) filter (where btrim(t) <> ''), '{}') into v_tags from jsonb_array_elements_text(coalesce(p -> 'local_tags', '[]')) t;
  else
    v_tags := l.local_tags;
  end if;
  update public.choir_song_links set local_status = v_status, preferred_version_id = v_pref, local_tags = v_tags,
    local_category = public._txt(p, 'local_category', l.local_category, 60), local_notes = public._txt(p, 'local_notes', l.local_notes, 3000)
  where id = l.id;
  if v_status <> l.local_status then
    perform public._audit('song.local_status', 'songs', (select organisation_id from public.choirs where id = p_choir), p_choir, 'song', (r.s).id::text, (r.s).title,
      format('Choir status %s -> %s', l.local_status, v_status));
  end if;
end $$;

create or replace function public.song_propose(p_choir uuid, p_id uuid, p_message text, p_changes jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v_changes jsonb;
  v_id uuid;
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into r from public._song_reach(p_choir, p_id);
  if r.editorial then perform public._invalid('Your choir owns this song: edit it directly.'); end if;
  if (r.s).status <> 'published' then perform public._invalid('This song is not open to corrections.'); end if;
  -- Only real changes to correctable fields are kept.
  select coalesce(jsonb_object_agg(k, v), '{}') into v_changes from jsonb_each(coalesce(p_changes, '{}')) e(k, v)
  where k in ('title', 'alternate_title', 'composer', 'arranger', 'lyricist', 'language', 'key_signature', 'tempo', 'meter', 'lyrics')
    and v is distinct from to_jsonb(r.s) -> k;
  if v_changes = '{}'::jsonb and btrim(coalesce(p_message, '')) = '' then perform public._invalid('Say what should be corrected.'); end if;
  perform public._song_fields(v_changes, r.s); -- the proposal must be valid as a song
  insert into public.song_corrections (song_id, choir_id, choir_name, proposed_by_name, message, changes)
  values ((r.s).id, p_choir, (select name from public.choirs where id = p_choir), public._me_name(), left(btrim(coalesce(p_message, '')), 2000), v_changes)
  returning id into v_id;
  perform public._song_audit(r.s, p_choir, 'song.propose_correction', 'Correction proposed');
  return v_id;
end $$;

create or replace function public.song_correction_decide(p_choir uuid, p_id uuid, p_correction uuid, p_decision text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  c public.song_corrections;
  n public.songs;
  v_changes jsonb;
  v_note text := left(btrim(coalesce(p_note, '')), 1000);
begin
  select * into r from public._song_reach(p_choir, p_id);
  select * into c from public.song_corrections where id = p_correction and song_id = (r.s).id;
  if c.id is null then perform public._invalid('Proposal not found.'); end if;
  if c.status <> 'open' then perform public._invalid('This proposal has already been decided.'); end if;
  if p_decision = 'withdraw' then
    if p_choir is null or c.choir_id <> p_choir or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
    update public.song_corrections set status = 'withdrawn', decided_by_name = public._me_name(), decided_at = now() where id = c.id;
    return jsonb_build_object('status', 'withdrawn');
  end if;
  perform public._song_need(r.own, 'songs.approve');
  if p_decision = 'decline' then
    if v_note = '' then perform public._invalid('Tell the choir why.'); end if;
    update public.song_corrections set status = 'declined', decision_note = v_note, decided_by_name = public._me_name(), decided_at = now() where id = c.id;
    perform public._song_audit(r.s, p_choir, 'song.decline_correction', 'Proposal from ' || c.choir_name || ' declined', v_note);
    return jsonb_build_object('status', 'declined');
  end if;
  if p_decision <> 'accept' then perform public._invalid('Choose a decision.'); end if;
  if (r.s).status = 'archived' then perform public._invalid('This song is archived.'); end if;
  n := public._song_fields(c.changes, r.s);
  v_changes := public._song_diff(r.s, n);
  -- The canonical record moves on; every choir's own notes and preferred version stay as they were.
  update public.songs set title = n.title, title_key = n.title_key, alternate_title = n.alternate_title, composer = n.composer, arranger = n.arranger,
    lyricist = n.lyricist, language = n.language, key_signature = n.key_signature, tempo = n.tempo, meter = n.meter, lyrics = n.lyrics,
    revision = (r.s).revision + 1, updated_by = v_uid, material_changed_at = now()
  where id = (r.s).id;
  update public.song_corrections set status = 'accepted', decision_note = v_note, decided_by_name = public._me_name(), decided_at = now() where id = c.id;
  perform public._song_change((r.s).id, 'correction', 'Correction from ' || c.choir_name || ' accepted: ' ||
    coalesce((select string_agg(replace(k, '_', ' '), ', ') from jsonb_object_keys(v_changes) k), 'no field changed'), (r.s).revision + 1, v_changes);
  perform public._song_audit(r.s, p_choir, 'song.accept_correction', 'Correction from ' || c.choir_name || ' accepted');
  return jsonb_build_object('status', 'accepted', 'revision', (r.s).revision + 1);
end $$;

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

-- Fix: nested record fields (r.a.x) are not readable in PL/pgSQL; _song_reach now returns flat columns.
drop function public._song_reach(uuid, uuid);
/** Loads a song the caller may see from there, or stops ("not found" either way). */
create function public._song_reach(p_choir uuid, p_song uuid,
  out s public.songs, out see boolean, out editorial boolean, out own text[], out shared boolean, out link_id uuid)
language plpgsql stable security definer set search_path = '' as $$
begin
  select * into s from public.songs where id = p_song;
  if s.id is null then raise exception 'Song not found.' using errcode = '22023'; end if;
  select a.see, a.editorial, a.own, a.shared, a.link_id into see, editorial, own, shared, link_id from public._song_access(s, p_choir) a;
  if not see then raise exception 'Song not found.' using errcode = '22023'; end if;
end $$;

create or replace function public.song_get(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  s public.songs;
  v_choir_perms text[] := case when p_choir is null then '{}'::text[] else public.choir_perms(p_choir) end;
  v_restricted_ok boolean;
begin
  select * into r from public._song_reach(p_choir, p_id);
  s := r.s;
  v_restricted_ok := 'songs.download_restricted' = any (r.own) or 'songs.download_restricted' = any (v_choir_perms);
  return jsonb_build_object(
    'song', to_jsonb(s) - 'created_by' - 'updated_by' - 'submitted_by' - 'reviewed_by' || jsonb_build_object('owner_label', public._song_owner_label(s)),
    'versions', coalesce((select jsonb_agg(to_jsonb(v) order by v.version_number) from public.song_versions v where v.song_id = s.id and (v.status <> 'archived' or r.editorial)), '[]'),
    'assets', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'song_version_id', x.song_version_id, 'asset_type', x.asset_type, 'title', x.title,
        'voice_part', x.voice_part, 'file_name', x.file_name, 'mime_type', x.mime_type, 'size_bytes', x.size_bytes, 'access_scope', x.access_scope,
        'copyright_note', x.copyright_note, 'status', x.status, 'removed_reason', x.removed_reason, 'uploaded_by_name', x.uploaded_by_name, 'created_at', x.created_at,
        'is_link', x.asset_type = 'video_link', 'can_open', x.access_scope = 'standard' or v_restricted_ok) order by x.created_at)
      from public.song_assets x where x.song_id = s.id and (x.status = 'active' or r.editorial)), '[]'),
    'link', (select to_jsonb(l) from public.choir_song_links l where l.id = r.link_id),
    'grants', case when r.editorial then coalesce((select jsonb_agg(to_jsonb(g) order by g.grantee_name) from public.song_grants g where g.song_id = s.id and g.status = 'active'), '[]') else '[]'::jsonb end,
    'corrections', coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.song_corrections c
        where c.song_id = s.id and (r.editorial or c.choir_id = p_choir)), '[]'),
    'changes', coalesce((select jsonb_agg(to_jsonb(h) order by h.id desc) from (select * from public.song_changes h where h.song_id = s.id order by id desc limit 50) h), '[]'),
    'can', jsonb_build_object(
      'edit', 'songs.edit' = any (r.own) and s.status <> 'archived',
      'approve', 'songs.approve' = any (r.own),
      'archive', 'songs.archive' = any (r.own),
      'upload', 'songs.upload_asset' = any (r.own) and s.status <> 'archived',
      'manage_local', p_choir is not null and 'songs.manage_local' = any (v_choir_perms),
      'follow', p_choir is not null and 'songs.manage_local' = any (v_choir_perms) and r.link_id is null and s.status = 'published' and r.shared,
      'propose', p_choir is not null and 'songs.manage_local' = any (v_choir_perms) and not r.editorial and s.status = 'published',
      'open_restricted', v_restricted_ok),
    'two_person_review', coalesce((select value from public.settings where key = 'song_two_person_review'), 'no') = 'yes');
end $$;

create or replace function public.song_save(p_choir uuid, p_id uuid, p jsonb, p_owner text default null, p_confirm_duplicate boolean default false) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  s public.songs;
  n public.songs;
  v_vis text;
  v_changes jsonb;
  v_material boolean;
  v_dups jsonb;
  v_org uuid;
  v_create_perms text[];
begin
  if p_id is not null then
    select * into r from public._song_reach(p_choir, p_id);
    s := r.s;
    perform public._song_need(r.own, 'songs.edit');
    if s.status = 'archived' then perform public._invalid('This song is archived. Restore it before editing.'); end if;
    n := public._song_fields(p, s);
    v_vis := coalesce(nullif(p ->> 'visibility', ''), s.visibility);
    if not (v_vis = any (case s.owner_scope when 'platform' then array['platform', 'restricted'] when 'organisation' then array['organisation', 'restricted']
                                                else array['choir', 'organisation', 'restricted'] end)) then
      perform public._invalid('Choose who the song is shared with.');
    end if;
    n.visibility := v_vis;
    -- Widening or narrowing a live song is a publishing decision.
    if v_vis <> s.visibility and s.status = 'published' then perform public._song_need(r.own, 'songs.approve'); end if;
    if s.status = 'published' then perform public._song_sharing_rule(v_vis, n.copyright_status); end if;
    v_changes := public._song_diff(s, n);
    if v_changes = '{}'::jsonb then return jsonb_build_object('saved', true, 'id', s.id, 'changed', false); end if;
    v_material := v_changes ?| array['title', 'alternate_title', 'composer', 'arranger', 'lyricist', 'language', 'key_signature', 'tempo', 'meter', 'arrangement', 'lyrics'];
    update public.songs set title = n.title, title_key = n.title_key, alternate_title = n.alternate_title, composer = n.composer, arranger = n.arranger,
      lyricist = n.lyricist, language = n.language, category = n.category, season = n.season, occasion = n.occasion, key_signature = n.key_signature,
      tempo = n.tempo, meter = n.meter, arrangement = n.arrangement, lyrics = n.lyrics, tags = n.tags, copyright_status = n.copyright_status,
      licence_reference = n.licence_reference, source = n.source, visibility = v_vis, revision = s.revision + 1, updated_by = v_uid,
      material_changed_at = case when v_material and s.status = 'published' then now() else s.material_changed_at end
    where id = s.id;
    perform public._song_change(s.id, case when v_changes ? 'visibility' then 'sharing' else 'edit' end,
      'Changed: ' || (select string_agg(replace(k, '_', ' '), ', ') from jsonb_object_keys(v_changes) k), s.revision + 1, v_changes);
    perform public._song_audit(s, p_choir, case when v_changes ? 'visibility' then 'song.sharing' else 'song.update' end,
      'Changed: ' || (select string_agg(replace(k, '_', ' '), ', ') from jsonb_object_keys(v_changes) k));
    return jsonb_build_object('saved', true, 'id', s.id, 'changed', true, 'revision', s.revision + 1);
  end if;

  -- Create. The shared CHOIR360 catalogue is looked after from the platform, never from inside a choir.
  if p_choir is null then
    if coalesce(p_owner, 'platform') <> 'platform' then perform public._invalid('Choose who owns the song.'); end if;
    s.owner_scope := 'platform';
    v_create_perms := public.platform_perms();
  else
    if not public.can_see_choir(p_choir) then perform public._deny('You do not have access to this choir.'); end if;
    select organisation_id into v_org from public.choirs where id = p_choir;
    s.owner_scope := coalesce(p_owner, 'choir');
    if s.owner_scope = 'choir' then
      s.owner_organisation_id := v_org; s.owner_choir_id := p_choir; v_create_perms := public.choir_perms(p_choir);
    elsif s.owner_scope = 'organisation' then
      s.owner_organisation_id := v_org; v_create_perms := public.org_perms(v_org);
    else
      perform public._invalid('Choose who owns the song.');
    end if;
  end if;
  if not ('songs.create' = any (v_create_perms)) then perform public._deny(); end if;
  n := public._song_fields(p, s);
  v_vis := coalesce(nullif(p ->> 'visibility', ''), case s.owner_scope when 'platform' then 'platform' when 'organisation' then 'organisation' else 'choir' end);
  if not (v_vis = any (case s.owner_scope when 'platform' then array['platform', 'restricted'] when 'organisation' then array['organisation', 'restricted']
                                              else array['choir', 'organisation', 'restricted'] end)) then
    perform public._invalid('Choose who the song is shared with.');
  end if;

  -- Likely duplicates among songs the caller can already see: same title, and the same composer when both name one.
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'composer', x.composer, 'owner_label', public._song_owner_label(x), 'status', x.status)), '[]')
  into v_dups
  from public.songs x cross join lateral public._song_access(x, p_choir) acc
  where x.status <> 'archived' and x.title_key = n.title_key and acc.see
    and (n.composer = '' or x.composer = '' or public._name_key(x.composer) = public._name_key(n.composer));
  if jsonb_array_length(v_dups) > 0 and not p_confirm_duplicate then
    return jsonb_build_object('saved', false, 'duplicates', v_dups);
  end if;

  insert into public.songs (owner_scope, owner_organisation_id, owner_choir_id, visibility, status, title, title_key, alternate_title, composer, arranger,
    lyricist, language, category, season, occasion, key_signature, tempo, meter, arrangement, lyrics, tags, copyright_status, licence_reference, source,
    created_by, created_by_name, updated_by)
  values (s.owner_scope, s.owner_organisation_id, s.owner_choir_id, v_vis, 'draft', n.title, n.title_key, n.alternate_title, n.composer, n.arranger,
    n.lyricist, n.language, n.category, n.season, n.occasion, n.key_signature, n.tempo, n.meter, n.arrangement, n.lyrics, n.tags, n.copyright_status,
    n.licence_reference, n.source, v_uid, public._me_name(), v_uid)
  returning * into s;
  insert into public.song_versions (song_id, version_number, version_label, language, arrangement, created_by_name)
  values (s.id, 1, 'Original', s.language, s.arrangement, public._me_name());
  perform public._song_change(s.id, 'created', 'Created as a draft' || case when jsonb_array_length(v_dups) > 0 then ' after a possible-duplicate warning' else '' end, 1);
  perform public._song_audit(s, p_choir, 'song.create', format('Draft song created (%s catalogue)', s.owner_scope));
  return jsonb_build_object('saved', true, 'id', s.id);
end $$;

create or replace function public.song_set_status(p_choir uuid, p_id uuid, p_action text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  s public.songs;
  v_note text := left(btrim(coalesce(p_note, '')), 1000);
  v_status text;
  v_summary text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  s := r.s;
  if p_action = 'submit' then
    perform public._song_need(r.own, 'songs.edit');
    if s.status <> 'draft' then perform public._invalid('Only a draft can be sent for review.'); end if;
    update public.songs set status = 'under_review', submitted_by = v_uid, review_note = '' where id = s.id;
    v_status := 'under_review'; v_summary := 'Sent for review';
  elsif p_action = 'publish' then
    perform public._song_need(r.own, 'songs.approve');
    if s.status not in ('draft', 'under_review') then perform public._invalid('This song is not waiting to be published.'); end if;
    if coalesce((select value from public.settings where key = 'song_two_person_review'), 'no') = 'yes'
       and v_uid in (coalesce(s.created_by, '00000000-0000-0000-0000-000000000000'), coalesce(s.submitted_by, '00000000-0000-0000-0000-000000000000'),
                     coalesce(s.updated_by, '00000000-0000-0000-0000-000000000000')) then
      perform public._deny('A second person must review this song: you wrote or last edited it.');
    end if;
    perform public._song_sharing_rule(s.visibility, s.copyright_status);
    update public.songs set status = 'published', published_at = now(), reviewed_by = v_uid, reviewed_by_name = public._me_name(), review_note = v_note where id = s.id;
    v_status := 'published';
    v_summary := 'Published, shared with ' || case s.visibility when 'platform' then 'all choirs' when 'organisation' then 'all choirs in the organisation'
                                                     when 'choir' then 'the owning choir only' else 'only those named' end;
  elsif p_action = 'return' then
    perform public._song_need(r.own, 'songs.approve');
    if s.status <> 'under_review' then perform public._invalid('This song is not under review.'); end if;
    if v_note = '' then perform public._invalid('Say what needs to change.'); end if;
    update public.songs set status = 'draft', review_note = v_note, reviewed_by = v_uid, reviewed_by_name = public._me_name() where id = s.id;
    v_status := 'draft'; v_summary := 'Returned to draft';
  elsif p_action = 'archive' then
    perform public._song_need(r.own, 'songs.archive');
    if s.status = 'archived' then perform public._invalid('This song is already archived.'); end if;
    if v_note = '' then perform public._invalid('Give a reason for archiving.'); end if;
    update public.songs set status = 'archived', archived_reason = v_note where id = s.id;
    v_status := 'archived'; v_summary := 'Archived';
  elsif p_action = 'restore' then
    perform public._song_need(r.own, 'songs.archive');
    if s.status <> 'archived' then perform public._invalid('This song is not archived.'); end if;
    v_status := case when s.published_at is not null then 'published' else 'draft' end;
    update public.songs set status = v_status, archived_reason = '' where id = s.id;
    v_summary := 'Restored';
  else
    perform public._invalid('Unknown action.');
  end if;
  perform public._song_change(s.id, p_action, v_summary || case when v_note <> '' then '. ' || v_note else '' end, s.revision);
  perform public._song_audit(s, p_choir, 'song.' || p_action, v_summary, v_note);
  return jsonb_build_object('status', v_status);
end $$;

create or replace function public.song_grantee_options(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.own, 'songs.approve');
  if r.s.owner_scope = 'platform' then
    return jsonb_build_object(
      'organisations', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.organisations where status = 'active'), '[]'),
      'choirs', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name || ' (' || o.name || ')') order by o.name, c.name)
                          from public.choirs c join public.organisations o on o.id = c.organisation_id where c.status = 'active'), '[]'));
  end if;
  return jsonb_build_object('organisations', '[]'::jsonb,
    'choirs', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.choirs
                        where organisation_id = r.s.owner_organisation_id and status = 'active' and id is distinct from r.s.owner_choir_id), '[]'));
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
  if r.s.visibility <> 'restricted' then perform public._invalid('Set the song''s sharing to Restricted first.'); end if;
  if p_type = 'organisation' then
    if r.s.owner_scope <> 'platform' then perform public._invalid('Choose a choir of the song''s own organisation.'); end if;
    select name into v_name from public.organisations where id = p_grantee;
  elsif p_type = 'choir' then
    select name into v_name from public.choirs where id = p_grantee and (r.s.owner_scope = 'platform' or organisation_id = r.s.owner_organisation_id);
  end if;
  if v_name is null then perform public._invalid('Choose a choir of the song''s own organisation.'); end if;
  if exists (select 1 from public.song_grants where song_id = r.s.id and grantee_type = p_type and grantee_id = p_grantee and status = 'active') then
    perform public._invalid('This song is already shared with them.');
  end if;
  insert into public.song_grants (song_id, grantee_type, grantee_id, grantee_name, granted_by_name) values (r.s.id, p_type, p_grantee, v_name, public._me_name());
  perform public._song_change(r.s.id, 'grant', 'Shared with ' || v_name, r.s.revision);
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
  select * into g from public.song_grants where id = p_grant and song_id = r.s.id and status = 'active';
  if g.id is null then perform public._invalid('Not found.'); end if;
  update public.song_grants set status = 'revoked' where id = g.id;
  perform public._song_change(r.s.id, 'grant_revoked', 'No longer shared with ' || g.grantee_name, r.s.revision);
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
  if r.s.status = 'archived' then perform public._invalid('This song is archived.'); end if;
  if p_version is not null then
    select * into v from public.song_versions where id = p_version and song_id = r.s.id;
    if v.id is null then perform public._invalid('Choose one of this song''s versions.'); end if;
  end if;
  v_label := public._txt(p, 'version_label', coalesce(v.version_label, ''), 80);
  v_status := public._txt(p, 'status', coalesce(v.status, 'active'), 20);
  if v_label = '' then perform public._invalid('Give the version a label, e.g. "SATB, 2024 edition".'); end if;
  if v_status not in ('active', 'superseded', 'archived') then perform public._invalid('Unknown status.'); end if;
  if p_version is not null and v_status <> 'active' and not exists (select 1 from public.song_versions where song_id = r.s.id and id <> v.id and status = 'active') then
    perform public._invalid('A song needs at least one active version.');
  end if;
  if p_version is null then
    insert into public.song_versions (song_id, version_number, version_label, language, arrangement, version_notes, created_by_name)
    values (r.s.id, (select coalesce(max(version_number), 0) + 1 from public.song_versions where song_id = r.s.id), v_label,
            public._txt(p, 'language', '', 40), public._txt(p, 'arrangement', '', 60), public._txt(p, 'version_notes', '', 1000), public._me_name())
    returning * into v;
    perform public._song_change(r.s.id, 'version_added', 'Version added: ' || v_label, r.s.revision);
  else
    update public.song_versions set version_label = v_label, status = v_status, language = public._txt(p, 'language', v.language, 40),
      arrangement = public._txt(p, 'arrangement', v.arrangement, 60), version_notes = public._txt(p, 'version_notes', v.version_notes, 1000)
    where id = v.id;
    perform public._song_change(r.s.id, 'version_updated', 'Version updated: ' || v_label, r.s.revision);
  end if;
  if r.s.status = 'published' then update public.songs set material_changed_at = now() where id = r.s.id; end if;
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
  if r.s.status = 'archived' then perform public._invalid('This song is archived.'); end if;
  select * into v from public.song_versions where id::text = coalesce(p ->> 'song_version_id', '') and song_id = r.s.id and status <> 'archived';
  if v.id is null then perform public._invalid('Choose one of this song''s versions.'); end if;
  if v_type not in ('score', 'audio', 'document', 'video_link') then perform public._invalid('Choose the kind of file.'); end if;
  if v_type = 'video_link' then
    if v_url !~ '^https://[^[:space:]]+' or char_length(v_url) > 500 then perform public._invalid('Enter a full https:// link.'); end if;
    if v_title = '' then perform public._invalid('Give the link a title.'); end if;
    v_path := '';
  else
    if split_part(v_path, '/', 1) <> 'songs' or split_part(v_path, '/', 2) <> r.s.id::text then perform public._invalid('The file was not uploaded for this song.'); end if;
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
  values (r.s.id, v.id, v_type, v_title, public._txt(p, 'voice_part', '', 40), left(coalesce(p ->> 'file_name', ''), 255), v_path, v_url,
    coalesce(o.metadata ->> 'mimetype', ''), coalesce((o.metadata ->> 'size')::bigint, 0), left(coalesce(p ->> 'checksum', ''), 80), v_access,
    public._txt(p, 'copyright_note', '', 300), public._me_name())
  returning id into v_id;
  if r.s.status = 'published' then update public.songs set material_changed_at = now() where id = r.s.id; end if;
  perform public._song_change(r.s.id, 'file_added', format('%s added to "%s": %s%s', case when v_type = 'video_link' then 'Link' else 'File' end,
    v.version_label, coalesce(nullif(v_title, ''), p ->> 'file_name', ''), case when v_access = 'restricted' then ' (restricted)' else '' end), r.s.revision);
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
  select * into x from public.song_assets where id = p_asset and song_id = r.s.id and status = 'active';
  if x.id is null then perform public._invalid('File not found.'); end if;
  if p_remove then
    update public.song_assets set status = 'removed', removed_reason = public._txt(p, 'reason', '', 300) where id = x.id;
    perform public._song_change(r.s.id, 'file_removed', 'Removed: ' || coalesce(nullif(x.title, ''), x.file_name), r.s.revision);
    perform public._song_audit(r.s, p_choir, 'song.remove_file', coalesce(nullif(x.title, ''), x.file_name), public._txt(p, 'reason', '', 300));
    return;
  end if;
  v_access := case when coalesce(p ->> 'access_scope', x.access_scope) = 'restricted' then 'restricted' else 'standard' end;
  update public.song_assets set title = public._txt(p, 'title', x.title, 120), voice_part = public._txt(p, 'voice_part', x.voice_part, 40),
    copyright_note = public._txt(p, 'copyright_note', x.copyright_note, 300), access_scope = v_access where id = x.id;
  if v_access <> x.access_scope then
    perform public._song_change(r.s.id, 'file_access', format('%s is now %s', coalesce(nullif(x.title, ''), x.file_name), v_access), r.s.revision);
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
  select * into x from public.song_assets where id = p_asset and song_id = r.s.id and (status = 'active' or r.editorial);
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
  if r.s.status <> 'published' or not r.shared then perform public._invalid('Only a published song that is shared with your choir can be added to its library.'); end if;
  insert into public.choir_song_links (choir_id, song_id, followed_by_name, preferred_version_id)
  values (p_choir, r.s.id, public._me_name(), (select id from public.song_versions where song_id = r.s.id and status = 'active' order by version_number limit 1));
  perform public._audit('song.follow', 'songs', (select organisation_id from public.choirs where id = p_choir), p_choir, 'song', r.s.id::text, r.s.title, 'Added to the choir''s library');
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
      select id into v_pref from public.song_versions where id::text = p ->> 'preferred_version_id' and song_id = r.s.id and status <> 'archived';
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
    perform public._audit('song.local_status', 'songs', (select organisation_id from public.choirs where id = p_choir), p_choir, 'song', r.s.id::text, r.s.title,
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
  if r.s.status <> 'published' then perform public._invalid('This song is not open to corrections.'); end if;
  -- Only real changes to correctable fields are kept.
  select coalesce(jsonb_object_agg(k, v), '{}') into v_changes from jsonb_each(coalesce(p_changes, '{}')) e(k, v)
  where k in ('title', 'alternate_title', 'composer', 'arranger', 'lyricist', 'language', 'key_signature', 'tempo', 'meter', 'lyrics')
    and v is distinct from to_jsonb(r.s) -> k;
  if v_changes = '{}'::jsonb and btrim(coalesce(p_message, '')) = '' then perform public._invalid('Say what should be corrected.'); end if;
  perform public._song_fields(v_changes, r.s); -- the proposal must be valid as a song
  insert into public.song_corrections (song_id, choir_id, choir_name, proposed_by_name, message, changes)
  values (r.s.id, p_choir, (select name from public.choirs where id = p_choir), public._me_name(), left(btrim(coalesce(p_message, '')), 2000), v_changes)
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
  select * into c from public.song_corrections where id = p_correction and song_id = r.s.id;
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
  if r.s.status = 'archived' then perform public._invalid('This song is archived.'); end if;
  n := public._song_fields(c.changes, r.s);
  v_changes := public._song_diff(r.s, n);
  -- The canonical record moves on; every choir's own notes and preferred version stay as they were.
  update public.songs set title = n.title, title_key = n.title_key, alternate_title = n.alternate_title, composer = n.composer, arranger = n.arranger,
    lyricist = n.lyricist, language = n.language, key_signature = n.key_signature, tempo = n.tempo, meter = n.meter, lyrics = n.lyrics,
    revision = r.s.revision + 1, updated_by = v_uid, material_changed_at = now()
  where id = r.s.id;
  update public.song_corrections set status = 'accepted', decision_note = v_note, decided_by_name = public._me_name(), decided_at = now() where id = c.id;
  perform public._song_change(r.s.id, 'correction', 'Correction from ' || c.choir_name || ' accepted: ' ||
    coalesce((select string_agg(replace(k, '_', ' '), ', ') from jsonb_object_keys(v_changes) k), 'no field changed'), r.s.revision + 1, v_changes);
  perform public._song_audit(r.s, p_choir, 'song.accept_correction', 'Correction from ' || c.choir_name || ' accepted');
  return jsonb_build_object('status', 'accepted', 'revision', r.s.revision + 1);
end $$;

-- -- Standard function access (see 20261129000004_function_grants.sql)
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

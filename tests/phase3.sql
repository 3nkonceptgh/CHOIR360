-- Phase 3 database tests (music library and file storage).
--   node scripts/run-db-tests.mjs tests/phase3.sql
-- One statement that always ends by raising, so everything is rolled back (stored files too).
do $test$
declare
  v_s uuid := gen_random_uuid(); v_c uuid := gen_random_uuid(); v_md uuid := gen_random_uuid(); v_sec uuid := gen_random_uuid();
  v_mem uuid := gen_random_uuid(); v_ce uuid := gen_random_uuid(); v_c2 uuid := gen_random_uuid(); v_c3 uuid := gen_random_uuid(); v_o uuid := gen_random_uuid();
  v_org uuid; v_choir uuid; v_choir2 uuid; v_org3 uuid; v_choir3 uuid;
  v_song uuid; v_psong uuid; v_corr uuid; v_ver1 uuid; v_ver2 uuid; v_asset uuid; v_asset2 uuid;
  v_j jsonb; v_txt text; v_txt2 text;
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
  from (values (v_s, 'super@t.test', 'Sam Super'), (v_c, 'cadmin@t.test', 'Cora Admin'), (v_md, 'md@t.test', 'Mary Director'),
               (v_sec, 'sec@t.test', 'Sena Secretary'), (v_mem, 'esi@t.test', 'Esi Member'), (v_ce, 'cat@t.test', 'Cato Editor'),
               (v_c2, 'cecilia@t.test', 'Ceci Admin'), (v_c3, 'other@t.test', 'Kofi Other'), (v_o, 'org@t.test', 'Olu Org')) as u(id, email, name);
  select id into v_org from public.organisations where slug = 'ctk-accra';
  select id into v_choir from public.choirs where slug = 'angelic-choir';
  update public.role_assignments set status = 'revoked' where role_id = (select id from public.roles where is_system and code = 'super_admin') and status = 'active';
  insert into public.choirs (organisation_id, name, slug) values (v_org, 'St Cecilia Test Choir', 'st-cecilia-test') returning id into v_choir2;
  insert into public.organisations (name, slug) values ('Other Test Parish', 'other-test-parish') returning id into v_org3;
  insert into public.choirs (organisation_id, name, slug) values (v_org3, 'Other Test Choir', 'other-test-choir') returning id into v_choir3;
  insert into public.role_assignments (user_id, role_id, scope, organisation_id, choir_id)
  select x.u, r.id, x.scope, x.org, x.ch from (values
    (v_s, 'super_admin', 'platform', null::uuid, null::uuid), (v_ce, 'catalogue_editor', 'platform', null, null), (v_o, 'org_admin', 'organisation', v_org, null),
    (v_c, 'choir_admin', 'choir', v_org, v_choir), (v_md, 'music_director', 'choir', v_org, v_choir), (v_sec, 'secretary', 'choir', v_org, v_choir),
    (v_c2, 'choir_admin', 'choir', v_org, v_choir2), (v_c3, 'choir_admin', 'choir', v_org3, v_choir3)) as x(u, code, scope, org, ch)
  join public.roles r on r.is_system and r.code = x.code;
  insert into public.memberships (choir_id, organisation_id, user_id, full_name, status) values (v_choir, v_org, v_mem, 'Esi Member', 'active');

  -- ---------------------------------------------------------------- a choir's own song
  perform pg_temp.act(v_c);
  v_j := public.song_save(v_choir, null, '{"title":"Ave Maria","composer":"Schubert","category":"Marian","lyrics":"Ave Maria, gratia plena"}');
  v_song := (v_j ->> 'id')::uuid;
  perform pg_temp.ok((v_j ->> 'saved')::boolean, 'choir admin creates a draft song', v_j::text);
  perform pg_temp.admin();
  perform pg_temp.ok((select count(*) from public.song_versions where song_id = v_song) = 1, 'a new song starts with one version');
  perform pg_temp.ok((select owner_scope || '/' || visibility || '/' || status from public.songs where id = v_song) = 'choir/choir/draft', 'owned by the choir, shared with it only, draft');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.song_save(%L, null, '{"title":"Bad","category":"Rock"}')$$, v_choir), 'category outside the list refused', 'category');
  perform pg_temp.denied(format($$select public.song_save(%L, null, '{"title":"Lic","copyright_status":"licensed"}')$$, v_choir), 'licensed song needs a licence reference', 'licence');
  v_j := public.song_save(v_choir, null, '{"title":"ave  MARIA","composer":"schubert"}');
  perform pg_temp.ok(not (v_j ->> 'saved')::boolean and v_j -> 'duplicates' -> 0 ->> 'id' = v_song::text, 'likely duplicate flagged', v_j::text);
  perform pg_temp.denied(format($$select public.song_save(%L, null, '{"title":"Platform try"}', 'platform')$$, v_choir), 'a choir cannot create a platform-catalogue song', 'owns');
  perform pg_temp.denied(format($$select public.song_save(%L, null, '{"title":"Org try"}', 'organisation')$$, v_choir), 'choir admin cannot create organisation-catalogue songs');

  perform pg_temp.act(v_mem);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.library_list(v_choir, 'catalogue')) e where e ->> 'id' = v_song::text), 'member does not see a draft');
  perform pg_temp.denied(format($$select public.song_get(%L, %L)$$, v_choir, v_song), 'member cannot open a draft', 'not found');
  perform pg_temp.denied(format($$select public.library_list(%L, 'catalogue')$$, v_choir3), 'cannot look at another choir''s library', 'access');

  perform pg_temp.act(v_c);
  perform public.song_save(v_choir, v_song, '{"visibility":"organisation"}');
  perform pg_temp.denied(format($$select public.song_set_status(%L, %L, 'publish')$$, v_choir, v_song), 'sharing beyond the choir needs a known copyright status', 'copyright');
  perform public.song_save(v_choir, v_song, '{"copyright_status":"public_domain"}');
  perform pg_temp.allowed(format($$select public.song_set_status(%L, %L, 'publish', 'Checked')$$, v_choir, v_song), 'choir admin publishes');
  perform pg_temp.act(v_mem);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.library_list(v_choir, 'catalogue')) e where e ->> 'id' = v_song::text), 'member sees the published song');
  v_j := public.song_get(v_choir, v_song);
  perform pg_temp.ok(not (v_j -> 'can' ->> 'edit')::boolean and not (v_j -> 'can' ->> 'follow')::boolean, 'member can read but not edit or follow');
  perform pg_temp.denied(format($$select public.song_save(%L, %L, '{"title":"Hijack"}')$$, v_choir, v_song), 'member cannot edit', 'owner');

  -- ---------------------------------------------------------------- other choirs
  perform pg_temp.act(v_c2);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.library_list(v_choir2, 'catalogue')) e where e ->> 'id' = v_song::text), 'sister choir sees an organisation-shared song');
  perform pg_temp.denied(format($$select public.song_save(%L, %L, '{"title":"Hijack"}')$$, v_choir2, v_song), 'sister choir cannot edit someone else''s song', 'owner');
  perform pg_temp.allowed(format($$select public.song_follow(%L, %L)$$, v_choir2, v_song), 'sister choir follows the song');
  perform pg_temp.denied(format($$select public.song_follow(%L, %L)$$, v_choir2, v_song), 'cannot follow twice', 'already');
  perform pg_temp.allowed(format($$select public.song_local_save(%L, %L, '{"local_status":"repertoire","local_notes":"Sing slowly","local_tags":["Marian","Lent"]}')$$, v_choir2, v_song), 'follower keeps its own status, notes and tags');
  v_corr := public.song_propose(v_choir2, v_song, 'Full name please', '{"composer":"Franz Schubert"}');
  perform pg_temp.act(v_c3);
  perform pg_temp.ok(not exists (select 1 from jsonb_array_elements(public.library_list(v_choir3, 'catalogue')) e where e ->> 'id' = v_song::text), 'another organisation does not see it');
  perform pg_temp.denied(format($$select public.song_get(%L, %L)$$, v_choir3, v_song), 'another organisation cannot open it by id', 'not found');

  -- corrections
  -- in real use the follow and the correction happen at different times; one test transaction has one clock
  perform pg_temp.admin();
  update public.choir_song_links set seen_change_at = now() - interval '1 hour' where choir_id = v_choir2 and song_id = v_song;
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.song_correction_decide(%L, %L, %L, 'decline', '')$$, v_choir, v_song, v_corr), 'declining needs a note', 'why');
  v_j := public.song_correction_decide(v_choir, v_song, v_corr, 'accept', 'Thanks');
  perform pg_temp.ok(v_j ->> 'status' = 'accepted', 'owner accepts the correction');
  perform pg_temp.admin();
  perform pg_temp.ok((select composer from public.songs where id = v_song) = 'Franz Schubert', 'accepted correction changes the song');
  perform pg_temp.ok((select local_notes from public.choir_song_links where choir_id = v_choir2 and song_id = v_song) = 'Sing slowly', 'follower''s own notes are untouched');
  perform pg_temp.act(v_c2);
  perform pg_temp.ok((select (e ->> 'updated_since_seen')::boolean from jsonb_array_elements(public.library_list(v_choir2, 'library')) e where e ->> 'id' = v_song::text), 'follower sees the song was updated');
  perform public.song_mark_seen(v_choir2, v_song);
  perform pg_temp.ok(not (select (e ->> 'updated_since_seen')::boolean from jsonb_array_elements(public.library_list(v_choir2, 'library')) e where e ->> 'id' = v_song::text), 'marking seen clears the flag');

  -- restricted sharing
  perform pg_temp.act(v_md);
  perform pg_temp.denied(format($$select public.song_grant(%L, %L, 'choir', %L)$$, v_choir, v_song, v_choir2), 'grants only on restricted songs', 'Restricted');
  perform pg_temp.act(v_c);
  perform public.song_save(v_choir, v_song, '{"visibility":"restricted"}');
  perform pg_temp.act(v_c2);
  perform pg_temp.denied(format($$select public.song_get(%L, %L)$$, v_choir2, v_song), 'restricted song is hidden from a choir not named', 'not found');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.song_grant(%L, %L, 'organisation', %L)$$, v_choir, v_song, v_org3), 'a choir song cannot be granted to another organisation', 'own organisation');
  perform pg_temp.denied(format($$select public.song_grant(%L, %L, 'choir', %L)$$, v_choir, v_song, v_choir3), 'nor to a choir of another organisation', 'own organisation');
  perform public.song_grant(v_choir, v_song, 'choir', v_choir2);
  perform pg_temp.act(v_c2);
  perform pg_temp.allowed(format($$select public.song_get(%L, %L)$$, v_choir2, v_song), 'named choir sees the restricted song');

  -- versions
  perform pg_temp.act(v_md);
  v_ver2 := public.song_version_save(v_choir, v_song, null, '{"version_label":"SATB 2024","arrangement":"SATB"}');
  perform pg_temp.admin();
  select id into v_ver1 from public.song_versions where song_id = v_song and version_number = 1;
  perform pg_temp.act(v_md);
  perform public.song_version_save(v_choir, v_song, v_ver1, '{"status":"superseded"}');
  perform pg_temp.denied(format($$select public.song_version_save(%L, %L, %L, '{"status":"archived"}')$$, v_choir, v_song, v_ver2), 'a song keeps at least one active version', 'at least one');

  -- ---------------------------------------------------------------- files
  perform pg_temp.act(v_md);
  v_txt := 'songs/' || v_song || '/' || gen_random_uuid() || '-score.pdf';
  perform pg_temp.allowed(format($$insert into storage.objects (bucket_id, name, metadata) values ('song-files', %L, '{"mimetype":"application/pdf","size":1234}')$$, v_txt), 'music director uploads a score');
  v_asset := public.song_asset_add(v_choir, v_song, jsonb_build_object('song_version_id', v_ver2, 'asset_type', 'score', 'title', 'Full score', 'storage_path', v_txt, 'file_name', 'score.pdf', 'checksum', 'abc'));
  perform pg_temp.denied(format($$select public.song_asset_add(%L, %L, jsonb_build_object('song_version_id', %L, 'asset_type', 'score', 'storage_path', %L, 'file_name', 'again.pdf', 'checksum', 'abc'))$$, v_choir, v_song, v_ver2, v_txt),
    'the same file twice on one version is refused', 'already attached');
  perform pg_temp.denied(format($$select public.song_asset_add(%L, %L, jsonb_build_object('song_version_id', %L, 'asset_type', 'score', 'storage_path', 'songs/%s/never-uploaded.pdf'))$$, v_choir, v_song, v_ver2, v_song),
    'registering a file that was never uploaded is refused', 'did not finish');
  v_txt2 := 'songs/' || v_song || '/' || gen_random_uuid() || '-solo.mp3';
  insert into storage.objects (bucket_id, name, metadata) values ('song-files', v_txt2, '{"mimetype":"audio/mpeg","size":99}');
  v_asset2 := public.song_asset_add(v_choir, v_song, jsonb_build_object('song_version_id', v_ver2, 'asset_type', 'audio', 'title', 'Soloist part', 'storage_path', v_txt2, 'file_name', 'solo.mp3', 'access_scope', 'restricted'));
  perform pg_temp.denied(format($$select public.song_asset_add(%L, %L, jsonb_build_object('song_version_id', %L, 'asset_type', 'video_link', 'title', 'Video', 'external_url', 'http://insecure.test'))$$, v_choir, v_song, v_ver2),
    'video links must be https', 'https');
  perform pg_temp.act(v_mem);
  perform pg_temp.denied(format($$insert into storage.objects (bucket_id, name, metadata) values ('song-files', 'songs/%s/sneaky.pdf', '{}')$$, v_song), 'a member cannot upload', 'row-level security');
  perform pg_temp.ok((select count(*) from storage.objects where bucket_id = 'song-files') = 0, 'member cannot list or read stored files directly');
  v_j := public.song_asset_open(v_choir, v_song, v_asset);
  perform pg_temp.ok(v_j ->> 'path' = v_txt, 'member may open a standard file');
  perform pg_temp.ok((select count(*) from storage.objects where bucket_id = 'song-files' and name = v_j ->> 'path') = 1, 'after the check, that one file becomes readable for a moment');
  perform pg_temp.ok((select count(*) from storage.objects where bucket_id = 'song-files') = 1, '...and only that one');
  v_j := public.song_asset_open(v_choir, v_song, v_asset2);
  perform pg_temp.ok((v_j ->> 'denied')::boolean, 'member cannot open a restricted file');
  perform pg_temp.act(v_md);
  v_j := public.song_asset_open(v_choir, v_song, v_asset2);
  perform pg_temp.ok(v_j ? 'path', 'music director (songs.download_restricted) opens the restricted file');
  perform pg_temp.admin();
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'song.open_restricted_file' and outcome = 'denied' and actor_id = v_mem), 'refused restricted opening is audited');
  perform pg_temp.ok(exists (select 1 from public.audit_log where action = 'song.open_restricted_file' and outcome = 'success' and actor_id = v_md), 'restricted opening is audited');
  perform pg_temp.act(v_c3);
  perform pg_temp.denied(format($$insert into storage.objects (bucket_id, name, metadata) values ('song-files', 'songs/%s/planted.pdf', '{}')$$, v_song), 'another choir cannot upload to this song', 'row-level security');
  perform pg_temp.denied(format($$select public.song_asset_open(%L, %L, %L)$$, v_choir3, v_song, v_asset), 'another choir cannot open its files', 'not found');
  perform pg_temp.act(v_md);
  perform public.song_asset_update(v_choir, v_song, v_asset, '{"reason":"Wrong edition"}', true);
  perform pg_temp.act(v_mem);
  perform pg_temp.denied(format($$select public.song_asset_open(%L, %L, %L)$$, v_choir, v_song, v_asset), 'a removed file can no longer be opened by members', 'not found');

  -- ---------------------------------------------------------------- platform catalogue
  perform pg_temp.act(v_ce);
  v_j := public.song_save(null, null, '{"title":"Gloria in Excelsis","category":"Gloria"}');
  v_psong := (v_j ->> 'id')::uuid;
  perform pg_temp.ok((v_j ->> 'saved')::boolean, 'catalogue editor creates a platform song');
  perform pg_temp.denied(format($$select public.song_set_status(null, %L, 'publish')$$, v_psong), 'platform song needs a known copyright status', 'copyright');
  perform public.song_save(null, v_psong, '{"copyright_status":"public_domain"}');
  perform pg_temp.admin();
  update public.settings set value = 'yes' where key = 'song_two_person_review';
  perform pg_temp.act(v_ce);
  perform pg_temp.denied(format($$select public.song_set_status(null, %L, 'publish')$$, v_psong), 'two-person review: the writer cannot publish', 'second person');
  perform pg_temp.act(v_s);
  perform pg_temp.allowed(format($$select public.song_set_status(null, %L, 'publish')$$, v_psong), 'another person publishes it');
  perform pg_temp.admin();
  update public.settings set value = 'no' where key = 'song_two_person_review';
  perform pg_temp.act(v_c3);
  perform pg_temp.ok(exists (select 1 from jsonb_array_elements(public.library_list(v_choir3, 'catalogue')) e where e ->> 'id' = v_psong::text), 'every choir sees the platform catalogue');
  perform pg_temp.denied(format($$select public.song_save(%L, %L, '{"title":"Mine"}')$$, v_choir3, v_psong), 'a choir cannot edit a platform song', 'owner');
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.library_list(null, 'catalogue')$$), 'choir admin has no platform catalogue access', 'permission');
  perform pg_temp.act(v_ce);
  perform pg_temp.denied(format($$select public.library_list(%L, 'catalogue')$$, v_choir), 'catalogue editor cannot enter a choir', 'access');

  -- organisation catalogue
  perform pg_temp.act(v_o);
  v_j := public.song_save(v_choir, null, '{"title":"Parish Anthem","copyright_status":"copyrighted"}', 'organisation');
  perform pg_temp.admin();
  perform pg_temp.ok((v_j ->> 'saved')::boolean and (select owner_scope from public.songs where id = (v_j ->> 'id')::uuid) = 'organisation', 'organisation admin creates an organisation-catalogue song');

  -- archive and history
  perform pg_temp.act(v_c);
  perform pg_temp.denied(format($$select public.song_set_status(%L, %L, 'archive', '')$$, v_choir, v_song), 'archiving needs a reason', 'reason');
  perform public.song_set_status(v_choir, v_song, 'archive', 'Out of use');
  perform pg_temp.act(v_c2);
  perform pg_temp.allowed(format($$select public.song_get(%L, %L)$$, v_choir2, v_song), 'a following choir can still read an archived song');
  perform pg_temp.denied(format($$select public.song_save(%L, %L, '{"title":"x"}')$$, v_choir, v_song), 'archived song cannot be edited');
  perform pg_temp.admin();
  perform pg_temp.ok((select count(*) from public.song_changes where song_id = v_song) >= 8, 'every change is in the song history');
  perform pg_temp.denied(format($$delete from public.song_changes where song_id = %L$$, v_song), 'song history cannot be deleted', 'cannot be changed');
  perform pg_temp.act(v_sec);
  perform pg_temp.ok(not (public.library_options(v_choir) -> 'can' ->> 'create')::boolean, 'secretary (no song permissions) cannot add songs');

  -- ---------------------------------------------------------------- report and roll back
  perform pg_temp.admin();
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _r;
  select string_agg(format('FAIL %s: %s', name, left(detail, 300)), E'
' order by n) into v_report from _r where not ok;
  raise exception 'TEST RESULT: % passed, % failed%', v_pass, v_fail, coalesce(E'
' || v_report, '');
end
$test$;

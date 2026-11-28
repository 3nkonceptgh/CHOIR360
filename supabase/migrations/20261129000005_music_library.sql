-- CHOIR360 Phase 3: the shared music library.
--
-- A SONG has exactly one OWNER (the platform catalogue, an organisation, or a choir) and a
-- VISIBILITY saying who else may find and use it once published:
--   platform      every choir (platform-owned songs only)
--   organisation  every choir of the owner's organisation
--   choir         the owning choir only
--   restricted    the owning choir plus the organisations/choirs named in song_grants
-- Only the owner's people edit a song. Other choirs FOLLOW it (choir_song_links: their own
-- status, notes, tags, preferred version) or propose a correction to the owner.
--
-- What you can see depends on WHERE you look from (a choir, or the platform catalogue), so
-- every read and write goes through the functions below; the browser has no direct access
-- to these tables. Files sit in the private "song-files" bucket; song_asset_open checks
-- access (and audits restricted files), then lets the caller make a 5-minute signed link.

-- ---------------------------------------------------------------------------------------
-- Tables
-- ---------------------------------------------------------------------------------------

create table public.songs (
  id uuid primary key default gen_random_uuid(),
  owner_scope text not null check (owner_scope in ('platform', 'organisation', 'choir')),
  owner_organisation_id uuid references public.organisations (id) on delete cascade,
  owner_choir_id uuid references public.choirs (id) on delete cascade,
  visibility text not null check (visibility in ('platform', 'organisation', 'choir', 'restricted')),
  status text not null default 'draft' check (status in ('draft', 'under_review', 'published', 'archived')),
  title text not null check (char_length(title) between 1 and 200),
  title_key text not null default '',
  alternate_title text not null default '' check (char_length(alternate_title) <= 200),
  composer text not null default '' check (char_length(composer) <= 150),
  arranger text not null default '' check (char_length(arranger) <= 150),
  lyricist text not null default '' check (char_length(lyricist) <= 150),
  language text not null default '' check (char_length(language) <= 40),
  category text not null default '' check (char_length(category) <= 60),
  season text not null default '' check (char_length(season) <= 40),
  occasion text not null default '' check (char_length(occasion) <= 120),
  key_signature text not null default '' check (char_length(key_signature) <= 20),
  tempo text not null default '' check (char_length(tempo) <= 40),
  meter text not null default '' check (char_length(meter) <= 20),
  arrangement text not null default '' check (char_length(arrangement) <= 60),
  lyrics text not null default '' check (char_length(lyrics) <= 30000),
  tags text[] not null default '{}',
  copyright_status text not null default 'unknown' check (copyright_status in ('unknown', 'public_domain', 'licensed', 'permission_granted', 'copyrighted')),
  licence_reference text not null default '' check (char_length(licence_reference) <= 300),
  source text not null default '' check (char_length(source) <= 300),
  revision int not null default 1,
  material_changed_at timestamptz,
  review_note text not null default '',
  submitted_by uuid,
  reviewed_by uuid,
  reviewed_by_name text not null default '',
  published_at timestamptz,
  archived_reason text not null default '',
  created_by uuid,
  created_by_name text not null default '',
  updated_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint songs_owner check (
    (owner_scope = 'platform' and owner_organisation_id is null and owner_choir_id is null)
    or (owner_scope = 'organisation' and owner_organisation_id is not null and owner_choir_id is null)
    or (owner_scope = 'choir' and owner_organisation_id is not null and owner_choir_id is not null)
  ),
  constraint songs_visibility check (
    (owner_scope = 'platform' and visibility in ('platform', 'restricted'))
    or (owner_scope = 'organisation' and visibility in ('organisation', 'restricted'))
    or (owner_scope = 'choir' and visibility in ('choir', 'organisation', 'restricted'))
  )
);
create index songs_owner_idx on public.songs (owner_scope, owner_organisation_id, owner_choir_id);
create index songs_title_idx on public.songs (title_key);
create trigger songs_touch before update on public.songs for each row execute function public._touch_updated_at();

create table public.song_versions (
  id uuid primary key default gen_random_uuid(),
  song_id uuid not null references public.songs (id) on delete cascade,
  version_number int not null,
  version_label text not null check (char_length(version_label) between 1 and 80),
  language text not null default '' check (char_length(language) <= 40),
  arrangement text not null default '' check (char_length(arrangement) <= 60),
  version_notes text not null default '' check (char_length(version_notes) <= 1000),
  status text not null default 'active' check (status in ('active', 'superseded', 'archived')),
  created_by_name text not null default '',
  created_at timestamptz not null default now(),
  unique (song_id, version_number)
);

create table public.song_assets (
  id uuid primary key default gen_random_uuid(),
  song_id uuid not null references public.songs (id) on delete cascade,
  song_version_id uuid not null references public.song_versions (id) on delete cascade,
  asset_type text not null check (asset_type in ('score', 'audio', 'document', 'video_link')),
  title text not null default '' check (char_length(title) <= 120),
  voice_part text not null default '' check (char_length(voice_part) <= 40),
  file_name text not null default '' check (char_length(file_name) <= 255),
  storage_path text not null default '',
  external_url text not null default '' check (char_length(external_url) <= 500),
  mime_type text not null default '',
  size_bytes bigint not null default 0,
  checksum text not null default '',
  access_scope text not null default 'standard' check (access_scope in ('standard', 'restricted')),
  copyright_note text not null default '' check (char_length(copyright_note) <= 300),
  status text not null default 'active' check (status in ('active', 'removed')),
  removed_reason text not null default '',
  uploaded_by_name text not null default '',
  created_at timestamptz not null default now()
);
create index song_assets_song_idx on public.song_assets (song_id);

create table public.song_grants (
  id uuid primary key default gen_random_uuid(),
  song_id uuid not null references public.songs (id) on delete cascade,
  grantee_type text not null check (grantee_type in ('organisation', 'choir')),
  grantee_id uuid not null,
  grantee_name text not null default '',
  status text not null default 'active' check (status in ('active', 'revoked')),
  granted_by_name text not null default '',
  created_at timestamptz not null default now()
);
create unique index song_grants_active_key on public.song_grants (song_id, grantee_type, grantee_id) where status = 'active';

create table public.choir_song_links (
  id uuid primary key default gen_random_uuid(),
  choir_id uuid not null references public.choirs (id) on delete cascade,
  song_id uuid not null references public.songs (id) on delete cascade,
  local_status text not null default 'learning' check (local_status in ('proposed', 'learning', 'repertoire', 'retired')),
  local_category text not null default '' check (char_length(local_category) <= 60),
  preferred_version_id uuid references public.song_versions (id) on delete set null,
  local_notes text not null default '' check (char_length(local_notes) <= 3000),
  local_tags text[] not null default '{}',
  followed_by_name text not null default '',
  seen_change_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (choir_id, song_id)
);

create table public.song_changes (
  id bigint generated always as identity primary key,
  song_id uuid not null references public.songs (id) on delete cascade,
  kind text not null,
  summary text not null default '',
  revision int not null default 1,
  changes jsonb not null default '{}',
  actor_name text not null default '',
  at timestamptz not null default now()
);
create index song_changes_song_idx on public.song_changes (song_id);
create trigger song_changes_immutable before update or delete on public.song_changes
  for each row when (pg_trigger_depth() = 0) execute function public._audit_immutable();

create table public.song_corrections (
  id uuid primary key default gen_random_uuid(),
  song_id uuid not null references public.songs (id) on delete cascade,
  choir_id uuid not null references public.choirs (id) on delete cascade,
  choir_name text not null default '',
  proposed_by_name text not null default '',
  message text not null default '' check (char_length(message) <= 2000),
  changes jsonb not null default '{}',
  status text not null default 'open' check (status in ('open', 'accepted', 'declined', 'withdrawn')),
  decided_by_name text not null default '',
  decision_note text not null default '' check (char_length(decision_note) <= 1000),
  decided_at timestamptz,
  created_at timestamptz not null default now()
);

-- Short-lived permission to make a signed link for one stored file (see song_asset_open).
create table public.file_open_grants (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  bucket text not null,
  path text not null,
  expires_at timestamptz not null
);
create index file_open_grants_idx on public.file_open_grants (user_id, path);

alter table public.songs enable row level security;
alter table public.song_versions enable row level security;
alter table public.song_assets enable row level security;
alter table public.song_grants enable row level security;
alter table public.choir_song_links enable row level security;
alter table public.song_changes enable row level security;
alter table public.song_corrections enable row level security;
alter table public.file_open_grants enable row level security;

-- ---------------------------------------------------------------------------------------
-- File storage
-- ---------------------------------------------------------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('song-files', 'song-files', false, 26214400,
  array['application/pdf', 'image/png', 'image/jpeg', 'audio/mpeg', 'audio/mp4', 'audio/x-m4a', 'audio/wav', 'audio/x-wav', 'audio/ogg', 'audio/aac',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword', 'text/plain',
        'application/vnd.recordare.musicxml+xml', 'application/vnd.recordare.musicxml', 'application/xml', 'text/xml'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

/** Keys the caller holds as one of the song OWNER's people (nothing for anyone else). */
create function public.song_owner_perms(p_song uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce((select case s.owner_scope
      when 'platform' then public.platform_perms()
      when 'organisation' then public.org_perms(s.owner_organisation_id)
      else public.choir_perms(s.owner_choir_id) end
    from public.songs s where s.id = p_song), '{}')
$$;

/** Upload path songs/<song id>/<anything>: allowed to the owner's people with songs.upload_asset. */
create function public.can_upload_song_file(p_path text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  v_song uuid;
begin
  if split_part(p_path, '/', 1) <> 'songs' then return false; end if;
  begin
    v_song := split_part(p_path, '/', 2)::uuid;
  exception when others then
    return false;
  end;
  return exists (select 1 from public.songs where id = v_song and status <> 'archived')
     and 'songs.upload_asset' = any (public.song_owner_perms(v_song));
end $$;

create policy song_files_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'song-files' and public.can_upload_song_file(name));
create policy song_files_read on storage.objects for select to authenticated using (
  bucket_id = 'song-files' and exists (
    select 1 from public.file_open_grants g
    where g.user_id = (select auth.uid()) and g.bucket = 'song-files' and g.path = name and g.expires_at > now())
);

-- ---------------------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------------------

/** Published sharing: is this song shared with that choir? */
create function public._song_shared_with(p_song public.songs, p_choir uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select case p_song.visibility
    when 'platform' then p_song.owner_scope = 'platform'
    when 'organisation' then p_song.owner_organisation_id = (select organisation_id from public.choirs where id = p_choir)
    when 'choir' then p_song.owner_choir_id = p_choir
    else p_song.owner_choir_id is not distinct from p_choir
      or exists (select 1 from public.song_grants g where g.song_id = p_song.id and g.status = 'active' and (
           (g.grantee_type = 'choir' and g.grantee_id = p_choir)
           or (g.grantee_type = 'organisation' and g.grantee_id = (select organisation_id from public.choirs where id = p_choir))))
  end
$$;

/**
 * What the caller may do with a song, looking from a choir (p_choir) or from the platform
 * catalogue (p_choir null). Stops if the place itself is not theirs.
 */
create function public._song_access(p_song public.songs, p_choir uuid,
  out see boolean, out editorial boolean, out own text[], out shared boolean, out link_id uuid)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_org uuid;
  v_owner_side boolean;
  v_editorial_keys text[] := array['songs.create', 'songs.edit', 'songs.approve', 'songs.archive', 'songs.upload_asset'];
begin
  own := public.song_owner_perms(p_song.id);
  if p_choir is null then
    if not exists (select 1 from unnest(public.platform_perms()) k where k like 'songs.%') then
      raise exception 'You do not have access to the platform catalogue.' using errcode = '42501';
    end if;
    v_owner_side := p_song.owner_scope = 'platform';
    shared := p_song.owner_scope = 'platform';
  else
    if not public.can_see_choir(p_choir) then raise exception 'You do not have access to this choir.' using errcode = '42501'; end if;
    select organisation_id into v_org from public.choirs where id = p_choir;
    v_owner_side := p_song.owner_scope <> 'platform' and p_song.owner_organisation_id = v_org
                    and (p_song.owner_scope = 'organisation' or p_song.owner_choir_id = p_choir);
    shared := public._song_shared_with(p_song, p_choir);
    select id into link_id from public.choir_song_links where choir_id = p_choir and song_id = p_song.id;
  end if;
  editorial := v_owner_side and own && v_editorial_keys;
  if not editorial then own := '{}'; end if;
  -- Archived songs drop out of the catalogue but stay readable for choirs that follow them.
  see := editorial or (shared and (p_song.status = 'published' or (p_song.status = 'archived' and link_id is not null)));
end $$;

/** Loads a song the caller may see from there, or stops ("not found" either way). */
create function public._song_reach(p_choir uuid, p_song uuid, out s public.songs, out a record)
language plpgsql stable security definer set search_path = '' as $$
begin
  select * into s from public.songs where id = p_song;
  if s.id is null then raise exception 'Song not found.' using errcode = '22023'; end if;
  select * into a from public._song_access(s, p_choir);
  if not a.see then raise exception 'Song not found.' using errcode = '22023'; end if;
end $$;

create function public._song_need(p_own text[], p_key text) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if not (p_key = any (p_own)) then
    raise exception 'Only the song''s owner can do this. You can propose a correction instead.' using errcode = '42501';
  end if;
end $$;

create function public._song_change(p_song uuid, p_kind text, p_summary text, p_revision int, p_changes jsonb default '{}') returns void
language sql security definer set search_path = '' as $$
  insert into public.song_changes (song_id, kind, summary, revision, changes, actor_name)
  values (p_song, p_kind, left(p_summary, 500), p_revision, coalesce(p_changes, '{}'),
          coalesce((select coalesce(nullif(full_name, ''), email) from public.profiles where id = auth.uid()), 'System'))
$$;

create function public._me_name() returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select coalesce(nullif(full_name, ''), email) from public.profiles where id = auth.uid()), '')
$$;

create function public._song_owner_label(p_song public.songs) returns text
language sql stable security definer set search_path = '' as $$
  select case p_song.owner_scope when 'platform' then 'CHOIR360 shared catalogue'
    when 'organisation' then (select name from public.organisations where id = p_song.owner_organisation_id)
    else (select name from public.choirs where id = p_song.owner_choir_id) end
$$;

create function public._song_audit(p_song public.songs, p_choir uuid, p_action text, p_summary text, p_reason text default '', p_outcome text default 'success') returns void
language sql security definer set search_path = '' as $$
  select public._audit(p_action, 'songs', coalesce(p_song.owner_organisation_id, (select organisation_id from public.choirs where id = p_choir)),
    coalesce(p_song.owner_choir_id, p_choir), 'song', p_song.id::text, p_song.title, p_summary, p_reason, '{}', p_outcome)
$$;

-- ---------------------------------------------------------------------------------------
-- Reading
-- ---------------------------------------------------------------------------------------

/** Lists, categories and what the caller may do here. */
create function public.library_options(p_choir uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_org uuid; v_perms text[]; v_org_perms text[];
  v_owners jsonb := '[]';
begin
  if p_choir is null then
    v_perms := public.platform_perms();
    if not exists (select 1 from unnest(v_perms) k where k like 'songs.%') then perform public._deny(); end if;
    if 'songs.create' = any (v_perms) then v_owners := jsonb_build_array(jsonb_build_object('scope', 'platform', 'label', 'CHOIR360 shared catalogue')); end if;
  else
    if not public.can_see_choir(p_choir) then perform public._deny('You do not have access to this choir.'); end if;
    select organisation_id into v_org from public.choirs where id = p_choir;
    v_perms := public.choir_perms(p_choir);
    v_org_perms := public.org_perms(v_org);
    if 'songs.create' = any (v_perms) then v_owners := v_owners || jsonb_build_object('scope', 'choir', 'label', (select name from public.choirs where id = p_choir)); end if;
    if 'songs.create' = any (v_org_perms) then
      v_owners := v_owners || jsonb_build_object('scope', 'organisation', 'label', (select name from public.organisations where id = v_org) || ' (organisation catalogue)');
    end if;
  end if;
  return jsonb_build_object(
    'owners', v_owners,
    'two_person_review', coalesce((select value from public.settings where key = 'song_two_person_review'), 'no') = 'yes',
    'can', jsonb_build_object('create', jsonb_array_length(v_owners) > 0, 'manage_local', p_choir is not null and 'songs.manage_local' = any (v_perms),
      'editorial', v_perms && array['songs.create', 'songs.edit', 'songs.approve', 'songs.archive', 'songs.upload_asset']));
end $$;

/**
 * p_tab: 'library'   songs this choir follows or owns
 *        'catalogue' every published song shared with the caller here
 *        'editing'   drafts and songs under review the caller helps look after
 */
create function public.library_list(p_choir uuid, p_tab text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_rows jsonb;
begin
  if p_tab not in ('library', 'catalogue', 'editing') then perform public._invalid('Unknown list.'); end if;
  perform public.library_options(p_choir); -- access check
  select coalesce(jsonb_agg(r order by r ->> 'title_sort'), '[]') into v_rows from (
    select jsonb_build_object('id', s.id, 'title', s.title, 'title_sort', lower(s.title), 'alternate_title', s.alternate_title, 'composer', s.composer, 'arranger', s.arranger,
      'language', s.language, 'category', s.category, 'season', s.season, 'tags', to_jsonb(s.tags), 'status', s.status, 'visibility', s.visibility,
      'owner_scope', s.owner_scope, 'owner_label', public._song_owner_label(s), 'has_lyrics', s.lyrics <> '', 'copyright_status', s.copyright_status,
      'updated_at', s.updated_at, 'editorial', acc.editorial, 'followed', l.id is not null, 'local_status', l.local_status, 'local_category', l.local_category,
      'updated_since_seen', l.id is not null and s.material_changed_at is not null and s.material_changed_at > l.seen_change_at,
      'open_corrections', case when acc.editorial then (select count(*) from public.song_corrections c where c.song_id = s.id and c.status = 'open') else 0 end) as r
    from public.songs s
    cross join lateral public._song_access(s, p_choir) acc
    left join public.choir_song_links l on l.choir_id = p_choir and l.song_id = s.id
    where acc.see and case p_tab
      when 'library' then l.id is not null or (p_choir is not null and s.owner_choir_id = p_choir and s.status <> 'archived')
      when 'catalogue' then s.status = 'published' and acc.shared
      else acc.editorial and s.status in ('draft', 'under_review') end
    limit 2000) x;
  return v_rows;
end $$;

/** One song with its versions, files, sharing, corrections and history, as seen from here. */
create function public.song_get(p_choir uuid, p_id uuid) returns jsonb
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
  v_restricted_ok := 'songs.download_restricted' = any (r.a.own) or 'songs.download_restricted' = any (v_choir_perms);
  return jsonb_build_object(
    'song', to_jsonb(s) - 'created_by' - 'updated_by' - 'submitted_by' - 'reviewed_by' || jsonb_build_object('owner_label', public._song_owner_label(s)),
    'versions', coalesce((select jsonb_agg(to_jsonb(v) order by v.version_number) from public.song_versions v where v.song_id = s.id and (v.status <> 'archived' or r.a.editorial)), '[]'),
    'assets', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'song_version_id', x.song_version_id, 'asset_type', x.asset_type, 'title', x.title,
        'voice_part', x.voice_part, 'file_name', x.file_name, 'mime_type', x.mime_type, 'size_bytes', x.size_bytes, 'access_scope', x.access_scope,
        'copyright_note', x.copyright_note, 'status', x.status, 'removed_reason', x.removed_reason, 'uploaded_by_name', x.uploaded_by_name, 'created_at', x.created_at,
        'is_link', x.asset_type = 'video_link', 'can_open', x.access_scope = 'standard' or v_restricted_ok) order by x.created_at)
      from public.song_assets x where x.song_id = s.id and (x.status = 'active' or r.a.editorial)), '[]'),
    'link', (select to_jsonb(l) from public.choir_song_links l where l.id = r.a.link_id),
    'grants', case when r.a.editorial then coalesce((select jsonb_agg(to_jsonb(g) order by g.grantee_name) from public.song_grants g where g.song_id = s.id and g.status = 'active'), '[]') else '[]'::jsonb end,
    'corrections', coalesce((select jsonb_agg(to_jsonb(c) order by c.created_at desc) from public.song_corrections c
        where c.song_id = s.id and (r.a.editorial or c.choir_id = p_choir)), '[]'),
    'changes', coalesce((select jsonb_agg(to_jsonb(h) order by h.id desc) from (select * from public.song_changes h where h.song_id = s.id order by id desc limit 50) h), '[]'),
    'can', jsonb_build_object(
      'edit', 'songs.edit' = any (r.a.own) and s.status <> 'archived',
      'approve', 'songs.approve' = any (r.a.own),
      'archive', 'songs.archive' = any (r.a.own),
      'upload', 'songs.upload_asset' = any (r.a.own) and s.status <> 'archived',
      'manage_local', p_choir is not null and 'songs.manage_local' = any (v_choir_perms),
      'follow', p_choir is not null and 'songs.manage_local' = any (v_choir_perms) and r.a.link_id is null and s.status = 'published' and r.a.shared,
      'propose', p_choir is not null and 'songs.manage_local' = any (v_choir_perms) and not r.a.editorial and s.status = 'published',
      'open_restricted', v_restricted_ok),
    'two_person_review', coalesce((select value from public.settings where key = 'song_two_person_review'), 'no') = 'yes');
end $$;

-- ---------------------------------------------------------------------------------------
-- Editing songs (owner's people only)
-- ---------------------------------------------------------------------------------------

create function public._song_lists(out categories text[], out seasons text[])
language sql immutable set search_path = '' as $$
  select array['Entrance', 'Kyrie', 'Gloria', 'Responsorial Psalm', 'Gospel Acclamation', 'Offertory', 'Sanctus', 'Memorial Acclamation', 'Agnus Dei',
               'Communion', 'Thanksgiving', 'Recessional', 'Marian', 'Hymn', 'Anthem', 'Carol', 'Praise and Worship', 'Other'],
         array['Any season', 'Advent', 'Christmas', 'Lent', 'Holy Week', 'Easter', 'Pentecost', 'Ordinary Time']
$$;

/** Validated song fields from a JSON patch over the current record. */
create function public._song_fields(p jsonb, cur public.songs) returns public.songs
language plpgsql stable security definer set search_path = '' as $$
declare
  n public.songs := cur;
  l record;
begin
  select * into l from public._song_lists();
  n.title := public._txt(p, 'title', coalesce(cur.title, ''), 200);
  n.alternate_title := public._txt(p, 'alternate_title', coalesce(cur.alternate_title, ''), 200);
  n.composer := public._txt(p, 'composer', coalesce(cur.composer, ''), 150);
  n.arranger := public._txt(p, 'arranger', coalesce(cur.arranger, ''), 150);
  n.lyricist := public._txt(p, 'lyricist', coalesce(cur.lyricist, ''), 150);
  n.language := public._txt(p, 'language', coalesce(cur.language, ''), 40);
  n.category := public._txt(p, 'category', coalesce(cur.category, ''), 60);
  n.season := public._txt(p, 'season', coalesce(cur.season, ''), 40);
  n.occasion := public._txt(p, 'occasion', coalesce(cur.occasion, ''), 120);
  n.key_signature := public._txt(p, 'key_signature', coalesce(cur.key_signature, ''), 20);
  n.tempo := public._txt(p, 'tempo', coalesce(cur.tempo, ''), 40);
  n.meter := public._txt(p, 'meter', coalesce(cur.meter, ''), 20);
  n.arrangement := public._txt(p, 'arrangement', coalesce(cur.arrangement, ''), 60);
  n.licence_reference := public._txt(p, 'licence_reference', coalesce(cur.licence_reference, ''), 300);
  n.source := public._txt(p, 'source', coalesce(cur.source, ''), 300);
  n.copyright_status := public._txt(p, 'copyright_status', coalesce(cur.copyright_status, 'unknown'), 30);
  if p ? 'lyrics' then
    if char_length(coalesce(p ->> 'lyrics', '')) > 30000 then raise exception 'The lyrics are too long.' using errcode = '22023'; end if;
    n.lyrics := coalesce(p ->> 'lyrics', '');
  else
    n.lyrics := coalesce(cur.lyrics, '');
  end if;
  if p ? 'tags' then
    select coalesce(array_agg(distinct left(btrim(t), 40)) filter (where btrim(t) <> ''), '{}') into n.tags from jsonb_array_elements_text(coalesce(p -> 'tags', '[]')) t;
    if cardinality(n.tags) > 20 then raise exception 'At most 20 tags.' using errcode = '22023'; end if;
  else
    n.tags := coalesce(cur.tags, '{}');
  end if;
  if n.title = '' then raise exception 'Please give the song a title.' using errcode = '22023'; end if;
  if n.category <> '' and not (n.category = any (l.categories)) then raise exception 'Choose a category from the list.' using errcode = '22023'; end if;
  if n.season <> '' and not (n.season = any (l.seasons)) then raise exception 'Choose a season from the list.' using errcode = '22023'; end if;
  if n.copyright_status not in ('unknown', 'public_domain', 'licensed', 'permission_granted', 'copyrighted') then raise exception 'Unknown copyright status.' using errcode = '22023'; end if;
  if n.copyright_status in ('licensed', 'permission_granted') and n.licence_reference = '' then
    raise exception 'Give the licence number or say who gave permission.' using errcode = '22023';
  end if;
  n.title_key := public._name_key(n.title);
  return n;
end $$;

/** Sharing beyond the owning choir needs the rights position to be known. */
create function public._song_sharing_rule(p_visibility text, p_copyright text) returns void
language plpgsql immutable set search_path = '' as $$
begin
  if p_visibility <> 'choir' and p_copyright = 'unknown' then
    raise exception 'Record the song''s copyright status before sharing it beyond your own choir.' using errcode = '22023';
  end if;
end $$;

/** Which fields changed, as plain words (lyrics are named, never copied). */
create function public._song_diff(a public.songs, b public.songs) returns jsonb
language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(k, case when k = 'lyrics' then to_jsonb('changed'::text) else nb -> k end), '{}')
  from (select to_jsonb(a) na, to_jsonb(b) nb) j,
       unnest(array['title', 'alternate_title', 'composer', 'arranger', 'lyricist', 'language', 'category', 'season', 'occasion', 'key_signature',
                    'tempo', 'meter', 'arrangement', 'lyrics', 'tags', 'copyright_status', 'licence_reference', 'source', 'visibility']) k
  where na -> k is distinct from nb -> k
$$;

/**
 * Create (p_id null) or edit a song. On create, p_owner is 'choir' | 'organisation' (from a
 * choir) or 'platform' (from the platform catalogue); a likely duplicate among songs the caller
 * can see returns {saved:false, duplicates:[...]} unless p_confirm_duplicate.
 */
create function public.song_save(p_choir uuid, p_id uuid, p jsonb, p_owner text default null, p_confirm_duplicate boolean default false) returns jsonb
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
    perform public._song_need(r.a.own, 'songs.edit');
    if s.status = 'archived' then perform public._invalid('This song is archived. Restore it before editing.'); end if;
    n := public._song_fields(p, s);
    v_vis := coalesce(nullif(p ->> 'visibility', ''), s.visibility);
    if not (v_vis = any (case s.owner_scope when 'platform' then array['platform', 'restricted'] when 'organisation' then array['organisation', 'restricted']
                                                else array['choir', 'organisation', 'restricted'] end)) then
      perform public._invalid('Choose who the song is shared with.');
    end if;
    n.visibility := v_vis;
    -- Widening or narrowing a live song is a publishing decision.
    if v_vis <> s.visibility and s.status = 'published' then perform public._song_need(r.a.own, 'songs.approve'); end if;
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

/** submit | publish | return | archive | restore */
create function public.song_set_status(p_choir uuid, p_id uuid, p_action text, p_note text default '') returns jsonb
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
    perform public._song_need(r.a.own, 'songs.edit');
    if s.status <> 'draft' then perform public._invalid('Only a draft can be sent for review.'); end if;
    update public.songs set status = 'under_review', submitted_by = v_uid, review_note = '' where id = s.id;
    v_status := 'under_review'; v_summary := 'Sent for review';
  elsif p_action = 'publish' then
    perform public._song_need(r.a.own, 'songs.approve');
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
    perform public._song_need(r.a.own, 'songs.approve');
    if s.status <> 'under_review' then perform public._invalid('This song is not under review.'); end if;
    if v_note = '' then perform public._invalid('Say what needs to change.'); end if;
    update public.songs set status = 'draft', review_note = v_note, reviewed_by = v_uid, reviewed_by_name = public._me_name() where id = s.id;
    v_status := 'draft'; v_summary := 'Returned to draft';
  elsif p_action = 'archive' then
    perform public._song_need(r.a.own, 'songs.archive');
    if s.status = 'archived' then perform public._invalid('This song is already archived.'); end if;
    if v_note = '' then perform public._invalid('Give a reason for archiving.'); end if;
    update public.songs set status = 'archived', archived_reason = v_note where id = s.id;
    v_status := 'archived'; v_summary := 'Archived';
  elsif p_action = 'restore' then
    perform public._song_need(r.a.own, 'songs.archive');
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

-- ---------------------------------------------------------------------------------------
-- Restricted sharing
-- ---------------------------------------------------------------------------------------

/** Who a restricted song could be shared with (names only). */
create function public.song_grantee_options(p_choir uuid, p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.a.own, 'songs.approve');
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

create function public.song_grant(p_choir uuid, p_id uuid, p_type text, p_grantee uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v_name text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.a.own, 'songs.approve');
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

create function public.song_revoke_grant(p_choir uuid, p_id uuid, p_grant uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  g public.song_grants;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.a.own, 'songs.approve');
  select * into g from public.song_grants where id = p_grant and song_id = r.s.id and status = 'active';
  if g.id is null then perform public._invalid('Not found.'); end if;
  update public.song_grants set status = 'revoked' where id = g.id;
  perform public._song_change(r.s.id, 'grant_revoked', 'No longer shared with ' || g.grantee_name, r.s.revision);
  perform public._song_audit(r.s, p_choir, 'song.revoke_grant', 'No longer shared with ' || g.grantee_name);
end $$;

-- ---------------------------------------------------------------------------------------
-- Versions and files
-- ---------------------------------------------------------------------------------------

create function public.song_version_save(p_choir uuid, p_id uuid, p_version uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v public.song_versions;
  v_label text; v_status text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.a.own, 'songs.edit');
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

/**
 * Registers a file the caller has just uploaded to song-files/songs/<song>/..., or a video
 * link. The upload itself was already allowed only to the owner's people.
 */
create function public.song_asset_add(p_choir uuid, p_id uuid, p jsonb) returns uuid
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
  perform public._song_need(r.a.own, 'songs.upload_asset');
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

/** Update a file's details and access, or remove it (p_remove). */
create function public.song_asset_update(p_choir uuid, p_id uuid, p_asset uuid, p jsonb, p_remove boolean default false) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  x public.song_assets;
  v_access text;
begin
  select * into r from public._song_reach(p_choir, p_id);
  perform public._song_need(r.a.own, 'songs.upload_asset');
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

/**
 * Permission to open one file, checked every time: the caller must see the song from here,
 * the file must be live (editors may open removed files), and a restricted file needs
 * songs.download_restricted. Restricted openings are audited, refusals too ({denied:true}).
 * Returns the storage path; the caller then has 2 minutes to make a 5-minute signed link.
 */
create function public.song_asset_open(p_choir uuid, p_id uuid, p_asset uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  x public.song_assets;
  v_ok boolean;
begin
  select * into r from public._song_reach(p_choir, p_id);
  select * into x from public.song_assets where id = p_asset and song_id = r.s.id and (status = 'active' or r.a.editorial);
  if x.id is null then perform public._invalid('File not found.'); end if;
  if x.asset_type = 'video_link' then return jsonb_build_object('url', x.external_url); end if;
  if x.access_scope = 'restricted' then
    v_ok := 'songs.download_restricted' = any (r.a.own) or (p_choir is not null and public.has_choir_perm(p_choir, 'songs.download_restricted'));
    perform public._song_audit(r.s, p_choir, 'song.open_restricted_file', coalesce(nullif(x.title, ''), x.file_name), '', case when v_ok then 'success' else 'denied' end);
    if not v_ok then return jsonb_build_object('denied', true); end if;
  end if;
  delete from public.file_open_grants where expires_at < now() - interval '1 hour';
  insert into public.file_open_grants (user_id, bucket, path, expires_at) values (v_uid, 'song-files', x.storage_path, now() + interval '2 minutes');
  return jsonb_build_object('bucket', 'song-files', 'path', x.storage_path, 'file_name', x.file_name, 'mime_type', x.mime_type);
end $$;

-- ---------------------------------------------------------------------------------------
-- The choir's own library (local overlay)
-- ---------------------------------------------------------------------------------------

create function public.song_follow(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into r from public._song_reach(p_choir, p_id);
  if r.a.link_id is not null then perform public._invalid('This song is already in your choir''s library.'); end if;
  if r.s.status <> 'published' or not r.a.shared then perform public._invalid('Only a published song that is shared with your choir can be added to its library.'); end if;
  insert into public.choir_song_links (choir_id, song_id, followed_by_name, preferred_version_id)
  values (p_choir, r.s.id, public._me_name(), (select id from public.song_versions where song_id = r.s.id and status = 'active' order by version_number limit 1));
  perform public._audit('song.follow', 'songs', (select organisation_id from public.choirs where id = p_choir), p_choir, 'song', r.s.id::text, r.s.title, 'Added to the choir''s library');
end $$;

create function public.song_local_save(p_choir uuid, p_id uuid, p jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  l public.choir_song_links;
  v_status text; v_pref uuid; v_tags text[];
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into r from public._song_reach(p_choir, p_id);
  select * into l from public.choir_song_links where id = r.a.link_id;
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

/** The choir has seen the latest changes to a song it follows (clears the "updated" flag). */
create function public.song_mark_seen(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  if p_choir is null or not public.can_see_choir(p_choir) then return; end if;
  update public.choir_song_links set seen_change_at = now() where choir_id = p_choir and song_id = p_id;
end $$;

create function public.song_unfollow(p_choir uuid, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  l public.choir_song_links;
  v_title text;
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into l from public.choir_song_links where choir_id = p_choir and song_id = p_id;
  if l.id is null then perform public._invalid('This song is not in your choir''s library.'); end if;
  delete from public.choir_song_links where id = l.id;
  select title into v_title from public.songs where id = p_id;
  perform public._audit('song.unfollow', 'songs', (select organisation_id from public.choirs where id = p_choir), p_choir, 'song', p_id::text, v_title, 'Removed from the choir''s library');
end $$;

-- ---------------------------------------------------------------------------------------
-- Corrections
-- ---------------------------------------------------------------------------------------

create function public.song_propose(p_choir uuid, p_id uuid, p_message text, p_changes jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  r record;
  v_changes jsonb;
  v_id uuid;
begin
  if p_choir is null or not public.has_choir_perm(p_choir, 'songs.manage_local') then perform public._deny(); end if;
  select * into r from public._song_reach(p_choir, p_id);
  if r.a.editorial then perform public._invalid('Your choir owns this song: edit it directly.'); end if;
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

/** accept | decline (the owner's approvers) | withdraw (the proposing choir). */
create function public.song_correction_decide(p_choir uuid, p_id uuid, p_correction uuid, p_decision text, p_note text default '') returns jsonb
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
  perform public._song_need(r.a.own, 'songs.approve');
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

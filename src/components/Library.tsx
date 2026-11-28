// The shared music library, seen from a choir (choirId) or the platform catalogue (choirId null).
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { rpc } from '../lib/api'
import { fmtDate, fmtDateTime, statusLabel } from '../lib/format'
import { supabase } from '../lib/supabase'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from './ui'

export const CATEGORIES = ['Entrance', 'Kyrie', 'Gloria', 'Responsorial Psalm', 'Gospel Acclamation', 'Offertory', 'Sanctus', 'Memorial Acclamation', 'Agnus Dei', 'Communion', 'Thanksgiving', 'Recessional', 'Marian', 'Hymn', 'Anthem', 'Carol', 'Praise and Worship', 'Other']
export const SEASONS = ['Any season', 'Advent', 'Christmas', 'Lent', 'Holy Week', 'Easter', 'Pentecost', 'Ordinary Time']
export const LANGUAGES = ['English', 'Twi', 'Ga', 'Ewe', 'Fante', 'Dagbani', 'Hausa', 'Latin', 'French', 'Other']
const COPYRIGHT: Record<string, string> = { unknown: 'Not known yet', public_domain: 'Public domain', licensed: 'Licensed', permission_granted: 'Permission granted', copyrighted: 'Copyrighted (own use only)' }
const LOCAL: Record<string, string> = { proposed: 'Proposed', learning: 'Learning', repertoire: 'In repertoire', retired: 'Retired' }
const SHARED: Record<string, string> = { platform: 'All choirs', organisation: 'All choirs in the organisation', choir: 'Our choir only', restricted: 'Only those named' }
const VIS_FOR: Record<string, string[]> = { platform: ['platform', 'restricted'], organisation: ['organisation', 'restricted'], choir: ['choir', 'organisation', 'restricted'] }
const TYPES: Record<string, string> = { score: 'Score', audio: 'Audio', document: 'Document', video_link: 'Video link' }

type Row = {
  id: string; title: string; alternate_title: string; composer: string; arranger: string; language: string; category: string; season: string; tags: string[]
  status: string; visibility: string; owner_scope: string; owner_label: string; has_lyrics: boolean; editorial: boolean; followed: boolean
  local_status: string | null; updated_since_seen: boolean; open_corrections: number
}
type Options = { owners: { scope: string; label: string }[]; two_person_review: boolean; can: { create: boolean; manage_local: boolean; editorial: boolean } }
type Song = Record<string, any> & { id: string; title: string; status: string; visibility: string; owner_scope: string; owner_label: string; revision: number; tags: string[] }
type Version = { id: string; version_number: number; version_label: string; language: string; arrangement: string; version_notes: string; status: string }
type Asset = { id: string; song_version_id: string; asset_type: string; title: string; voice_part: string; file_name: string; size_bytes: number; access_scope: string; copyright_note: string; status: string; removed_reason: string; uploaded_by_name: string; created_at: string; is_link: boolean; can_open: boolean }
type LinkRow = { id: string; local_status: string; local_category: string; preferred_version_id: string | null; local_notes: string; local_tags: string[] }
type Correction = { id: string; choir_id: string; choir_name: string; proposed_by_name: string; message: string; changes: Record<string, string>; status: string; decided_by_name: string; decision_note: string; created_at: string }
type Grant = { id: string; grantee_type: string; grantee_name: string }
type Change = { id: number; kind: string; summary: string; revision: number; actor_name: string; at: string }
type SongData = {
  song: Song; versions: Version[]; assets: Asset[]; link: LinkRow | null; grants: Grant[]; corrections: Correction[]; changes: Change[]; two_person_review: boolean
  can: { edit: boolean; approve: boolean; archive: boolean; upload: boolean; manage_local: boolean; follow: boolean; propose: boolean; open_restricted: boolean }
}

const opts = (list: string[], empty = 'Any') => [{ value: '', label: empty }, ...list.map((v) => ({ value: v, label: v }))]

// ---------------------------------------------------------------------------------------
export function LibraryPage({ choirId, base }: { choirId: string | null; base: string }) {
  const options = useQuery({ queryKey: ['lib-options', choirId], queryFn: () => rpc<Options>('library_options', { p_choir: choirId }) })
  const [tab, setTab] = useState<'library' | 'catalogue' | 'editing'>(choirId ? 'library' : 'catalogue')
  const list = useQuery({ queryKey: ['lib', choirId, tab], queryFn: () => rpc<Row[]>('library_list', { p_choir: choirId, p_tab: tab }) })
  const [q, setQ] = useState('')
  const [category, setCategory] = useState('')
  const [season, setSeason] = useState('')
  const [adding, setAdding] = useState(false)
  const rows = useMemo(() => {
    const t = q.trim().toLowerCase()
    return (list.data ?? []).filter((r) => (!category || r.category === category) && (!season || r.season === season)
      && (!t || [r.title, r.alternate_title, r.composer, r.arranger, ...(r.tags ?? [])].some((v) => (v ?? '').toLowerCase().includes(t))))
  }, [list.data, q, category, season])
  const o = options.data
  const tabs: { value: 'library' | 'catalogue' | 'editing'; label: string }[] = []
  if (choirId) tabs.push({ value: 'library', label: 'Our library' })
  tabs.push({ value: 'catalogue', label: choirId ? 'Catalogue' : 'Published' })
  if (o?.can.editorial) tabs.push({ value: 'editing', label: 'Drafts and review' })

  return (
    <>
      <PageHeader eyebrow={choirId ? 'Choir' : 'Platform'} title={choirId ? 'Music library' : 'Shared song catalogue'}
        subtitle={choirId ? 'Our own songs and the songs we follow. The catalogue holds everything shared with us.' : 'Songs every choir can find and follow.'}
        actions={o?.can.create && <Button onClick={() => setAdding(true)}>Add song</Button>} />
      <ErrorNote error={options.error} />
      <Tabs value={tab} onChange={setTab} tabs={tabs} />
      <Card>
        <div className="mb-4 grid gap-3 sm:grid-cols-3">
          <TextInput label="Search" placeholder="Title, composer, tag" value={q} onChange={(e) => setQ(e.target.value)} />
          <Select label="Category" value={category} onChange={(e) => setCategory(e.target.value)} options={opts(CATEGORIES)} />
          <Select label="Season" value={season} onChange={(e) => setSeason(e.target.value)} options={opts(SEASONS)} />
        </div>
        <ErrorNote error={list.error} />
        {list.isLoading ? <Loading /> : !rows.length ? (
          <EmptyState title={list.data?.length ? 'No songs match' : tab === 'library' ? 'Your library is empty' : 'Nothing here yet'}>
            {tab === 'library' && !list.data?.length ? 'Find songs in the Catalogue and add them to your library, or add your own.' : ''}
          </EmptyState>
        ) : (
          <Table head={['Song', 'Category', 'Owner', tab === 'library' ? 'Our status' : 'Status']}>
            {rows.map((r) => (
              <tr key={r.id}>
                <Td>
                  <Link to={`${base}/${r.id}`} className="font-semibold hover:text-accent">{r.title}</Link>
                  {r.updated_since_seen && <Badge tone="suspended">Updated</Badge>}
                  {r.open_corrections > 0 && <Badge tone="suspended">{r.open_corrections} correction{r.open_corrections > 1 ? 's' : ''}</Badge>}
                  <span className="block text-xs text-night/55">{[r.composer, r.language].filter(Boolean).join(' · ')}</span>
                </Td>
                <Td>{r.category || '—'}{r.season && r.season !== 'Any season' && <span className="block text-xs text-night/55">{r.season}</span>}</Td>
                <Td className="text-night/70">{r.owner_label}</Td>
                <Td>{tab === 'library' && r.local_status ? <Badge>{LOCAL[r.local_status]}</Badge> : <StatusBadge status={r.status} />}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={adding} onClose={() => setAdding(false)} title="Add song" wide>
        {adding && o && <SongForm choirId={choirId} owners={o.owners} base={base} onDone={() => setAdding(false)} />}
      </Modal>
    </>
  )
}

function SongForm({ choirId, owners, song, base, onDone }: { choirId: string | null; owners?: { scope: string; label: string }[]; song?: Song; base: string; onDone: () => void }) {
  const qc = useQueryClient()
  const nav = useNavigate()
  const [owner, setOwner] = useState(owners?.[0]?.scope ?? song?.owner_scope ?? 'choir')
  const [f, setF] = useState<Record<string, string>>(() => {
    const keys = ['title', 'alternate_title', 'composer', 'arranger', 'lyricist', 'language', 'category', 'season', 'occasion', 'key_signature', 'tempo', 'meter', 'arrangement', 'lyrics', 'copyright_status', 'licence_reference', 'source', 'visibility']
    const o: Record<string, string> = {}
    for (const k of keys) o[k] = (song?.[k] as string) ?? ''
    o.copyright_status ||= 'unknown'
    o.tags = (song?.tags ?? []).join(', ')
    return o
  })
  const [dups, setDups] = useState<{ id: string; title: string; composer: string; owner_label: string; status: string }[] | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))
  const visOptions = VIS_FOR[song?.owner_scope ?? owner]
  const vis = f.visibility || visOptions[0]

  const save = async (confirm = false) => {
    setBusy(true); setError(null)
    try {
      const p: Record<string, unknown> = { ...f, visibility: vis, tags: f.tags.split(',').map((t) => t.trim()).filter(Boolean) }
      const r = await rpc<{ saved: boolean; id?: string; duplicates?: typeof dups }>('song_save', { p_choir: choirId, p_id: song?.id ?? null, p, p_owner: song ? null : owner, p_confirm_duplicate: confirm })
      if (!r.saved) return setDups(r.duplicates ?? [])
      qc.invalidateQueries({ queryKey: ['lib', choirId] })
      qc.invalidateQueries({ queryKey: ['song', choirId, song?.id] })
      onDone()
      if (!song && r.id) nav(`${base}/${r.id}`)
    } catch (e) { setError(e) } finally { setBusy(false) }
  }

  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); save(false) }}>
      {!song && owners && owners.length > 1 && (
        <Select label="Whose song is it?" value={owner} onChange={(e) => { setOwner(e.target.value); set('visibility', '') }} options={owners.map((o) => ({ value: o.scope, label: o.label }))} hint="Only the owner's officers can edit it later." />
      )}
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Title" required maxLength={200} value={f.title} onChange={(e) => set('title', e.target.value)} />
        <TextInput label="Alternative title" maxLength={200} value={f.alternate_title} onChange={(e) => set('alternate_title', e.target.value)} />
        <TextInput label="Composer" maxLength={150} value={f.composer} onChange={(e) => set('composer', e.target.value)} />
        <TextInput label="Arranger" maxLength={150} value={f.arranger} onChange={(e) => set('arranger', e.target.value)} />
        <TextInput label="Lyricist" maxLength={150} value={f.lyricist} onChange={(e) => set('lyricist', e.target.value)} />
        <Select label="Language" value={f.language} onChange={(e) => set('language', e.target.value)} options={opts(LANGUAGES.includes(f.language) || !f.language ? LANGUAGES : [f.language, ...LANGUAGES], 'Not stated')} />
        <Select label="Category" value={f.category} onChange={(e) => set('category', e.target.value)} options={opts(CATEGORIES, 'Not stated')} />
        <Select label="Season" value={f.season} onChange={(e) => set('season', e.target.value)} options={opts(SEASONS, 'Not stated')} />
        <TextInput label="Occasion" maxLength={120} value={f.occasion} onChange={(e) => set('occasion', e.target.value)} placeholder="e.g. Weddings" />
        <TextInput label="Arrangement" maxLength={60} value={f.arrangement} onChange={(e) => set('arrangement', e.target.value)} placeholder="e.g. SATB" />
        <TextInput label="Key" maxLength={20} value={f.key_signature} onChange={(e) => set('key_signature', e.target.value)} />
        <TextInput label="Tempo" maxLength={40} value={f.tempo} onChange={(e) => set('tempo', e.target.value)} />
        <TextInput label="Time signature" maxLength={20} value={f.meter} onChange={(e) => set('meter', e.target.value)} />
        <TextInput label="Tags (comma separated)" value={f.tags} onChange={(e) => set('tags', e.target.value)} />
        <TextArea className="sm:col-span-2" label="Lyrics" rows={6} maxLength={30000} value={f.lyrics} onChange={(e) => set('lyrics', e.target.value)} />
      </div>
      <fieldset className="grid gap-4 rounded-lg border border-night/10 p-4 sm:grid-cols-2">
        <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">Rights and sharing</legend>
        <Select label="Copyright" value={f.copyright_status} onChange={(e) => set('copyright_status', e.target.value)} options={Object.entries(COPYRIGHT).map(([value, label]) => ({ value, label }))} />
        <TextInput label="Licence or permission reference" maxLength={300} value={f.licence_reference} onChange={(e) => set('licence_reference', e.target.value)} hint="Needed when licensed or permission was granted." />
        <TextInput label="Source" maxLength={300} value={f.source} onChange={(e) => set('source', e.target.value)} placeholder="e.g. Catholic Hymnal Ghana, no. 285" />
        <Select label="Shared with (once published)" value={vis} onChange={(e) => set('visibility', e.target.value)} options={visOptions.map((v) => ({ value: v, label: SHARED[v] }))}
          hint={vis !== 'choir' ? 'Sharing beyond the owning choir needs the copyright status recorded.' : undefined} />
      </fieldset>
      {dups && (
        <Notice tone="warn">
          This song may already be in the library:
          <ul className="mt-2 space-y-1">{dups.map((d) => <li key={d.id}><Link className="font-semibold underline" to={`${base}/${d.id}`}>{d.title}</Link> {d.composer && `· ${d.composer}`} · {d.owner_label} · {statusLabel(d.status)}</li>)}</ul>
          <div className="mt-3 flex gap-2"><Button size="sm" variant="secondary" onClick={() => setDups(null)}>Go back</Button><Button size="sm" busy={busy} onClick={() => save(true)}>Add anyway</Button></div>
        </Notice>
      )}
      <ErrorNote error={error} />
      {!dups && <div className="flex justify-end"><Button type="submit" busy={busy}>{song ? 'Save changes' : 'Create draft'}</Button></div>}
    </form>
  )
}

// ---------------------------------------------------------------------------------------
export function SongPage({ choirId, base }: { choirId: string | null; base: string }) {
  const { songId = '' } = useParams()
  const qc = useQueryClient()
  const key = ['song', choirId, songId]
  const data = useQuery({
    queryKey: key,
    queryFn: async () => {
      const d = await rpc<SongData>('song_get', { p_choir: choirId, p_id: songId })
      if (choirId && d.link) rpc('song_mark_seen', { p_choir: choirId, p_id: songId }).then(() => qc.invalidateQueries({ queryKey: ['lib', choirId] }))
      return d
    },
  })
  const reload = () => { qc.invalidateQueries({ queryKey: key }); qc.invalidateQueries({ queryKey: ['lib', choirId] }) }
  const [editing, setEditing] = useState(false)
  const [statusAction, setStatusAction] = useState<string | null>(null)
  const [proposing, setProposing] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const act = async (fn: string, args: Record<string, unknown>) => {
    setError(null)
    try { await rpc(fn, { p_choir: choirId, p_id: songId, ...args }); reload() } catch (e) { setError(e) }
  }

  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const d = data.data!
  const s = d.song
  const ownerSide = d.can.edit || d.can.approve || d.can.archive || d.can.upload

  return (
    <>
      <Link to={base} className="text-sm font-semibold text-night/60 hover:text-night">← Library</Link>
      <PageHeader title={s.title}
        subtitle={<>{[s.composer, s.arranger && `arr. ${s.arranger}`].filter(Boolean).join(' · ') || 'Composer not stated'} · <StatusBadge status={s.status} /> · {s.owner_label} · {SHARED[s.visibility]}</>}
        actions={<>
          {d.can.follow && <Button onClick={() => act('song_follow', {})}>Add to our library</Button>}
          {d.link && d.can.manage_local && <Button variant="ghost" onClick={() => { if (confirm('Remove this song from your choir\'s library? Your notes for it are deleted.')) act('song_unfollow', {}) }}>Remove from our library</Button>}
          {d.can.propose && <Button variant="secondary" onClick={() => setProposing(true)}>Propose a correction</Button>}
          {d.can.edit && <Button variant="secondary" onClick={() => setEditing(true)}>Edit</Button>}
          {d.can.edit && s.status === 'draft' && <Button variant="secondary" onClick={() => act('song_set_status', { p_action: 'submit', p_note: '' })}>Send for review</Button>}
          {d.can.approve && ['draft', 'under_review'].includes(s.status) && <Button onClick={() => setStatusAction('publish')}>Publish</Button>}
          {d.can.approve && s.status === 'under_review' && <Button variant="secondary" onClick={() => setStatusAction('return')}>Return to draft</Button>}
          {d.can.archive && s.status !== 'archived' && <Button variant="ghost" onClick={() => setStatusAction('archive')}>Archive</Button>}
          {d.can.archive && s.status === 'archived' && <Button onClick={() => act('song_set_status', { p_action: 'restore', p_note: '' })}>Restore</Button>}
        </>} />
      <ErrorNote error={error} className="mb-4" />
      {s.status === 'archived' && <div className="mb-4"><Notice tone="warn">Archived{s.archived_reason ? `: ${s.archived_reason}` : ''}.</Notice></div>}
      {s.review_note && ['draft', 'under_review'].includes(s.status) && <div className="mb-4"><Notice>Review note from {s.reviewed_by_name || 'a reviewer'}: "{s.review_note}"</Notice></div>}
      {ownerSide && d.two_person_review && ['draft', 'under_review'].includes(s.status) && <div className="mb-4"><Notice>Songs need a second person to publish: whoever wrote or last edited this song cannot publish it.</Notice></div>}

      <div className="grid gap-6 lg:grid-cols-3">
        <div className="grid gap-6 lg:col-span-2">
          <Card title="Details">
            <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
              {s.alternate_title && <><dt className="text-night/60">Also known as</dt><dd>{s.alternate_title}</dd></>}
              {s.lyricist && <><dt className="text-night/60">Lyricist</dt><dd>{s.lyricist}</dd></>}
              <dt className="text-night/60">Category</dt><dd>{s.category || '—'}{s.season ? ` · ${s.season}` : ''}{s.occasion ? ` · ${s.occasion}` : ''}</dd>
              <dt className="text-night/60">Language</dt><dd>{s.language || '—'}</dd>
              <dt className="text-night/60">Music</dt><dd>{[s.arrangement, s.key_signature && `Key ${s.key_signature}`, s.meter, s.tempo].filter(Boolean).join(' · ') || '—'}</dd>
              <dt className="text-night/60">Copyright</dt><dd>{COPYRIGHT[s.copyright_status]}{s.licence_reference ? ` (${s.licence_reference})` : ''}</dd>
              {s.source && <><dt className="text-night/60">Source</dt><dd>{s.source}</dd></>}
              {s.tags?.length > 0 && <><dt className="text-night/60">Tags</dt><dd className="flex flex-wrap gap-1">{s.tags.map((t: string) => <Badge key={t}>{t}</Badge>)}</dd></>}
              <dt className="text-night/60">Revision</dt><dd>{s.revision}{s.published_at ? ` · published ${fmtDate(s.published_at)}` : ''}</dd>
            </dl>
          </Card>
          {s.lyrics && <Card title="Lyrics"><p className="whitespace-pre-line text-sm leading-relaxed">{s.lyrics}</p></Card>}
          <Files d={d} choirId={choirId} reload={reload} />
        </div>
        <div className="grid content-start gap-6">
          {d.link && <OurNotes d={d} choirId={choirId!} reload={reload} />}
          {(d.grants.length > 0 || (d.can.approve && s.visibility === 'restricted')) && <Sharing d={d} choirId={choirId} reload={reload} />}
          {d.corrections.length > 0 && <Corrections d={d} choirId={choirId} reload={reload} />}
          <Card title="History">
            <ul className="space-y-2 text-sm">
              {d.changes.map((c) => <li key={c.id}><span>{c.summary}</span><span className="block text-xs text-night/55">{c.actor_name} · {fmtDateTime(c.at)}</span></li>)}
            </ul>
          </Card>
        </div>
      </div>

      <Modal open={editing} onClose={() => setEditing(false)} title="Edit song" wide>
        {editing && <SongForm choirId={choirId} song={s} base={base} onDone={() => { setEditing(false); reload() }} />}
      </Modal>
      <ReasonModal open={!!statusAction} onClose={() => setStatusAction(null)}
        title={statusAction === 'publish' ? 'Publish this song' : statusAction === 'return' ? 'Return to draft' : 'Archive this song'}
        body={statusAction === 'publish' ? `It becomes visible to: ${SHARED[s.visibility].toLowerCase()}.` : statusAction === 'archive' ? 'It leaves the catalogue. Choirs that follow it can still read it. Nothing is deleted.' : 'The writer sees your note.'}
        confirmLabel={statusAction === 'publish' ? 'Publish' : statusAction === 'return' ? 'Return' : 'Archive'} danger={statusAction === 'archive'}
        requireReason={statusAction !== 'publish'}
        onConfirm={async (note) => { await rpc('song_set_status', { p_choir: choirId, p_id: songId, p_action: statusAction, p_note: note }); reload() }} />
      <Modal open={proposing} onClose={() => setProposing(false)} title="Propose a correction" wide>
        {proposing && <ProposeForm song={s} choirId={choirId!} onDone={() => { setProposing(false); reload() }} />}
      </Modal>
    </>
  )
}

async function sha256(file: File) {
  const buf = await crypto.subtle.digest('SHA-256', await file.arrayBuffer())
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('')
}
const sizeLabel = (n: number) => (n > 1048576 ? `${(n / 1048576).toFixed(1)} MB` : n > 1024 ? `${Math.round(n / 1024)} KB` : n ? `${n} B` : '')

function Files({ d, choirId, reload }: { d: SongData; choirId: string | null; reload: () => void }) {
  const [adding, setAdding] = useState<string | null>(null)
  const [versionEdit, setVersionEdit] = useState<Version | 'new' | null>(null)
  const [editAsset, setEditAsset] = useState<Asset | null>(null)
  const [error, setError] = useState<unknown>(null)
  const preferred = d.link?.preferred_version_id

  const open = async (a: Asset) => {
    setError(null)
    try {
      const r = await rpc<{ url?: string; denied?: boolean; bucket?: string; path?: string }>('song_asset_open', { p_choir: choirId, p_id: d.song.id, p_asset: a.id })
      if (r.denied) throw new Error('This file is restricted. Ask your Music Director.')
      if (r.url) return void window.open(r.url, '_blank', 'noopener')
      const { data, error } = await supabase.storage.from(r.bucket!).createSignedUrl(r.path!, 300, { download: a.asset_type === 'document' ? a.file_name : undefined })
      if (error || !data) throw new Error('The file could not be opened. Try again.')
      window.open(data.signedUrl, '_blank', 'noopener')
    } catch (e) { setError(e) }
  }

  return (
    <Card title="Versions and files" actions={d.can.edit && <Button size="sm" variant="secondary" onClick={() => setVersionEdit('new')}>Add version</Button>}>
      <ErrorNote error={error} className="mb-3" />
      <div className="space-y-5">
        {d.versions.map((v) => {
          const assets = d.assets.filter((a) => a.song_version_id === v.id)
          return (
            <div key={v.id} className={v.status !== 'active' ? 'opacity-60' : ''}>
              <div className="flex flex-wrap items-center justify-between gap-2 border-b border-night/10 pb-1">
                <p className="font-semibold">{v.version_label} {v.status !== 'active' && <Badge tone="inactive">{statusLabel(v.status)}</Badge>} {preferred === v.id && <Badge tone="active">Our version</Badge>}
                  <span className="ml-1 text-xs font-normal text-night/55">{[v.arrangement, v.language].filter(Boolean).join(' · ')}</span></p>
                <div className="flex gap-1">
                  {d.can.edit && <Button size="sm" variant="ghost" onClick={() => setVersionEdit(v)}>Edit</Button>}
                  {d.can.upload && v.status !== 'archived' && <Button size="sm" variant="secondary" onClick={() => setAdding(v.id)}>Add file</Button>}
                </div>
              </div>
              {v.version_notes && <p className="mt-1 text-xs text-night/60">{v.version_notes}</p>}
              <ul className="mt-2 space-y-2">
                {assets.length ? assets.map((a) => (
                  <li key={a.id} className={`flex flex-wrap items-center justify-between gap-2 text-sm ${a.status === 'removed' ? 'opacity-50' : ''}`}>
                    <span>
                      <strong>{a.title || a.file_name}</strong> <Badge>{TYPES[a.asset_type]}</Badge> {a.access_scope === 'restricted' && <Badge tone="denied">Restricted</Badge>} {a.status === 'removed' && <Badge tone="inactive">Removed</Badge>}
                      <span className="block text-xs text-night/55">{[a.voice_part, sizeLabel(a.size_bytes), a.copyright_note, `added by ${a.uploaded_by_name}`].filter(Boolean).join(' · ')}</span>
                    </span>
                    <span className="flex gap-1">
                      {a.can_open ? <Button size="sm" variant="secondary" onClick={() => open(a)}>{a.is_link ? 'Watch' : 'Open'}</Button> : <span className="text-xs text-night/55">Restricted</span>}
                      {d.can.upload && a.status === 'active' && <Button size="sm" variant="ghost" onClick={() => setEditAsset(a)}>Edit</Button>}
                    </span>
                  </li>
                )) : <li className="text-sm text-night/55">No files yet.</li>}
              </ul>
            </div>
          )
        })}
      </div>
      <Modal open={!!adding} onClose={() => setAdding(null)} title="Add a file or link">
        {adding && <AddFile songId={d.song.id} versionId={adding} choirId={choirId} onDone={() => { setAdding(null); reload() }} />}
      </Modal>
      <Modal open={!!versionEdit} onClose={() => setVersionEdit(null)} title={versionEdit === 'new' ? 'Add version' : 'Edit version'}>
        {versionEdit && <VersionForm songId={d.song.id} choirId={choirId} version={versionEdit === 'new' ? null : versionEdit} onDone={() => { setVersionEdit(null); reload() }} />}
      </Modal>
      <Modal open={!!editAsset} onClose={() => setEditAsset(null)} title="Edit file">
        {editAsset && <AssetForm songId={d.song.id} choirId={choirId} asset={editAsset} onDone={() => { setEditAsset(null); reload() }} />}
      </Modal>
    </Card>
  )
}

function AddFile({ songId, versionId, choirId, onDone }: { songId: string; versionId: string; choirId: string | null; onDone: () => void }) {
  const [type, setType] = useState('score')
  const [file, setFile] = useState<File | null>(null)
  const [title, setTitle] = useState('')
  const [voice, setVoice] = useState('')
  const [url, setUrl] = useState('')
  const [restricted, setRestricted] = useState(false)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        const p: Record<string, unknown> = { song_version_id: versionId, asset_type: type, title, voice_part: voice, access_scope: restricted ? 'restricted' : 'standard', copyright_note: note }
        if (type === 'video_link') p.external_url = url
        else {
          if (!file) throw new Error('Choose a file.')
          if (file.size > 25 * 1024 * 1024) throw new Error('Files can be at most 25 MB.')
          const safe = file.name.replace(/[^A-Za-z0-9._-]+/g, '-').slice(-80)
          const path = `songs/${songId}/${crypto.randomUUID()}-${safe}`
          const { error: upErr } = await supabase.storage.from('song-files').upload(path, file, { contentType: file.type || undefined, upsert: false })
          if (upErr) throw new Error(/mime|type/i.test(upErr.message) ? 'This kind of file is not accepted. Use PDF, MP3, M4A, WAV, Word or MusicXML.' : upErr.message)
          Object.assign(p, { storage_path: path, file_name: file.name, checksum: await sha256(file) })
        }
        await rpc('song_asset_add', { p_choir: choirId, p_id: songId, p })
        onDone()
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <Select label="Kind" value={type} onChange={(e) => setType(e.target.value)} options={Object.entries(TYPES).map(([value, label]) => ({ value, label }))} />
      {type === 'video_link'
        ? <TextInput label="Link" type="url" required placeholder="https://www.youtube.com/watch?v=…" value={url} onChange={(e) => setUrl(e.target.value)} />
        : <div className="flex flex-col gap-1"><span className="text-sm font-semibold">File</span><input type="file" required className="block w-full max-w-full text-sm file:mr-3 file:rounded-lg file:border-0 file:bg-night file:px-3 file:py-2 file:text-paper" accept={type === 'audio' ? 'audio/*' : type === 'score' ? '.pdf,.png,.jpg,.jpeg,.musicxml,.xml' : '.pdf,.doc,.docx,.txt'} onChange={(e) => setFile(e.target.files?.[0] ?? null)} /><span className="text-xs text-night/60">Up to 25 MB.</span></div>}
      <TextInput label={type === 'video_link' ? 'Title' : 'Title (optional)'} required={type === 'video_link'} maxLength={120} value={title} onChange={(e) => setTitle(e.target.value)} />
      <TextInput label="Voice part (optional)" maxLength={40} value={voice} onChange={(e) => setVoice(e.target.value)} placeholder="e.g. Tenor" />
      <TextInput label="Copyright note (optional)" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
      <Checkbox label="Restricted" hint="Only people allowed to open restricted files can open it; every opening is recorded." checked={restricted} onChange={setRestricted} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Add</Button></div>
    </form>
  )
}

function AssetForm({ songId, choirId, asset, onDone }: { songId: string; choirId: string | null; asset: Asset; onDone: () => void }) {
  const [title, setTitle] = useState(asset.title)
  const [voice, setVoice] = useState(asset.voice_part)
  const [note, setNote] = useState(asset.copyright_note)
  const [restricted, setRestricted] = useState(asset.access_scope === 'restricted')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const call = async (remove: boolean) => {
    setBusy(true); setError(null)
    try {
      let p: Record<string, unknown> = { title, voice_part: voice, copyright_note: note, access_scope: restricted ? 'restricted' : 'standard' }
      if (remove) {
        const reason = prompt('Why is this file being removed? (It stays in the history.)')
        if (reason === null) return
        p = { reason }
      }
      await rpc('song_asset_update', { p_choir: choirId, p_id: songId, p_asset: asset.id, p, p_remove: remove })
      onDone()
    } catch (e) { setError(e) } finally { setBusy(false) }
  }
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); call(false) }}>
      <TextInput label="Title" maxLength={120} value={title} onChange={(e) => setTitle(e.target.value)} />
      <TextInput label="Voice part" maxLength={40} value={voice} onChange={(e) => setVoice(e.target.value)} />
      <TextInput label="Copyright note" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} />
      <Checkbox label="Restricted" checked={restricted} onChange={setRestricted} />
      <ErrorNote error={error} />
      <div className="flex justify-between"><Button variant="ghost" busy={busy} onClick={() => call(true)}>Remove file</Button><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

function VersionForm({ songId, choirId, version, onDone }: { songId: string; choirId: string | null; version: Version | null; onDone: () => void }) {
  const [label, setLabel] = useState(version?.version_label ?? '')
  const [arrangement, setArrangement] = useState(version?.arrangement ?? '')
  const [language, setLanguage] = useState(version?.language ?? '')
  const [notes, setNotes] = useState(version?.version_notes ?? '')
  const [status, setStatus] = useState(version?.status ?? 'active')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('song_version_save', { p_choir: choirId, p_id: songId, p_version: version?.id ?? null, p: { version_label: label, arrangement, language, version_notes: notes, status } }); onDone() }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label="Label" required maxLength={80} value={label} onChange={(e) => setLabel(e.target.value)} placeholder="e.g. SATB, 2024 edition" />
      <TextInput label="Arrangement" maxLength={60} value={arrangement} onChange={(e) => setArrangement(e.target.value)} />
      <TextInput label="Language" maxLength={40} value={language} onChange={(e) => setLanguage(e.target.value)} />
      <TextArea label="Notes" maxLength={1000} value={notes} onChange={(e) => setNotes(e.target.value)} />
      {version && <Select label="Status" value={status} onChange={(e) => setStatus(e.target.value)} options={[{ value: 'active', label: 'Active' }, { value: 'superseded', label: 'Superseded' }, { value: 'archived', label: 'Archived' }]} />}
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

function OurNotes({ d, choirId, reload }: { d: SongData; choirId: string; reload: () => void }) {
  const l = d.link!
  const [status, setStatus] = useState(l.local_status)
  const [category, setCategory] = useState(l.local_category)
  const [pref, setPref] = useState(l.preferred_version_id ?? '')
  const [notes, setNotes] = useState(l.local_notes)
  const [tags, setTags] = useState((l.local_tags ?? []).join(', '))
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const edit = d.can.manage_local
  return (
    <Card title="Our choir's notes">
      <form className="flex flex-col gap-3" onSubmit={async (e) => {
        e.preventDefault(); setBusy(true); setError(null); setSaved(false)
        try { await rpc('song_local_save', { p_choir: choirId, p_id: d.song.id, p: { local_status: status, local_category: category, preferred_version_id: pref, local_notes: notes, local_tags: tags.split(',').map((t) => t.trim()).filter(Boolean) } }); setSaved(true); reload() }
        catch (err) { setError(err) } finally { setBusy(false) }
      }}>
        <fieldset disabled={!edit} className="contents">
          <Select label="Status" value={status} onChange={(e) => setStatus(e.target.value)} options={Object.entries(LOCAL).map(([value, label]) => ({ value, label }))} />
          <Select label="Our version" value={pref} onChange={(e) => setPref(e.target.value)} options={[{ value: '', label: 'Not chosen' }, ...d.versions.filter((v) => v.status !== 'archived').map((v) => ({ value: v.id, label: v.version_label }))]} />
          <Select label="Our category" value={category} onChange={(e) => setCategory(e.target.value)} options={opts(CATEGORIES, 'Same as the song')} />
          <TextArea label="Notes" rows={4} maxLength={3000} value={notes} onChange={(e) => setNotes(e.target.value)} hint="Only your choir sees these. They never change the song itself." />
          <TextInput label="Our tags" value={tags} onChange={(e) => setTags(e.target.value)} />
        </fieldset>
        <ErrorNote error={error} />
        {saved && <Notice tone="success">Saved.</Notice>}
        {edit && <div><Button type="submit" size="sm" busy={busy}>Save</Button></div>}
      </form>
    </Card>
  )
}

function Sharing({ d, choirId, reload }: { d: SongData; choirId: string | null; reload: () => void }) {
  const [adding, setAdding] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <Card title="Shared with" actions={d.can.approve && d.song.visibility === 'restricted' && <Button size="sm" variant="secondary" onClick={() => setAdding(true)}>Share</Button>}>
      <ErrorNote error={error} />
      <ul className="space-y-2 text-sm">
        {d.grants.length ? d.grants.map((g) => (
          <li key={g.id} className="flex items-center justify-between gap-2">
            <span>{g.grantee_name} <span className="text-xs text-night/55">({g.grantee_type})</span></span>
            {d.can.approve && <Button size="sm" variant="ghost" onClick={async () => { try { await rpc('song_revoke_grant', { p_choir: choirId, p_id: d.song.id, p_grant: g.id }); reload() } catch (e) { setError(e) } }}>Stop sharing</Button>}
          </li>
        )) : <li className="text-night/55">Only the owner so far.</li>}
      </ul>
      <Modal open={adding} onClose={() => setAdding(false)} title="Share this song">
        {adding && <GrantForm d={d} choirId={choirId} onDone={() => { setAdding(false); reload() }} />}
      </Modal>
    </Card>
  )
}

function GrantForm({ d, choirId, onDone }: { d: SongData; choirId: string | null; onDone: () => void }) {
  const options = useQuery({ queryKey: ['grantees', d.song.id], queryFn: () => rpc<{ organisations: { id: string; name: string }[]; choirs: { id: string; name: string }[] }>('song_grantee_options', { p_choir: choirId, p_id: d.song.id }) })
  const [target, setTarget] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  if (options.isLoading) return <Loading />
  const all = [...(options.data?.organisations ?? []).map((o) => ({ value: `organisation:${o.id}`, label: `${o.name} (whole organisation)` })), ...(options.data?.choirs ?? []).map((c) => ({ value: `choir:${c.id}`, label: c.name }))]
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { const [t, id] = target.split(':'); await rpc('song_grant', { p_choir: choirId, p_id: d.song.id, p_type: t, p_grantee: id }); onDone() }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      {!all.length ? <Notice>There is no other choir to share with.</Notice> : <Select label="Share with" required value={target} onChange={(e) => setTarget(e.target.value)} options={[{ value: '', label: 'Choose' }, ...all]} />}
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy} disabled={!target}>Share</Button></div>
    </form>
  )
}

function Corrections({ d, choirId, reload }: { d: SongData; choirId: string | null; reload: () => void }) {
  const [error, setError] = useState<unknown>(null)
  const decide = async (c: Correction, decision: string) => {
    let note = ''
    if (decision === 'decline') { const n = prompt(`Tell ${c.choir_name} why:`); if (!n) return; note = n }
    setError(null)
    try { await rpc('song_correction_decide', { p_choir: choirId, p_id: d.song.id, p_correction: c.id, p_decision: decision, p_note: note }); reload() } catch (e) { setError(e) }
  }
  return (
    <Card title="Correction proposals">
      <ErrorNote error={error} />
      <ul className="space-y-4 text-sm">
        {d.corrections.map((c) => (
          <li key={c.id} className="border-b border-night/5 pb-3">
            <p><strong>{c.choir_name}</strong> · {c.proposed_by_name} · {fmtDate(c.created_at)} <StatusBadge status={c.status === 'open' ? 'suspended' : c.status === 'accepted' ? 'active' : 'inactive'} /> {statusLabel(c.status)}</p>
            {c.message && <p className="mt-1 italic">"{c.message}"</p>}
            {Object.keys(c.changes ?? {}).length > 0 && <ul className="mt-1 list-disc pl-5 text-xs">{Object.entries(c.changes).map(([k, v]) => <li key={k}>{k.replace(/_/g, ' ')}: {k === 'lyrics' ? '(new lyrics)' : String(v)}</li>)}</ul>}
            {c.decision_note && <p className="mt-1 text-xs text-night/60">Reply: {c.decision_note}</p>}
            {c.status === 'open' && (
              <div className="mt-2 flex gap-2">
                {d.can.approve && <><Button size="sm" onClick={() => decide(c, 'accept')}>Accept</Button><Button size="sm" variant="secondary" onClick={() => decide(c, 'decline')}>Decline</Button></>}
                {c.choir_id === choirId && d.can.manage_local && <Button size="sm" variant="ghost" onClick={() => decide(c, 'withdraw')}>Withdraw</Button>}
              </div>
            )}
          </li>
        ))}
      </ul>
    </Card>
  )
}

function ProposeForm({ song, choirId, onDone }: { song: Song; choirId: string; onDone: () => void }) {
  const fields = ['title', 'alternate_title', 'composer', 'arranger', 'lyricist', 'language', 'key_signature', 'tempo', 'meter', 'lyrics'] as const
  const [f, setF] = useState<Record<string, string>>(Object.fromEntries(fields.map((k) => [k, (song[k] as string) ?? ''])))
  const [message, setMessage] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        const changes = Object.fromEntries(fields.filter((k) => f[k] !== ((song[k] as string) ?? '')).map((k) => [k, f[k]]))
        await rpc('song_propose', { p_choir: choirId, p_id: song.id, p_message: message, p_changes: changes })
        onDone()
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <p className="text-sm text-night/70">Change any field below, or just describe the problem. {song.owner_label} decides; nothing changes until they accept.</p>
      <div className="grid gap-4 sm:grid-cols-2">
        {fields.filter((k) => k !== 'lyrics').map((k) => <TextInput key={k} label={k.replace(/_/g, ' ').replace(/^\w/, (c) => c.toUpperCase())} value={f[k]} onChange={(e) => setF((x) => ({ ...x, [k]: e.target.value }))} />)}
        <TextArea className="sm:col-span-2" label="Lyrics" rows={5} value={f.lyrics} onChange={(e) => setF((x) => ({ ...x, lyrics: e.target.value }))} />
      </div>
      <TextArea label="Message to the owner" maxLength={2000} value={message} onChange={(e) => setMessage(e.target.value)} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Send proposal</Button></div>
    </form>
  )
}

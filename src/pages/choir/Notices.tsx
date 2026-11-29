// Notification bell and inbox (personal, across choirs), and a choir's announcements.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { Shell } from '../../components/Shell'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, Select, StatusBadge, Tabs, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { fmtDate, fmtDateTime } from '../../lib/format'
import { supabase } from '../../lib/supabase'
import { useChoir } from './Choir'

type Note = { id: number; choir_id: string | null; choir_name: string; kind: string; title: string; body: string; link: string; critical: boolean; read_at: string | null; created_at: string }
const KINDS: { key: string; label: string }[] = [
  { key: 'event', label: 'Events published, changed or cancelled' },
  { key: 'programme', label: 'Music programmes published' },
  { key: 'announcement', label: 'Announcements' },
  { key: 'attendance', label: 'Absence requests and decisions' },
  { key: 'meeting', label: 'Meetings, minutes and tasks' },
  { key: 'document', label: 'New documents' },
  { key: 'membership', label: 'Membership applications' },
]

export function NotificationsPage() {
  const qc = useQueryClient()
  const nav = useNavigate()
  const [tab, setTab] = useState<'inbox' | 'settings'>('inbox')
  const list = useQuery({ queryKey: ['notifications'], queryFn: () => rows<Note[]>(supabase.from('notifications').select('*').order('created_at', { ascending: false }).limit(200)) })
  const prefs = useQuery({ queryKey: ['notification-prefs'], queryFn: () => rows<{ muted_kinds: string[] } | null>(supabase.from('notification_prefs').select('muted_kinds').maybeSingle()) })
  const [muted, setMuted] = useState<string[] | null>(null)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const refresh = () => { qc.invalidateQueries({ queryKey: ['notifications'] }); qc.invalidateQueries({ queryKey: ['unread'] }) }
  const open = async (n: Note) => {
    if (!n.read_at) { await rpc('notifications_mark_read', { p_ids: [n.id] }); refresh() }
    if (n.link) nav(n.link)
  }
  const m = muted ?? prefs.data?.muted_kinds ?? []

  return (
    <Shell groups={[{ items: [{ to: '/app', label: 'My workspaces', end: true }, { to: '/app/notifications', label: 'Notifications' }, { to: '/app/account', label: 'My account' }] }]}>
      <PageHeader title="Notifications" actions={tab === 'inbox' && <Button variant="secondary" onClick={async () => { await rpc('notifications_mark_read', { p_ids: null }); refresh() }}>Mark all read</Button>} />
      <Tabs value={tab} onChange={setTab} tabs={[{ value: 'inbox', label: 'Inbox' }, { value: 'settings', label: 'What I receive' }]} />
      {tab === 'inbox' ? (
        <Card>
          <ErrorNote error={list.error} />
          {list.isLoading ? <Loading /> : !list.data?.length ? <EmptyState title="No notifications yet" /> : (
            <ul className="divide-y divide-night/5">
              {list.data.map((n) => (
                <li key={n.id}>
                  <button type="button" onClick={() => open(n)} className={`flex w-full items-start gap-3 py-3 text-left ${n.read_at ? 'opacity-60' : ''}`}>
                    <span className={`mt-1.5 h-2 w-2 shrink-0 rounded-full ${n.read_at ? 'bg-transparent' : 'bg-accent'}`} />
                    <span className="min-w-0 flex-1">
                      <span className="font-semibold">{n.title}</span> {n.critical && <Badge tone="denied">Important</Badge>}
                      {n.body && <span className="block text-sm text-night/70">{n.body}</span>}
                      <span className="block text-xs text-night/50">{[n.choir_name, fmtDateTime(n.created_at)].filter(Boolean).join(' · ')}</span>
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          )}
        </Card>
      ) : (
        <Card title="Choose what you are told about">
          <p className="mb-4 text-sm text-night/65">Important notices, such as cancellations, always reach you.</p>
          <div className="space-y-3">
            {KINDS.map((k) => <Checkbox key={k.key} label={k.label} checked={!m.includes(k.key)} onChange={(v) => { setSaved(false); setMuted(v ? m.filter((x) => x !== k.key) : [...m, k.key]) }} />)}
          </div>
          <ErrorNote error={error} className="mt-3" />
          {saved && <div className="mt-3"><Notice tone="success">Saved.</Notice></div>}
          <Button className="mt-4" onClick={async () => { setError(null); try { await rpc('notification_prefs_save', { p_muted: m }); setSaved(true); qc.invalidateQueries({ queryKey: ['notification-prefs'] }) } catch (e) { setError(e) } }}>Save</Button>
        </Card>
      )}
    </Shell>
  )
}

// ---------------------------------------------------------------------------------------
type Ann = {
  id: string; title: string; body: string; priority: string; requires_ack: boolean; target_section_ids: string[]; target_committee_ids: string[]
  status: string; publish_at: string | null; expire_on: string | null; created_by_name: string; published_by_name: string; published_at: string | null; created_at: string
}

export function AnnouncementsPage() {
  const { choir, sections, can, access } = useChoir()
  const qc = useQueryClient()
  const anySection = (k: string) => can(k) || Object.values(access.section_perms).some((l) => l.includes(k))
  const writer = anySection('announcements.create') || anySection('announcements.publish')
  useEffect(() => { rpc('announcements_send_due', { p_choir: choir.id }).catch(() => {}) }, [choir.id])
  const list = useQuery({ queryKey: ['announcements', choir.id], queryFn: () => rows<Ann[]>(supabase.from('announcements').select('*').eq('choir_id', choir.id).order('created_at', { ascending: false })) })
  const acks = useQuery({ queryKey: ['my-acks', choir.id], queryFn: () => rows<{ announcement_id: string }[]>(supabase.from('announcement_acks').select('announcement_id').eq('choir_id', choir.id)) })
  const [editing, setEditing] = useState<Ann | 'new' | null>(null)
  const [ackFor, setAckFor] = useState<Ann | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { qc.invalidateQueries({ queryKey: ['announcements', choir.id] }); qc.invalidateQueries({ queryKey: ['my-acks', choir.id] }) }
  const act = async (fn: string, args: Record<string, unknown>) => { setError(null); try { await rpc(fn, { p_choir: choir.id, ...args }); reload() } catch (e) { setError(e) } }
  const now = new Date().toISOString()
  const secNames = (ids: string[]) => ids.map((id) => sections.find((s) => s.id === id)?.name).filter(Boolean).join(', ')
  const mine = new Set((acks.data ?? []).map((a) => a.announcement_id))

  return (
    <>
      <PageHeader eyebrow="Choir" title="Announcements" actions={(anySection('announcements.create')) && <Button onClick={() => setEditing('new')}>New announcement</Button>} />
      <ErrorNote error={error} className="mb-4" />
      {list.isLoading ? <Loading /> : !list.data?.length ? <EmptyState title="No announcements" /> : (
        <div className="grid gap-4">
          {list.data.map((a) => {
            const scheduled = a.status === 'published' && a.publish_at && a.publish_at > now
            return (
              <Card key={a.id} className={a.priority === 'critical' ? 'border-accent/40' : ''}>
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <p className="font-display text-lg font-semibold">{a.title} {a.priority === 'critical' && <Badge tone="denied">Important</Badge>} {a.status !== 'published' && <StatusBadge status={a.status} />} {scheduled && <Badge>Scheduled</Badge>}</p>
                    <p className="text-xs text-night/55">{[a.published_at ? `Published ${fmtDate(a.published_at)}` : `Drafted by ${a.created_by_name}`, a.target_section_ids.length ? `For ${secNames(a.target_section_ids)}` : a.target_committee_ids.length ? 'For committees' : 'For the whole choir', a.expire_on ? `until ${fmtDate(a.expire_on)}` : ''].filter(Boolean).join(' · ')}</p>
                  </div>
                  {writer && (
                    <div className="flex flex-wrap gap-1">
                      {a.status === 'draft' && <Button size="sm" variant="secondary" onClick={() => setEditing(a)}>Edit</Button>}
                      {a.status === 'draft' && <Button size="sm" onClick={() => act('announcement_set_status', { p_id: a.id, p_action: 'publish' })}>Publish</Button>}
                      {a.status === 'published' && <Button size="sm" variant="ghost" onClick={() => act('announcement_set_status', { p_id: a.id, p_action: 'withdraw' })}>Withdraw</Button>}
                      {a.status !== 'archived' && <Button size="sm" variant="ghost" onClick={() => act('announcement_set_status', { p_id: a.id, p_action: 'archive' })}>Archive</Button>}
                      {a.requires_ack && a.status === 'published' && <Button size="sm" variant="ghost" onClick={() => setAckFor(a)}>Who has read it</Button>}
                    </div>
                  )}
                </div>
                <p className="mt-3 whitespace-pre-line text-sm leading-relaxed">{a.body}</p>
                {a.requires_ack && a.status === 'published' && !scheduled && (
                  mine.has(a.id) ? <p className="mt-3 text-sm text-green-700">You have confirmed you read this.</p>
                    : <Button className="mt-3" size="sm" onClick={() => act('announcement_ack', { p_id: a.id })}>I have read this</Button>
                )}
              </Card>
            )
          })}
        </div>
      )}
      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing === 'new' ? 'New announcement' : 'Edit announcement'} wide>
        {editing && <AnnouncementForm ann={editing === 'new' ? null : editing} onDone={() => { setEditing(null); reload() }} />}
      </Modal>
      <Modal open={!!ackFor} onClose={() => setAckFor(null)} title="Who has read it">{ackFor && <AckList ann={ackFor} />}</Modal>
    </>
  )
}

function AnnouncementForm({ ann, onDone }: { ann: Ann | null; onDone: () => void }) {
  const { choir, sections, can, access } = useChoir()
  const committees = useQuery({ queryKey: ['committees-list', choir.id], enabled: can('announcements.create'), queryFn: () => rpc<{ committees: { id: string; name: string; status: string }[] }>('leadership_get', { p_choir: choir.id }) })
  const limitedTo = can('announcements.create') ? null : Object.entries(access.section_perms).filter(([, l]) => l.includes('announcements.create')).map(([id]) => id)
  const [title, setTitle] = useState(ann?.title ?? '')
  const [body, setBody] = useState(ann?.body ?? '')
  const [priority, setPriority] = useState(ann?.priority ?? 'normal')
  const [ack, setAck] = useState(ann?.requires_ack ?? false)
  const [secs, setSecs] = useState<string[]>(ann?.target_section_ids ?? (limitedTo ?? []))
  const [coms, setComs] = useState<string[]>(ann?.target_committee_ids ?? [])
  const [publishAt, setPublishAt] = useState('')
  const [expire, setExpire] = useState(ann?.expire_on ?? '')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('announcement_save', { p_choir: choir.id, p_id: ann?.id ?? null, p: { title, body, priority, requires_ack: ack, target_section_ids: secs, target_committee_ids: coms, publish_at: publishAt, expire_on: expire } }); onDone() }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label="Title" required minLength={2} maxLength={200} value={title} onChange={(e) => setTitle(e.target.value)} />
      <TextArea label="Message" rows={6} maxLength={10000} value={body} onChange={(e) => setBody(e.target.value)} />
      <div className="grid gap-4 sm:grid-cols-2">
        <Select label="Priority" value={priority} onChange={(e) => setPriority(e.target.value)} options={[{ value: 'normal', label: 'Normal' }, { value: 'critical', label: 'Important (reaches everyone, even if they muted announcements)' }]} />
        <TextInput label="Show until (optional)" type="date" value={expire} onChange={(e) => setExpire(e.target.value)} />
        <TextInput label="Publish at (optional)" type="datetime-local" value={publishAt} onChange={(e) => setPublishAt(e.target.value)} hint={`In ${choir.timezone}. Empty: as soon as it is published.`} />
        <div className="flex items-end pb-2"><Checkbox label="Ask members to confirm they read it" checked={ack} onChange={setAck} /></div>
      </div>
      <fieldset className="rounded-lg border border-night/10 p-4">
        <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">Who it is for</legend>
        <p className="mb-2 text-xs text-night/60">{limitedTo ? 'Your role covers your own section only.' : 'Leave all unticked for the whole choir.'}</p>
        <div className="grid gap-2 sm:grid-cols-3">
          {sections.filter((s) => s.active && (!limitedTo || limitedTo.includes(s.id))).map((s) => <Checkbox key={s.id} label={s.name} checked={secs.includes(s.id)} onChange={(v) => setSecs((x) => (v ? [...x, s.id] : x.filter((y) => y !== s.id)))} />)}
          {(committees.data?.committees ?? []).filter((c) => c.status === 'active').map((c) => <Checkbox key={c.id} label={c.name} checked={coms.includes(c.id)} onChange={(v) => setComs((x) => (v ? [...x, c.id] : x.filter((y) => y !== c.id)))} />)}
        </div>
      </fieldset>
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save draft</Button></div>
    </form>
  )
}

function AckList({ ann }: { ann: Ann }) {
  const { choir } = useChoir()
  const list = useQuery({ queryKey: ['ack-list', ann.id], queryFn: () => rpc<{ full_name: string; acknowledged_at: string | null }[]>('announcement_ack_list', { p_choir: choir.id, p_id: ann.id }) })
  if (list.isLoading) return <Loading />
  const done = (list.data ?? []).filter((r) => r.acknowledged_at).length
  return (
    <div>
      <p className="mb-3 text-sm">{done} of {list.data?.length ?? 0} have confirmed.</p>
      <ul className="max-h-[50vh] space-y-1 overflow-y-auto text-sm">
        {(list.data ?? []).map((r, i) => <li key={i} className="flex justify-between gap-2"><span>{r.full_name}</span><span className="text-night/55">{r.acknowledged_at ? fmtDateTime(r.acknowledged_at) : 'Not yet'}</span></li>)}
      </ul>
    </div>
  )
}

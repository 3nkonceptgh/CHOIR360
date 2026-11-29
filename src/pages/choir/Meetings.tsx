// Meetings (agenda, minutes, resolutions, action items) and documents.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rpc } from '../../lib/api'
import { fmtDate, fmtDateTime, statusLabel } from '../../lib/format'
import { supabase } from '../../lib/supabase'
import { dayLabel, inTz } from '../../lib/time'
import { useChoir } from './Choir'

type Person = { id: string; full_name: string }
type Meeting = {
  id: string; title: string; meeting_type: string; committee_id: string | null; committee_name: string | null; visibility: string; starts_at: string; timezone: string
  venue: string; agenda: string; status: string; cancel_reason: string; attendees: Person[]; minutes_status: string; minutes_by_name: string
  minutes_approved_by_name: string; minutes_approved_at: string | null; sees_minutes: boolean
}
type Action = { id: string; meeting_id: string; meeting_title?: string; description: string; assigned_membership_id: string | null; assigned_name: string; due_date: string | null; status: string; completed_by_name: string }
type Resolution = { id: string; resolution_text: string; owner_membership_id: string | null; owner_name: string; due_date: string | null; status: string }
const TYPES = ['general', 'executive', 'committee', 'emergency', 'other']

export function MeetingsPage() {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const data = useQuery({ queryKey: ['meetings', choir.id], queryFn: () => rpc<{ meetings: Meeting[]; my_actions: Action[]; can: { manage: boolean } }>('meetings_list', { p_choir: choir.id }) })
  const [adding, setAdding] = useState(false)
  const [error, setError] = useState<unknown>(null)
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const d = data.data!
  const now = new Date().toISOString()
  const upcoming = d.meetings.filter((m) => m.starts_at >= now && m.status === 'scheduled').reverse()
  const past = d.meetings.filter((m) => !(m.starts_at >= now && m.status === 'scheduled'))
  const row = (m: Meeting) => (
    <tr key={m.id}>
      <Td><Link className="font-semibold hover:text-accent" to={m.id}>{m.title}</Link> {m.visibility === 'officers' && <Badge>Officers</Badge>}<span className="block text-xs text-night/55">{statusLabel(m.meeting_type)}{m.committee_name ? ` · ${m.committee_name}` : ''}</span></Td>
      <Td className="whitespace-nowrap text-night/70">{dayLabel(inTz(m.starts_at, m.timezone).date)} {inTz(m.starts_at, m.timezone).time}</Td>
      <Td>{m.status !== 'scheduled' ? <StatusBadge status={m.status === 'held' ? 'active' : 'archived'} /> : null} {m.status}</Td>
      <Td>{m.minutes_status === 'approved' ? 'Minutes approved' : m.minutes_status === 'none' ? '—' : `Minutes ${m.minutes_status}`}</Td>
    </tr>
  )
  return (
    <>
      <PageHeader eyebrow="Choir" title="Meetings" actions={d.can.manage && <Button onClick={() => setAdding(true)}>Schedule meeting</Button>} />
      <ErrorNote error={error} className="mb-4" />
      <div className="grid gap-6">
        {d.my_actions.length > 0 && (
          <Card title="Tasks for you">
            <ul className="space-y-2">
              {d.my_actions.map((a) => (
                <li key={a.id} className="flex flex-wrap items-center justify-between gap-2 text-sm">
                  <span><strong>{a.description}</strong><span className="block text-xs text-night/55">From {a.meeting_title}{a.due_date ? ` · due ${fmtDate(a.due_date)}` : ''}</span></span>
                  <Button size="sm" variant="secondary" onClick={async () => { setError(null); try { await rpc('action_save', { p_choir: choir.id, p_meeting: a.meeting_id, p_id: a.id, p: { status: 'done' } }); qc.invalidateQueries({ queryKey: ['meetings', choir.id] }) } catch (e) { setError(e) } }}>Mark done</Button>
                </li>
              ))}
            </ul>
          </Card>
        )}
        <Card title="Coming up">{!upcoming.length ? <p className="text-sm text-night/60">No meetings scheduled.</p> : <Table head={['Meeting', 'When', 'Status', 'Minutes']}>{upcoming.map(row)}</Table>}</Card>
        <Card title="Earlier">{!past.length ? <p className="text-sm text-night/60">None yet.</p> : <Table head={['Meeting', 'When', 'Status', 'Minutes']}>{past.map(row)}</Table>}</Card>
      </div>
      <Modal open={adding} onClose={() => setAdding(false)} title="Schedule meeting" wide>{adding && <MeetingForm onDone={() => setAdding(false)} />}</Modal>
    </>
  )
}

function MeetingForm({ meeting, members, onDone }: { meeting?: Meeting; members?: Person[]; onDone: (id?: string) => void }) {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const nav = useNavigate()
  const opts = useQuery({ queryKey: ['meeting-opts', choir.id], queryFn: () => rpc<{ committees: { id: string; name: string; status: string }[] }>('leadership_get', { p_choir: choir.id }) })
  const people = useQuery({ queryKey: ['meeting-people', choir.id], enabled: !members, queryFn: () => rpc<Person[]>('leadership_members', { p_choir: choir.id }) })
  const at = meeting ? inTz(meeting.starts_at, meeting.timezone) : null
  const [f, setF] = useState<Record<string, string>>({ title: meeting?.title ?? '', meeting_type: meeting?.meeting_type ?? 'general', visibility: meeting?.visibility ?? 'members', committee_id: meeting?.committee_id ?? '',
    date: at?.date ?? '', time: at?.time ?? '16:00', venue: meeting?.venue ?? '', agenda: meeting?.agenda ?? '' })
  const [att, setAtt] = useState<string[]>(meeting?.attendees.map((a) => a.id) ?? [])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))
  const list = members ?? people.data ?? []
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        const id = await rpc<string>('meeting_save', { p_choir: choir.id, p_id: meeting?.id ?? null, p: { ...f, attendee_ids: att } })
        qc.invalidateQueries({ queryKey: ['meetings', choir.id] }); qc.invalidateQueries({ queryKey: ['meeting', id] })
        onDone(id)
        if (!meeting) nav(`/app/c/${choir.id}/meetings/${id}`)
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Title" required minLength={2} maxLength={200} value={f.title} onChange={(e) => set('title', e.target.value)} />
        <Select label="Type" value={f.meeting_type} onChange={(e) => set('meeting_type', e.target.value)} options={TYPES.map((t) => ({ value: t, label: statusLabel(t) }))} />
        <TextInput label="Date" type="date" required value={f.date} onChange={(e) => set('date', e.target.value)} />
        <TextInput label="Time" type="time" required value={f.time} onChange={(e) => set('time', e.target.value)} />
        <TextInput label="Venue" maxLength={200} value={f.venue} onChange={(e) => set('venue', e.target.value)} />
        <Select label="Who can see it" value={f.visibility} onChange={(e) => set('visibility', e.target.value)} options={[{ value: 'members', label: 'Every member (minutes once approved)' }, { value: 'officers', label: 'Officers and the people invited only' }]} />
        {f.meeting_type === 'committee' && <Select label="Committee" value={f.committee_id} onChange={(e) => set('committee_id', e.target.value)} options={[{ value: '', label: 'Choose' }, ...(opts.data?.committees ?? []).filter((c) => c.status === 'active').map((c) => ({ value: c.id, label: c.name }))]} />}
        <TextArea className="sm:col-span-2" label="Agenda" rows={5} maxLength={10000} value={f.agenda} onChange={(e) => set('agenda', e.target.value)} />
      </div>
      <fieldset className="rounded-lg border border-night/10 p-4">
        <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">Invited ({att.length})</legend>
        <p className="mb-2 text-xs text-night/60">People invited are notified and can always see the meeting.</p>
        <div className="grid max-h-48 gap-2 overflow-y-auto sm:grid-cols-3">
          {list.map((p) => <Checkbox key={p.id} label={p.full_name} checked={att.includes(p.id)} onChange={(v) => setAtt((x) => (v ? [...x, p.id] : x.filter((y) => y !== p.id)))} />)}
        </div>
      </fieldset>
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

export function MeetingPage() {
  const { meetingId = '' } = useParams()
  const { choir } = useChoir()
  const qc = useQueryClient()
  const key = ['meeting', meetingId]
  const data = useQuery({ queryKey: key, queryFn: () => rpc<Meeting & { minutes: string; minutes_review_note: string; resolutions: Resolution[]; actions: Action[]; members: Person[]; can: { manage: boolean; approve: boolean; resolutions: boolean } }>('meeting_get', { p_choir: choir.id, p_id: meetingId }) })
  const [editing, setEditing] = useState(false)
  const [minutes, setMinutes] = useState<string | null>(null)
  const [action, setAction] = useState<string | null>(null)
  const [adding, setAdding] = useState<'resolution' | 'action' | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { qc.invalidateQueries({ queryKey: key }); qc.invalidateQueries({ queryKey: ['meetings', choir.id] }) }
  const call = async (fn: string, args: Record<string, unknown>) => { setError(null); try { await rpc(fn, { p_choir: choir.id, ...args }); reload(); return true } catch (e) { setError(e); return false } }
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const m = data.data!
  const at = inTz(m.starts_at, m.timezone)
  const minutesEditable = m.can.manage && m.status !== 'cancelled' && ['none', 'draft'].includes(m.minutes_status)
  const text = minutes ?? m.minutes

  return (
    <>
      <Link to={`/app/c/${choir.id}/meetings`} className="text-sm font-semibold text-night/60 hover:text-night">← Meetings</Link>
      <PageHeader title={m.title} subtitle={<>{dayLabel(at.date)} {at.time}{m.venue ? ` · ${m.venue}` : ''} · {statusLabel(m.meeting_type)} {m.visibility === 'officers' && <Badge>Officers only</Badge>} {m.status !== 'scheduled' && <StatusBadge status={m.status === 'held' ? 'active' : 'archived'} />}</>}
        actions={m.can.manage && m.status !== 'cancelled' && <>
          <Button variant="secondary" onClick={() => setEditing(true)}>Edit</Button>
          {m.status === 'scheduled' && new Date().toISOString() >= m.starts_at && <Button variant="secondary" onClick={() => call('meeting_set_status', { p_id: m.id, p_action: 'hold', p_reason: '' })}>Mark held</Button>}
          {m.status === 'scheduled' && <Button variant="ghost" onClick={() => setAction('cancel')}>Cancel meeting</Button>}
        </>} />
      <ErrorNote error={error} className="mb-4" />
      {m.status === 'cancelled' && <div className="mb-4"><Notice tone="warn">Cancelled: {m.cancel_reason}</Notice></div>}
      <div className="grid gap-6 lg:grid-cols-3">
        <div className="grid content-start gap-6 lg:col-span-2">
          <Card title="Agenda"><p className="whitespace-pre-line text-sm">{m.agenda || '—'}</p></Card>
          <Card title="Minutes" actions={<span className="text-xs text-night/55">{m.minutes_status === 'approved' ? `Approved by ${m.minutes_approved_by_name}, ${fmtDate(m.minutes_approved_at)}` : m.minutes_status === 'none' ? '' : statusLabel(m.minutes_status)}</span>}>
            {!m.sees_minutes ? <p className="text-sm text-night/60">The minutes will appear here once they are approved.</p> : minutesEditable ? (
              <div className="flex flex-col gap-3">
                {m.minutes_review_note && <Notice tone="warn">Returned: "{m.minutes_review_note}"</Notice>}
                <TextArea label="Minutes" rows={12} maxLength={40000} value={text} onChange={(e) => setMinutes(e.target.value)} />
                <div className="flex flex-wrap gap-2">
                  <Button variant="secondary" onClick={async () => { if (await call('meeting_minutes', { p_id: m.id, p_action: 'save', p_content: text, p_note: '' })) setMinutes(null) }}>Save draft</Button>
                  <Button onClick={async () => { if (await call('meeting_minutes', { p_id: m.id, p_action: 'submit', p_content: text, p_note: '' })) setMinutes(null) }}>Submit for approval</Button>
                </div>
              </div>
            ) : (
              <>
                <p className="whitespace-pre-line text-sm leading-relaxed">{m.minutes || '—'}</p>
                {m.can.approve && m.minutes_status === 'submitted' && <div className="mt-3 flex gap-2"><Button size="sm" onClick={() => call('meeting_minutes', { p_id: m.id, p_action: 'approve', p_content: null, p_note: '' })}>Approve minutes</Button><Button size="sm" variant="secondary" onClick={() => setAction('return')}>Return</Button></div>}
                {m.can.approve && m.minutes_status === 'approved' && <Button className="mt-3" size="sm" variant="ghost" onClick={() => setAction('reopen')}>Reopen minutes</Button>}
              </>
            )}
          </Card>
          <Card title="Resolutions" actions={m.can.resolutions && <Button size="sm" variant="secondary" onClick={() => setAdding('resolution')}>Add</Button>}>
            {!m.resolutions.length ? <p className="text-sm text-night/60">None recorded.</p> : (
              <ul className="space-y-2 text-sm">{m.resolutions.map((r) => <li key={r.id}><strong>{r.resolution_text}</strong><span className="block text-xs text-night/55">{[r.owner_name && `Carried by ${r.owner_name}`, r.due_date && `by ${fmtDate(r.due_date)}`, statusLabel(r.status)].filter(Boolean).join(' · ')}</span>
                {m.can.resolutions && r.status !== 'done' && <button type="button" className="text-xs text-accent underline" onClick={() => call('resolution_save', { p_meeting: m.id, p_id: r.id, p: { status: 'done' } })}>Mark done</button>}</li>)}</ul>
            )}
          </Card>
        </div>
        <div className="grid content-start gap-6">
          <Card title={`Invited (${m.attendees.length})`}><ul className="text-sm">{m.attendees.map((a) => <li key={a.id}>{a.full_name}</li>)}</ul></Card>
          <Card title="Tasks" actions={m.can.manage && <Button size="sm" variant="secondary" onClick={() => setAdding('action')}>Add</Button>}>
            {!m.actions.length ? <p className="text-sm text-night/60">None.</p> : (
              <ul className="space-y-2 text-sm">{m.actions.map((a) => (
                <li key={a.id}><span className={a.status === 'done' ? 'line-through' : ''}><strong>{a.description}</strong></span><span className="block text-xs text-night/55">{[a.assigned_name, a.due_date && `due ${fmtDate(a.due_date)}`, a.status === 'done' ? `done by ${a.completed_by_name}` : statusLabel(a.status)].filter(Boolean).join(' · ')}</span>
                  {a.status === 'open' && <button type="button" className="text-xs text-accent underline" onClick={() => call('action_save', { p_meeting: m.id, p_id: a.id, p: { status: 'done' } })}>Mark done</button>}</li>
              ))}</ul>
            )}
          </Card>
        </div>
      </div>
      <Modal open={editing} onClose={() => setEditing(false)} title="Edit meeting" wide>{editing && <MeetingForm meeting={m} members={m.members} onDone={() => { setEditing(false); reload() }} />}</Modal>
      <ReasonModal open={!!action} onClose={() => setAction(null)} title={action === 'cancel' ? 'Cancel the meeting' : action === 'return' ? 'Return the minutes' : 'Reopen approved minutes'}
        body={action === 'cancel' ? 'People invited are told it is cancelled.' : undefined} confirmLabel="Confirm" danger={action === 'cancel'} requireReason
        onConfirm={async (reason) => {
          if (action === 'cancel') await rpc('meeting_set_status', { p_choir: choir.id, p_id: m.id, p_action: 'cancel', p_reason: reason })
          else await rpc('meeting_minutes', { p_choir: choir.id, p_id: m.id, p_action: action, p_content: null, p_note: reason })
          reload()
        }} />
      <Modal open={!!adding} onClose={() => setAdding(null)} title={adding === 'resolution' ? 'Add resolution' : 'Add task'}>
        {adding && <ItemForm kind={adding} meetingId={m.id} members={m.members} onDone={() => { setAdding(null); reload() }} />}
      </Modal>
    </>
  )
}

function ItemForm({ kind, meetingId, members, onDone }: { kind: 'resolution' | 'action'; meetingId: string; members: Person[]; onDone: () => void }) {
  const { choir } = useChoir()
  const [text, setText] = useState('')
  const [who, setWho] = useState('')
  const [due, setDue] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        if (kind === 'resolution') await rpc('resolution_save', { p_choir: choir.id, p_meeting: meetingId, p_id: null, p: { resolution_text: text, owner_membership_id: who, due_date: due } })
        else await rpc('action_save', { p_choir: choir.id, p_meeting: meetingId, p_id: null, p: { description: text, assigned_membership_id: who, due_date: due } })
        onDone()
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextArea label={kind === 'resolution' ? 'Resolution' : 'Task'} required minLength={2} maxLength={kind === 'resolution' ? 2000 : 1000} value={text} onChange={(e) => setText(e.target.value)} />
      <Select label={kind === 'resolution' ? 'Carried by' : 'Assigned to'} value={who} onChange={(e) => setWho(e.target.value)} options={[{ value: '', label: 'Nobody yet' }, ...members.map((p) => ({ value: p.id, label: p.full_name }))]} />
      <TextInput label="Due (optional)" type="date" value={due} onChange={(e) => setDue(e.target.value)} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Add</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------
const DOC_CATEGORIES = ['Constitution and rules', 'Minutes', 'Finance', 'Music', 'Welfare', 'Forms', 'Letters', 'Reports', 'Other']
const CONF: Record<string, string> = { members: 'All members', officers: 'Officers', restricted: 'Restricted (named only)' }
type Doc = { id: string; title: string; category: string; description: string; confidentiality: string; status: string; current_version: number; created_by_name: string; published_at: string | null; can_open: boolean }

async function sha256(file: File) {
  const buf = await crypto.subtle.digest('SHA-256', await file.arrayBuffer())
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

export function DocumentsPage() {
  const { choir } = useChoir()
  const data = useQuery({ queryKey: ['documents', choir.id], queryFn: () => rpc<{ documents: Doc[]; can: { upload: boolean; approve: boolean; manage_access: boolean } }>('documents_list', { p_choir: choir.id }) })
  const [adding, setAdding] = useState(false)
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const d = data.data!
  return (
    <>
      <PageHeader eyebrow="Choir" title="Documents" actions={d.can.upload && <Button onClick={() => setAdding(true)}>Add document</Button>} />
      <Card>
        {!d.documents.length ? <EmptyState title="No documents" /> : (
          <Table head={['Document', 'Category', 'Who may open', 'Status']}>
            {d.documents.map((x) => (
              <tr key={x.id}>
                <Td><Link className="font-semibold hover:text-accent" to={x.id}>{x.title}</Link>{!x.can_open && <span className="block text-xs text-night/55">You can see it exists but not open it</span>}</Td>
                <Td>{x.category}</Td>
                <Td>{CONF[x.confidentiality]}</Td>
                <Td><StatusBadge status={x.status === 'published' ? 'active' : x.status === 'draft' ? 'suspended' : 'archived'} /> {x.status}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={adding} onClose={() => setAdding(false)} title="Add document">{adding && <DocForm canAccess={d.can.manage_access} onDone={() => setAdding(false)} />}</Modal>
    </>
  )
}

function DocForm({ doc, canAccess, onDone }: { doc?: Doc; canAccess: boolean; onDone: () => void }) {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const nav = useNavigate()
  const [title, setTitle] = useState(doc?.title ?? '')
  const [category, setCategory] = useState(doc?.category ?? 'Other')
  const [description, setDescription] = useState(doc?.description ?? '')
  const [conf, setConf] = useState(doc?.confidentiality ?? 'officers')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        const id = await rpc<string>('document_save', { p_choir: choir.id, p_id: doc?.id ?? null, p: { title, category, description, confidentiality: conf } })
        qc.invalidateQueries({ queryKey: ['documents', choir.id] }); qc.invalidateQueries({ queryKey: ['document', id] })
        onDone()
        if (!doc) nav(`/app/c/${choir.id}/documents/${id}`)
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label="Title" required minLength={2} maxLength={200} value={title} onChange={(e) => setTitle(e.target.value)} />
      <Select label="Category" value={category} onChange={(e) => setCategory(e.target.value)} options={DOC_CATEGORIES.map((c) => ({ value: c, label: c }))} />
      <TextArea label="Description" maxLength={1000} value={description} onChange={(e) => setDescription(e.target.value)} />
      <Select label="Who may open it" value={conf} onChange={(e) => setConf(e.target.value)} disabled={!canAccess && !!doc}
        options={Object.entries(CONF).filter(([k]) => canAccess || k !== 'restricted').map(([value, label]) => ({ value, label }))}
        hint={!canAccess && doc ? 'Only someone who manages document access can change this.' : 'Restricted: only the roles and people named on it.'} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

export function DocumentPage() {
  const { documentId = '' } = useParams()
  const { choir } = useChoir()
  const qc = useQueryClient()
  const key = ['document', documentId]
  const data = useQuery({ queryKey: key, queryFn: () => rpc<Doc & { versions: { id: string; version_number: number; file_name: string; size_bytes: number; note: string; uploaded_by_name: string; created_at: string }[]; access: { roles: { id: string; name: string }[]; people: { id: string; name: string; email: string }[]; role_options: { id: string; name: string }[] } | null; can: { upload: boolean; approve: boolean; manage_access: boolean } }>('document_get', { p_choir: choir.id, p_id: documentId }) })
  const [editing, setEditing] = useState(false)
  const [uploading, setUploading] = useState(false)
  const [accessOpen, setAccessOpen] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { qc.invalidateQueries({ queryKey: key }); qc.invalidateQueries({ queryKey: ['documents', choir.id] }) }
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const d = data.data!
  const open = async (versionId: string | null, fileName: string) => {
    setError(null)
    try {
      const r = await rpc<{ denied?: boolean; bucket?: string; path?: string }>('document_open', { p_choir: choir.id, p_id: d.id, p_version: versionId })
      if (r.denied) throw new Error('Your role does not let you open this document.')
      const { data: s, error: err } = await supabase.storage.from(r.bucket!).createSignedUrl(r.path!, 300, { download: fileName })
      if (err || !s) throw new Error('The file could not be opened. Try again.')
      window.open(s.signedUrl, '_blank', 'noopener')
    } catch (e) { setError(e) }
  }
  const act = async (a: string) => { setError(null); try { await rpc('document_set_status', { p_choir: choir.id, p_id: d.id, p_action: a }); reload() } catch (e) { setError(e) } }

  return (
    <>
      <Link to={`/app/c/${choir.id}/documents`} className="text-sm font-semibold text-night/60 hover:text-night">← Documents</Link>
      <PageHeader title={d.title} subtitle={<>{d.category} · {CONF[d.confidentiality]} · <StatusBadge status={d.status === 'published' ? 'active' : d.status === 'draft' ? 'suspended' : 'archived'} /> {d.status}</>}
        actions={<>
          {d.can_open && d.current_version > 0 && <Button onClick={() => open(null, d.versions[0]?.file_name ?? 'document')}>Open latest</Button>}
          {d.can.upload && <Button variant="secondary" onClick={() => setEditing(true)}>Edit</Button>}
          {d.can.upload && <Button variant="secondary" onClick={() => setUploading(true)}>Upload new version</Button>}
          {d.can.approve && d.status === 'draft' && <Button onClick={() => act('publish')}>Publish</Button>}
          {d.can.approve && d.status !== 'archived' && <Button variant="ghost" onClick={() => act('archive')}>Archive</Button>}
          {d.can.approve && d.status === 'archived' && <Button variant="secondary" onClick={() => act('restore')}>Restore</Button>}
        </>} />
      <ErrorNote error={error} className="mb-4" />
      {!d.can_open && <div className="mb-4"><Notice>You can see that this document exists, but your role does not let you open it.</Notice></div>}
      <div className="grid gap-6 lg:grid-cols-3">
        <Card className="lg:col-span-2" title="Versions">
          {d.description && <p className="mb-3 whitespace-pre-line text-sm">{d.description}</p>}
          {!d.versions.length ? <p className="text-sm text-night/60">No file uploaded yet.</p> : (
            <ul className="divide-y divide-night/5">
              {d.versions.map((v) => (
                <li key={v.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
                  <span><strong>Version {v.version_number}</strong> · {v.file_name}<span className="block text-xs text-night/55">{[v.note, v.uploaded_by_name, fmtDateTime(v.created_at)].filter(Boolean).join(' · ')}</span></span>
                  {d.can_open && <Button size="sm" variant="secondary" onClick={() => open(v.id, v.file_name)}>Open</Button>}
                </li>
              ))}
            </ul>
          )}
        </Card>
        {d.confidentiality === 'restricted' && d.access && (
          <Card title="Who may open it" actions={<Button size="sm" variant="secondary" onClick={() => setAccessOpen(true)}>Change</Button>}>
            <p className="text-sm"><strong>Roles:</strong> {d.access.roles.map((r) => r.name).join(', ') || 'none'}</p>
            <p className="mt-1 text-sm"><strong>People:</strong> {d.access.people.map((p) => p.name).join(', ') || 'none'}</p>
            <p className="mt-2 text-xs text-night/55">Every opening is recorded in the audit log.</p>
          </Card>
        )}
      </div>
      <Modal open={editing} onClose={() => setEditing(false)} title="Edit document">{editing && <DocForm doc={d} canAccess={d.can.manage_access} onDone={() => { setEditing(false); reload() }} />}</Modal>
      <Modal open={uploading} onClose={() => setUploading(false)} title="Upload a version">{uploading && <UploadVersion docId={d.id} onDone={() => { setUploading(false); reload() }} />}</Modal>
      <Modal open={accessOpen} onClose={() => setAccessOpen(false)} title="Who may open it">{accessOpen && d.access && <AccessForm docId={d.id} access={d.access} onDone={() => { setAccessOpen(false); reload() }} />}</Modal>
    </>
  )
}

function UploadVersion({ docId, onDone }: { docId: string; onDone: () => void }) {
  const { choir } = useChoir()
  const [file, setFile] = useState<File | null>(null)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        if (!file) throw new Error('Choose a file.')
        if (file.size > 25 * 1024 * 1024) throw new Error('Files can be at most 25 MB.')
        const path = `docs/${choir.id}/${docId}/${crypto.randomUUID()}-${file.name.replace(/[^A-Za-z0-9._-]+/g, '-').slice(-80)}`
        const { error: up } = await supabase.storage.from('choir-documents').upload(path, file, { contentType: file.type || undefined, upsert: false })
        if (up) throw new Error(/mime|type/i.test(up.message) ? 'This kind of file is not accepted. Use PDF, Word, Excel, PowerPoint, images or text.' : up.message)
        await rpc('document_version_add', { p_choir: choir.id, p_id: docId, p: { storage_path: path, file_name: file.name, checksum: await sha256(file), note } })
        onDone()
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <input type="file" required className="block w-full max-w-full text-sm file:mr-3 file:rounded-lg file:border-0 file:bg-night file:px-3 file:py-2 file:text-paper" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
      <TextInput label="Note (optional)" maxLength={300} value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Amended at the AGM" />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Upload</Button></div>
    </form>
  )
}

function AccessForm({ docId, access, onDone }: { docId: string; access: { roles: { id: string }[]; people: { email: string }[]; role_options: { id: string; name: string }[] }; onDone: () => void }) {
  const { choir } = useChoir()
  const [roles, setRoles] = useState<string[]>(access.roles.map((r) => r.id))
  const [emails, setEmails] = useState(access.people.map((p) => p.email).join(', '))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('document_set_access', { p_choir: choir.id, p_id: docId, p_role_ids: roles, p_emails: emails.split(/[,\s]+/).filter(Boolean) }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <fieldset><legend className="mb-2 text-sm font-semibold">Roles</legend>
        <div className="grid gap-2 sm:grid-cols-2">{access.role_options.map((r) => <Checkbox key={r.id} label={r.name} checked={roles.includes(r.id)} onChange={(v) => setRoles((x) => (v ? [...x, r.id] : x.filter((y) => y !== r.id)))} />)}</div>
      </fieldset>
      <TextArea label="People (emails)" value={emails} onChange={(e) => setEmails(e.target.value)} hint="Each person must already have an account. Even you can open it only if you are named here." />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

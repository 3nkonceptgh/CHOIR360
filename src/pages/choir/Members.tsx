// The member register: list, one member's record, import from a spreadsheet, export.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { download, normDate, parseCsv, toCsv } from '../../lib/csv'
import { fmtDate, fmtDateTime, statusLabel } from '../../lib/format'
import { supabase } from '../../lib/supabase'
import { useChoir } from './Choir'

export type Member = {
  id: string; choir_id: string; user_id: string | null; member_number: string; status: string; section_id: string | null; full_name: string
  email: string; phone: string; gender: string; voice_part: string; joined_on: string | null; left_on: string | null; archived: boolean; archived_reason: string; created_at: string
}
type Private = { membership_id: string; date_of_birth: string | null; address: string; occupation: string; emergency_contact_name: string; emergency_contact_phone: string }
type History = { id: number; kind: string; from_value: string; to_value: string; reason: string; effective_date: string; changed_by_name: string; at: string }
type Dup = { id: string; full_name: string; member_number: string; status: string; match: string[] }

export const MEMBER_STATUSES = ['active', 'on_leave', 'inactive', 'pending', 'applicant', 'alumni', 'exited']
const GENDERS = [
  { value: 'unspecified', label: 'Not stated' },
  { value: 'female', label: 'Female' },
  { value: 'male', label: 'Male' },
]

export function useMembers(choirId: string) {
  return useQuery({
    queryKey: ['members', choirId],
    queryFn: () => rows<Member[]>(supabase.from('memberships').select('*').eq('choir_id', choirId).order('full_name')),
  })
}

function DupList({ dups }: { dups: Dup[] }) {
  return (
    <ul className="mt-2 space-y-1 text-sm">
      {dups.map((d) => (
        <li key={d.id}>
          <strong>{d.full_name}</strong> {d.member_number && `(${d.member_number})`} · {statusLabel(d.status)} · same {d.match.join(' and ')}
        </li>
      ))}
    </ul>
  )
}

// ---------------------------------------------------------------------------------------
export function MembersPage() {
  const { choir, sections, can } = useChoir()
  const members = useMembers(choir.id)
  const [q, setQ] = useState('')
  const [status, setStatus] = useState('')
  const [section, setSection] = useState('')
  const [archived, setArchived] = useState(false)
  const [adding, setAdding] = useState(false)
  const [exportError, setExportError] = useState<unknown>(null)
  const [exporting, setExporting] = useState(false)
  const secName = (id: string | null) => sections.find((s) => s.id === id)?.name ?? ''

  const list = useMemo(() => {
    const t = q.trim().toLowerCase()
    return (members.data ?? []).filter(
      (m) =>
        m.archived === archived &&
        (!status || m.status === status) &&
        (!section || (section === 'none' ? !m.section_id : m.section_id === section)) &&
        (!t || [m.full_name, m.member_number, m.email, m.phone].some((v) => v.toLowerCase().includes(t))),
    )
  }, [members.data, q, status, section, archived])
  const counts = useMemo(() => {
    const c: Record<string, number> = {}
    for (const m of members.data ?? []) if (!m.archived) c[m.status] = (c[m.status] ?? 0) + 1
    return c
  }, [members.data])
  const limited = !can('members.view')

  const doExport = async () => {
    setExporting(true)
    setExportError(null)
    try {
      const r = await rpc<{ denied?: boolean; sensitive: boolean; rows: Record<string, unknown>[] }>('member_export', { p_choir: choir.id, p_status: status || null })
      if (r.denied) throw new Error('You do not have permission to export the register.')
      const cols = [
        { key: 'member_number', label: 'Member number' }, { key: 'full_name', label: 'Full name' }, { key: 'status', label: 'Status' }, { key: 'section', label: 'Section' },
        { key: 'email', label: 'Email' }, { key: 'phone', label: 'Phone' }, { key: 'gender', label: 'Gender' }, { key: 'voice_part', label: 'Voice part' },
        { key: 'joined_on', label: 'Joined' }, { key: 'left_on', label: 'Left' },
        ...(r.sensitive ? [{ key: 'date_of_birth', label: 'Date of birth' }, { key: 'address', label: 'Address' }, { key: 'occupation', label: 'Occupation' },
          { key: 'emergency_contact_name', label: 'Emergency contact' }, { key: 'emergency_contact_phone', label: 'Emergency phone' }] : []),
      ]
      download(`${choir.slug}-members-${new Date().toISOString().slice(0, 10)}.csv`, toCsv(r.rows, cols))
    } catch (e) {
      setExportError(e)
    } finally {
      setExporting(false)
    }
  }

  return (
    <>
      <PageHeader
        eyebrow="Choir"
        title="Members"
        subtitle={limited ? 'You see the members of the sections you lead.' : `${counts.active ?? 0} active members.`}
        actions={
          <>
            {can('members.export') && <Button variant="secondary" busy={exporting} onClick={doExport}>Export</Button>}
            {can('members.import') && can('members.create') && <Link to="import" className="inline-flex items-center rounded-lg border border-night/20 bg-white px-4 py-2 text-sm font-semibold hover:border-night/40">Import</Link>}
            {can('members.create') && <Button onClick={() => setAdding(true)}>Add member</Button>}
          </>
        }
      />
      <ErrorNote error={exportError} className="mb-4" />
      <Card>
        <div className="mb-4 grid gap-3 sm:grid-cols-4">
          <TextInput label="Search" placeholder="Name, number, email, phone" value={q} onChange={(e) => setQ(e.target.value)} />
          <Select label="Status" value={status} onChange={(e) => setStatus(e.target.value)} options={[{ value: '', label: 'All statuses' }, ...MEMBER_STATUSES.map((s) => ({ value: s, label: `${statusLabel(s)}${counts[s] ? ` (${counts[s]})` : ''}` }))]} />
          <Select label="Section" value={section} onChange={(e) => setSection(e.target.value)} options={[{ value: '', label: 'All sections' }, ...sections.map((s) => ({ value: s.id, label: s.name })), { value: 'none', label: 'No section' }]} />
          {can('members.archive') && (
            <div className="flex items-end pb-2">
              <Checkbox label="Show archived records" checked={archived} onChange={setArchived} />
            </div>
          )}
        </div>
        <ErrorNote error={members.error} />
        {members.isLoading ? (
          <Loading />
        ) : !list.length ? (
          <EmptyState title={members.data?.length ? 'No members match' : 'No members yet'}>
            {!members.data?.length && can('members.create') ? 'Add members one by one, import them from a spreadsheet, or approve online applications.' : ''}
          </EmptyState>
        ) : (
          <Table head={['Member', 'Number', 'Section', 'Status', 'Phone']}>
            {list.map((m) => (
              <tr key={m.id}>
                <Td>
                  <Link to={m.id} className="font-semibold hover:text-accent">{m.full_name}</Link>
                  {m.email && <span className="block text-xs text-night/55">{m.email}</span>}
                </Td>
                <Td className="text-night/70">{m.member_number || '—'}</Td>
                <Td>{secName(m.section_id) || '—'}</Td>
                <Td><StatusBadge status={m.status} /></Td>
                <Td className="text-night/70">{m.phone}</Td>
              </tr>
            ))}
          </Table>
        )}
        {list.length > 0 && <p className="mt-3 text-xs text-night/55">{list.length} shown</p>}
      </Card>
      <Modal open={adding} onClose={() => setAdding(false)} title="Add member" wide>
        <MemberForm key={String(adding)} onDone={() => setAdding(false)} />
      </Modal>
    </>
  )
}

/** Add a member (no record) or edit one. */
function MemberForm({ member, priv, notes, onDone }: { member?: Member; priv?: Private | null; notes?: string; onDone: () => void }) {
  const { choir, sections, can } = useChoir()
  const qc = useQueryClient()
  const nav = useNavigate()
  const full = !member || can('members.edit')
  const sensitive = can('members.view_sensitive') && full
  const [f, setF] = useState<Record<string, string>>({
    full_name: member?.full_name ?? '', email: member?.email ?? '', phone: member?.phone ?? '', gender: member?.gender ?? 'unspecified',
    voice_part: member?.voice_part ?? '', joined_on: member?.joined_on ?? '', member_number: member?.member_number ?? '', section_id: member?.section_id ?? '', status: 'active',
    date_of_birth: priv?.date_of_birth ?? '', address: priv?.address ?? '', occupation: priv?.occupation ?? '', emergency_contact_name: priv?.emergency_contact_name ?? '',
    emergency_contact_phone: priv?.emergency_contact_phone ?? '', notes: notes ?? '',
  })
  const [dups, setDups] = useState<Dup[] | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))

  const save = async (confirm = false) => {
    setBusy(true)
    setError(null)
    try {
      const p: Record<string, unknown> = full
        ? { full_name: f.full_name, email: f.email, phone: f.phone, gender: f.gender, voice_part: f.voice_part, joined_on: f.joined_on }
        : { phone: f.phone, voice_part: f.voice_part }
      if (sensitive) Object.assign(p, { date_of_birth: f.date_of_birth, address: f.address, occupation: f.occupation, emergency_contact_name: f.emergency_contact_name, emergency_contact_phone: f.emergency_contact_phone, notes: f.notes })
      if (!member) {
        const r = await rpc<{ created: boolean; id?: string; duplicates?: Dup[] }>('member_create', { p_choir: choir.id, p: { ...p, section_id: f.section_id, status: f.status }, p_confirm_duplicate: confirm })
        if (!r.created) return setDups(r.duplicates ?? [])
        await qc.invalidateQueries({ queryKey: ['members', choir.id] })
        onDone()
        nav(`/app/c/${choir.id}/members/${r.id}`)
      } else {
        if (full && f.member_number !== member.member_number) p.member_number = f.member_number
        await rpc('member_update', { p_choir: choir.id, p_id: member.id, p })
        await qc.invalidateQueries({ queryKey: ['members', choir.id] })
        await qc.invalidateQueries({ queryKey: ['member', member.id] })
        onDone()
      }
    } catch (e) {
      setError(e)
    } finally {
      setBusy(false)
    }
  }

  return (
    <form className="flex flex-col gap-5" onSubmit={(e) => { e.preventDefault(); save(false) }}>
      {!full && <Notice>Your role lets you update this member's phone number and voice part.</Notice>}
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Full name" required minLength={2} maxLength={120} value={f.full_name} disabled={!full} onChange={(e) => set('full_name', e.target.value)} />
        <TextInput label="Phone" maxLength={40} value={f.phone} onChange={(e) => set('phone', e.target.value)} placeholder="024 123 4567" />
        <TextInput label="Email" type="email" maxLength={150} value={f.email} disabled={!full} onChange={(e) => set('email', e.target.value)} hint="If this email belongs to a CHOIR360 account, the record is linked to it." />
        <Select label="Gender" value={f.gender} disabled={!full} onChange={(e) => set('gender', e.target.value)} options={GENDERS} />
        <TextInput label="Voice part" maxLength={40} value={f.voice_part} onChange={(e) => set('voice_part', e.target.value)} placeholder="e.g. Soprano 1" />
        <TextInput label="Date joined" type="date" value={f.joined_on} disabled={!full} onChange={(e) => set('joined_on', e.target.value)} />
        {!member && (
          <>
            <Select label="Section" value={f.section_id} onChange={(e) => set('section_id', e.target.value)} options={[{ value: '', label: 'No section yet' }, ...sections.filter((s) => s.active).map((s) => ({ value: s.id, label: s.name }))]} />
            <Select label="Status" value={f.status} onChange={(e) => set('status', e.target.value)} options={MEMBER_STATUSES.map((s) => ({ value: s, label: statusLabel(s) }))} hint="Members who were admitted get a member number." />
          </>
        )}
        {member && full && <TextInput label="Member number" maxLength={30} value={f.member_number} onChange={(e) => set('member_number', e.target.value.toUpperCase())} />}
      </div>
      {sensitive && (
        <fieldset className="grid gap-4 rounded-lg border border-night/10 p-4 sm:grid-cols-2">
          <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">Sensitive details</legend>
          <TextInput label="Date of birth" type="date" value={f.date_of_birth} onChange={(e) => set('date_of_birth', e.target.value)} />
          <TextInput label="Occupation" maxLength={120} value={f.occupation} onChange={(e) => set('occupation', e.target.value)} />
          <TextArea className="sm:col-span-2" label="Address" rows={2} maxLength={500} value={f.address} onChange={(e) => set('address', e.target.value)} />
          <TextInput label="Emergency contact" maxLength={120} value={f.emergency_contact_name} onChange={(e) => set('emergency_contact_name', e.target.value)} />
          <TextInput label="Emergency contact phone" maxLength={40} value={f.emergency_contact_phone} onChange={(e) => set('emergency_contact_phone', e.target.value)} />
          <TextArea className="sm:col-span-2" label="Officers' notes" maxLength={2000} value={f.notes} onChange={(e) => set('notes', e.target.value)} hint="Seen only by officers with access to sensitive details, never by the member." />
        </fieldset>
      )}
      {dups && (
        <Notice tone="warn">
          This person may already be on the register:
          <DupList dups={dups} />
          <div className="mt-3 flex gap-2">
            <Button size="sm" variant="secondary" onClick={() => setDups(null)}>Go back</Button>
            <Button size="sm" busy={busy} onClick={() => save(true)}>Add anyway</Button>
          </div>
        </Notice>
      )}
      <ErrorNote error={error} />
      {!dups && (
        <div className="flex justify-end">
          <Button type="submit" busy={busy}>{member ? 'Save changes' : 'Add member'}</Button>
        </div>
      )}
    </form>
  )
}

// ---------------------------------------------------------------------------------------
export function MemberDetailPage() {
  const { memberId = '' } = useParams()
  const { choir, sections, can } = useChoir()
  const qc = useQueryClient()
  const [editing, setEditing] = useState(false)
  const [statusOpen, setStatusOpen] = useState(false)
  const [sectionOpen, setSectionOpen] = useState(false)
  const [archiving, setArchiving] = useState(false)
  const data = useQuery({
    queryKey: ['member', memberId],
    queryFn: async () => {
      const [m, p, n, h] = await Promise.all([
        rows<Member | null>(supabase.from('memberships').select('*').eq('id', memberId).eq('choir_id', choir.id).maybeSingle()),
        rows<Private | null>(supabase.from('member_private').select('*').eq('membership_id', memberId).maybeSingle()),
        rows<{ notes: string } | null>(supabase.from('member_notes').select('notes').eq('membership_id', memberId).maybeSingle()),
        rows<History[]>(supabase.from('membership_history').select('*').eq('membership_id', memberId).order('at', { ascending: false })),
      ])
      return { m, p, n, h }
    },
  })
  const reload = () => {
    qc.invalidateQueries({ queryKey: ['member', memberId] })
    qc.invalidateQueries({ queryKey: ['members', choir.id] })
  }
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const m = data.data?.m
  if (!m) return <EmptyState title="Member not found">The record does not exist, or it is outside the sections you can see.</EmptyState>
  const p = data.data!.p
  const seesSensitive = can('members.view_sensitive')
  const secName = sections.find((s) => s.id === m.section_id)?.name

  return (
    <>
      <Link to={`/app/c/${choir.id}/members`} className="text-sm font-semibold text-night/60 hover:text-night">← All members</Link>
      <PageHeader
        title={m.full_name}
        subtitle={<>{m.member_number || 'No member number'} · {secName ?? 'No section'} · <StatusBadge status={m.status} /> {m.user_id && <Badge>Has a login</Badge>} {m.archived && <Badge tone="archived">Archived</Badge>}</>}
        actions={
          !m.archived ? (
            <>
              {can('members.edit', m.section_id ?? undefined) && <Button variant="secondary" onClick={() => setEditing(true)}>Edit details</Button>}
              {can('members.edit') && <Button variant="secondary" onClick={() => setSectionOpen(true)}>Change section</Button>}
              {can('members.edit') && <Button onClick={() => setStatusOpen(true)}>Change status</Button>}
              {can('members.archive') && <Button variant="ghost" onClick={() => setArchiving(true)}>Archive</Button>}
            </>
          ) : (
            can('members.archive') && <Button onClick={() => setArchiving(true)}>Restore</Button>
          )
        }
      />
      {m.archived && <div className="mb-6"><Notice tone="warn">This record is archived{m.archived_reason ? `: ${m.archived_reason}` : ''}.</Notice></div>}
      <div className="grid gap-6 lg:grid-cols-2">
        <Card title="Details">
          <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
            <dt className="text-night/60">Email</dt><dd>{m.email || '—'}</dd>
            <dt className="text-night/60">Phone</dt><dd>{m.phone || '—'}</dd>
            <dt className="text-night/60">Gender</dt><dd>{GENDERS.find((g) => g.value === m.gender)?.label}</dd>
            <dt className="text-night/60">Voice part</dt><dd>{m.voice_part || '—'}</dd>
            <dt className="text-night/60">Joined</dt><dd>{fmtDate(m.joined_on) || '—'}</dd>
            {m.left_on && <><dt className="text-night/60">Left</dt><dd>{fmtDate(m.left_on)}</dd></>}
          </dl>
        </Card>
        {seesSensitive && (
          <Card title="Sensitive details">
            <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
              <dt className="text-night/60">Date of birth</dt><dd>{fmtDate(p?.date_of_birth) || '—'}</dd>
              <dt className="text-night/60">Address</dt><dd className="whitespace-pre-line">{p?.address || '—'}</dd>
              <dt className="text-night/60">Occupation</dt><dd>{p?.occupation || '—'}</dd>
              <dt className="text-night/60">Emergency contact</dt><dd>{[p?.emergency_contact_name, p?.emergency_contact_phone].filter(Boolean).join(', ') || '—'}</dd>
              <dt className="text-night/60">Officers' notes</dt><dd className="whitespace-pre-line">{data.data!.n?.notes || '—'}</dd>
            </dl>
          </Card>
        )}
        <Card title="History" className="lg:col-span-2">
          {!data.data!.h.length ? <p className="text-sm text-night/60">No history yet.</p> : (
            <Table head={['When', 'Change', 'Reason', 'By']}>
              {data.data!.h.map((h) => (
                <tr key={h.id}>
                  <Td className="whitespace-nowrap text-night/70">{fmtDate(h.effective_date)}</Td>
                  <Td>{historyText(h)}</Td>
                  <Td className="text-night/70">{h.reason}</Td>
                  <Td className="text-night/70">{h.changed_by_name}<span className="block text-xs">{fmtDateTime(h.at)}</span></Td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
      </div>

      <Modal open={editing} onClose={() => setEditing(false)} title="Edit details" wide>
        <MemberForm key={String(editing)} member={m} priv={p} notes={data.data!.n?.notes} onDone={() => { setEditing(false); reload() }} />
      </Modal>
      <Modal open={statusOpen} onClose={() => setStatusOpen(false)} title="Change status">
        <StatusForm key={String(statusOpen)} member={m} onDone={() => { setStatusOpen(false); reload() }} />
      </Modal>
      <Modal open={sectionOpen} onClose={() => setSectionOpen(false)} title="Change section">
        <SectionMove key={String(sectionOpen)} member={m} onDone={() => { setSectionOpen(false); reload() }} />
      </Modal>
      <ReasonModal
        open={archiving}
        onClose={() => setArchiving(false)}
        title={m.archived ? 'Restore this record' : 'Archive this record'}
        body={m.archived ? 'The record returns to the register.' : 'Use this for records added by mistake or duplicates. To record that someone left, change their status to Exited instead. Nothing is deleted.'}
        confirmLabel={m.archived ? 'Restore' : 'Archive'}
        danger={!m.archived}
        requireReason={!m.archived}
        onConfirm={async (reason) => { await rpc('member_archive', { p_choir: choir.id, p_id: m.id, p_archived: !m.archived, p_reason: reason }); reload() }}
      />
    </>
  )
}

function historyText(h: History) {
  switch (h.kind) {
    case 'created': return `Added to the register as ${statusLabel(h.to_value)}`
    case 'status': return `Status: ${statusLabel(h.from_value)} → ${statusLabel(h.to_value)}`
    case 'section': return `Section: ${h.from_value} → ${h.to_value}`
    case 'number': return h.from_value ? `Member number: ${h.from_value} → ${h.to_value}` : `Member number ${h.to_value} issued`
    case 'linked': return `Linked to the login ${h.to_value}`
    case 'archived': return 'Record archived'
    case 'restored': return 'Record restored'
    default: return h.kind
  }
}

function StatusForm({ member, onDone }: { member: Member; onDone: () => void }) {
  const { choir } = useChoir()
  const [status, setStatus] = useState(MEMBER_STATUSES.find((s) => s !== member.status)!)
  const [date, setDate] = useState(new Date().toISOString().slice(0, 10))
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const needsReason = ['exited', 'alumni', 'inactive'].includes(status)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('member_set_status', { p_choir: choir.id, p_id: member.id, p_status: status, p_effective: date, p_reason: reason }); onDone() }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <p className="text-sm">Current status: <StatusBadge status={member.status} /></p>
      <Select label="New status" value={status} onChange={(e) => setStatus(e.target.value)} options={MEMBER_STATUSES.filter((s) => s !== member.status).map((s) => ({ value: s, label: statusLabel(s) }))} />
      <TextInput label="Effective date" type="date" required max={new Date().toISOString().slice(0, 10)} value={date} onChange={(e) => setDate(e.target.value)} />
      <TextArea label={needsReason ? 'Reason' : 'Reason (optional)'} required={needsReason} maxLength={500} value={reason} onChange={(e) => setReason(e.target.value)} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Change status</Button></div>
    </form>
  )
}

function SectionMove({ member, onDone }: { member: Member; onDone: () => void }) {
  const { choir, sections } = useChoir()
  const [section, setSection] = useState(member.section_id ?? '')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('member_set_section', { p_choir: choir.id, p_id: member.id, p_section: section || null, p_reason: reason }); onDone() }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <Select label="Section" value={section} onChange={(e) => setSection(e.target.value)} options={[{ value: '', label: 'No section' }, ...sections.filter((s) => s.active || s.id === member.section_id).map((s) => ({ value: s.id, label: s.name }))]} />
      <TextInput label="Reason (optional)" maxLength={500} value={reason} onChange={(e) => setReason(e.target.value)} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Move</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------
const FIELDS: { key: string; label: string; guess: RegExp; sensitive?: boolean }[] = [
  { key: 'full_name', label: 'Full name', guess: /^(full ?name|name|member name)$/i },
  { key: 'member_number', label: 'Member number', guess: /(member )?(no|number|id)$/i },
  { key: 'email', label: 'Email', guess: /e-?mail/i },
  { key: 'phone', label: 'Phone', guess: /phone|mobile|tel/i },
  { key: 'section', label: 'Section', guess: /section|part/i },
  { key: 'status', label: 'Status', guess: /status/i },
  { key: 'gender', label: 'Gender', guess: /gender|sex/i },
  { key: 'joined_on', label: 'Date joined', guess: /join/i },
  { key: 'voice_part', label: 'Voice part', guess: /voice/i },
  { key: 'date_of_birth', label: 'Date of birth', guess: /birth|dob/i, sensitive: true },
  { key: 'address', label: 'Address', guess: /address/i, sensitive: true },
  { key: 'occupation', label: 'Occupation', guess: /occupation|job/i, sensitive: true },
  { key: 'emergency_contact_name', label: 'Emergency contact', guess: /emergency.*(name|contact)$/i, sensitive: true },
  { key: 'emergency_contact_phone', label: 'Emergency phone', guess: /emergency.*(phone|tel|number)/i, sensitive: true },
]
type ImportRow = { row: number; name: string; result: string; errors?: string[]; duplicates?: Dup[]; member_number?: string }
type ImportReport = { dry_run: boolean; ok: number; left_out: number; rows: ImportRow[] }

export function MemberImportPage() {
  const { choir, can } = useChoir()
  const qc = useQueryClient()
  const [grid, setGrid] = useState<string[][] | null>(null)
  const [map, setMap] = useState<Record<string, number>>({})
  const [report, setReport] = useState<ImportReport | null>(null)
  const [confirm, setConfirm] = useState<number[]>([])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const fields = FIELDS.filter((f) => !f.sensitive || can('members.view_sensitive'))
  if (!can('members.import') || !can('members.create')) return <EmptyState title="No access" />

  const head = grid?.[0] ?? []
  const body = grid?.slice(1) ?? []
  const mapped = () => body.map((r) => {
    const o: Record<string, string> = {}
    for (const f of fields) if (map[f.key] !== undefined && map[f.key] >= 0) {
      let v = (r[map[f.key]] ?? '').trim()
      if (f.key === 'joined_on' || f.key === 'date_of_birth') v = normDate(v) ?? `invalid:${v}`
      if (f.key === 'status') v = v.toLowerCase().replace(/ /g, '_')
      if (f.key === 'gender') v = ({ m: 'male', f: 'female' } as Record<string, string>)[v.toLowerCase()] ?? v.toLowerCase()
      o[f.key] = v
    }
    return o
  })
  const run = async (dry: boolean) => {
    setBusy(true); setError(null)
    try {
      const r = await rpc<ImportReport>('member_import', { p_choir: choir.id, p_rows: mapped(), p_dry_run: dry, p_confirm: confirm })
      setReport(r)
      if (!dry) qc.invalidateQueries({ queryKey: ['members', choir.id] })
    } catch (e) { setError(e) } finally { setBusy(false) }
  }

  return (
    <>
      <Link to={`/app/c/${choir.id}/members`} className="text-sm font-semibold text-night/60 hover:text-night">← All members</Link>
      <PageHeader title="Import members" subtitle="From a spreadsheet saved as CSV. Every row is checked first; nothing is saved until you press Import." />
      <div className="grid gap-6">
        <Card title="1. Choose the file">
          <input type="file" accept=".csv,text/csv" className="block w-full max-w-full text-sm file:mr-3 file:rounded-lg file:border-0 file:bg-night file:px-3 file:py-2 file:text-paper" onChange={async (e) => {
            const file = e.target.files?.[0]
            setReport(null); setConfirm([]); setError(null)
            if (!file) return
            const g = parseCsv(await file.text())
            if (g.length < 2) return setError(new Error('The file has no rows under the heading row.'))
            if (g.length > 501) return setError(new Error('At most 500 members can be imported at a time. Split the file.'))
            setGrid(g)
            const m: Record<string, number> = {}
            for (const f of FIELDS) { const i = g[0].findIndex((h) => f.guess.test(h.trim())); if (i >= 0 && !Object.values(m).includes(i)) m[f.key] = i }
            setMap(m)
          }} />
          <p className="mt-2 text-xs text-night/60">In Excel: File → Save As → CSV UTF-8. The first row must hold the column names. Dates like 03/04/2020 are read day first (3 April).</p>
        </Card>
        {grid && (
          <Card title="2. Match the columns">
            <div className="grid gap-3 sm:grid-cols-3">
              {fields.map((f) => (
                <Select key={f.key} label={f.label} value={String(map[f.key] ?? -1)} onChange={(e) => { setReport(null); setMap((x) => ({ ...x, [f.key]: Number(e.target.value) })) }}
                  options={[{ value: '-1', label: '(not in the file)' }, ...head.map((h, i) => ({ value: String(i), label: h || `Column ${i + 1}` }))]} />
              ))}
            </div>
            <p className="mt-3 text-sm text-night/65">{body.length} rows found. Sections are matched by name; members without a number get the next free one.</p>
            <div className="mt-4"><Button busy={busy} disabled={map.full_name === undefined || map.full_name < 0} onClick={() => run(true)}>Check the rows</Button></div>
          </Card>
        )}
        <ErrorNote error={error} />
        {report && (
          <Card title={report.dry_run ? '3. Check the result' : 'Import finished'}>
            <Notice tone={report.dry_run ? 'info' : 'success'}>
              {report.dry_run ? `${report.ok} rows are ready to import; ${report.left_out} will be left out unless you fix them.` : `${report.ok} members imported; ${report.left_out} rows left out.`}
            </Notice>
            <div className="mt-4">
              <Table head={['Row', 'Name', 'Result']}>
                {report.rows.map((r) => (
                  <tr key={r.row}>
                    <Td className="text-night/60">{r.row + 1}</Td>
                    <Td>{r.name}</Td>
                    <Td>
                      {r.result === 'error' && <span className="text-accent">{r.errors?.join('; ')}</span>}
                      {r.result === 'duplicate' && (
                        <div>
                          <span>Looks like someone already on the register:</span>
                          <DupList dups={r.duplicates ?? []} />
                          {report.dry_run && <Checkbox label="Import anyway" checked={confirm.includes(r.row)} onChange={(v) => setConfirm((c) => (v ? [...c, r.row] : c.filter((x) => x !== r.row)))} />}
                        </div>
                      )}
                      {r.result === 'ok' && <span className="text-green-700">Ready{r.duplicates?.length ? ' (confirmed duplicate)' : ''}</span>}
                      {r.result === 'saved' && <span className="text-green-700">Imported {r.member_number}</span>}
                    </Td>
                  </tr>
                ))}
              </Table>
            </div>
            {report.dry_run && (
              <div className="mt-4 flex flex-wrap gap-2">
                <Button variant="secondary" busy={busy} onClick={() => run(true)}>Check again</Button>
                <Button busy={busy} disabled={!report.ok && !confirm.length} onClick={() => run(false)}>Import</Button>
              </div>
            )}
          </Card>
        )}
      </div>
    </>
  )
}

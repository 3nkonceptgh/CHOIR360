// Attendance: registers, marking, the member's own record, absence requests, report.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { Badge, Button, Card, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { fmtDate, fmtDateTime } from '../../lib/format'
import { supabase } from '../../lib/supabase'
import { dayLabel, inTz } from '../../lib/time'
import { useChoir } from './Choir'

const MARKS: Record<string, string> = { present: 'Present', late: 'Late', absent: 'Absent', excused: 'Excused', pending: 'Not marked' }
const MARK_TONE: Record<string, string> = { present: 'active', late: 'suspended', absent: 'denied', excused: 'inactive', pending: '' }
type Reg = { id: string; event_id: string; event_title: string; event_date: string; event_category: string; status: string; counts: Record<string, number> | null }
type Absence = { id: string; membership_id: string; member_name: string; start_date: string; end_date: string; reason: string; status: string; reviewed_by_name: string; review_note: string; created_at: string }

export function AttendancePage() {
  const { choir, can, access } = useChoir()
  const anySection = (k: string) => can(k) || Object.values(access.section_perms).some((l) => l.includes(k))
  const reader = anySection('attendance.view') || anySection('attendance.mark')
  const tabs: { value: string; label: string }[] = []
  if (reader) tabs.push({ value: 'registers', label: 'Registers' })
  if (access.membership_id) tabs.push({ value: 'mine', label: 'My attendance' })
  if (can('attendance.approve_absence') || access.membership_id) tabs.push({ value: 'absence', label: 'Absence requests' })
  if (reader) tabs.push({ value: 'report', label: 'Report' })
  const [tab, setTab] = useState(tabs[0]?.value ?? 'mine')
  if (!tabs.length) return <EmptyState title="No access" />
  return (
    <>
      <PageHeader eyebrow="Choir" title="Attendance" />
      <Tabs value={tab} onChange={setTab} tabs={tabs} />
      {tab === 'registers' && <Registers />}
      {tab === 'mine' && <MyAttendance />}
      {tab === 'absence' && <Absences />}
      {tab === 'report' && <Report />}
      <p className="sr-only">{choir.name}</p>
    </>
  )
}

function Registers() {
  const { choir, can, access } = useChoir()
  const qc = useQueryClient()
  const tz = choir.timezone || 'Africa/Accra'
  const canOpen = can('attendance.mark') || Object.values(access.section_perms).some((l) => l.includes('attendance.mark'))
  const list = useQuery({ queryKey: ['registers', choir.id], queryFn: () => rpc<Reg[]>('attendance_list', { p_choir: choir.id }) })
  const since = new Date(Date.now() - 14 * 86400_000).toISOString(), until = new Date(Date.now() + 3 * 3600_000).toISOString()
  const events = useQuery({
    queryKey: ['register-events', choir.id], enabled: canOpen,
    queryFn: () => rows<{ id: string; title: string; starts_at: string; category: string }[]>(supabase.from('events').select('id, title, starts_at, category').eq('choir_id', choir.id).in('status', ['published', 'completed']).gte('starts_at', since).lte('starts_at', until).order('starts_at', { ascending: false })),
  })
  const [error, setError] = useState<unknown>(null)
  const have = new Set((list.data ?? []).map((r) => r.event_id))
  const openable = (events.data ?? []).filter((e) => !have.has(e.id))
  return (
    <div className="grid gap-6">
      {canOpen && (
        <Card title="Open a register">
          <ErrorNote error={error} />
          {!openable.length ? <p className="text-sm text-night/60">No event to take attendance for. A register opens from three hours before a published event and up to two weeks after it.</p> : (
            <ul className="divide-y divide-night/5">
              {openable.map((e) => (
                <li key={e.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
                  <span><strong>{e.title}</strong> <span className="text-night/55">{dayLabel(inTz(e.starts_at, tz).date)} {inTz(e.starts_at, tz).time} · {e.category}</span></span>
                  <Button size="sm" onClick={async () => { setError(null); try { await rpc('attendance_open', { p_choir: choir.id, p_event: e.id }); qc.invalidateQueries({ queryKey: ['registers', choir.id] }) } catch (err) { setError(err) } }}>Open register</Button>
                </li>
              ))}
            </ul>
          )}
        </Card>
      )}
      <Card title="Registers">
        <ErrorNote error={list.error} />
        {list.isLoading ? <Loading /> : !list.data?.length ? <EmptyState title="No registers yet" /> : (
          <Table head={['Event', 'Date', 'Present', 'Late', 'Absent', 'Excused', 'Status']}>
            {list.data.map((r) => (
              <tr key={r.id}>
                <Td><Link className="font-semibold hover:text-accent" to={r.id}>{r.event_title}</Link><span className="block text-xs text-night/55">{r.event_category}</span></Td>
                <Td className="text-night/70">{fmtDate(r.event_date)}</Td>
                <Td>{r.counts?.present ?? 0}</Td><Td>{r.counts?.late ?? 0}</Td><Td>{r.counts?.absent ?? 0}</Td><Td>{r.counts?.excused ?? 0}</Td>
                <Td><StatusBadge status={r.status === 'open' ? 'active' : r.status === 'closed' ? 'suspended' : 'archived'} /> {r.status}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </div>
  )
}

type RegisterData = {
  id: string; event_title: string; event_date: string; status: string; opened_by_name: string; closed_by_name: string; closed_at: string | null
  rows: { membership_id: string; name: string; section_name: string; mark: { status: string; by?: string; reason?: string }; can_mark: boolean }[]
  limited_to_sections: string[] | null; can: { edit: boolean; close: boolean }
}

export function RegisterPage() {
  const { registerId = '' } = useParams()
  const { choir } = useChoir()
  const qc = useQueryClient()
  const key = ['register', registerId]
  const data = useQuery({ queryKey: key, queryFn: () => rpc<RegisterData>('attendance_get', { p_choir: choir.id, p_id: registerId }) })
  const [pending, setPending] = useState<Record<string, string>>({})
  const [reason, setReason] = useState('')
  const [action, setAction] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { setPending({}); qc.invalidateQueries({ queryKey: key }); qc.invalidateQueries({ queryKey: ['registers', choir.id] }) }
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const r = data.data!
  const closed = r.status === 'closed'
  const editable = r.status === 'open' || (closed && r.can.edit)
  const set = (id: string, status: string) => setPending((p) => ({ ...p, [id]: status }))
  const changes = Object.entries(pending)

  return (
    <>
      <Link to={`/app/c/${choir.id}/attendance`} className="text-sm font-semibold text-night/60 hover:text-night">← Attendance</Link>
      <PageHeader title={r.event_title} subtitle={<>{dayLabel(r.event_date)} · register {r.status}{r.limited_to_sections ? ' · your section only' : ''}</>}
        actions={<>
          {r.status === 'open' && r.can.close && <Button onClick={() => setAction('close')}>Close register</Button>}
          {closed && r.can.edit && <><Button variant="secondary" onClick={() => setAction('reopen')}>Reopen</Button><Button variant="ghost" onClick={() => setAction('lock')}>Lock</Button></>}
        </>} />
      {closed && <div className="mb-4"><Notice>Closed by {r.closed_by_name} on {fmtDateTime(r.closed_at)}. {r.can.edit ? 'Corrections need a reason and are recorded.' : 'Only officers who can correct registers may change it now.'}</Notice></div>}
      {r.status === 'locked' && <div className="mb-4"><Notice>This register is locked.</Notice></div>}
      <ErrorNote error={error} className="mb-4" />
      <Card>
        {!r.rows.length ? <EmptyState title="Nobody on this register" /> : (
          <ul className="divide-y divide-night/5">
            {r.rows.map((row) => {
              const current = pending[row.membership_id] ?? row.mark.status
              const can = editable && (closed ? r.can.edit : row.can_mark)
              return (
                <li key={row.membership_id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                  <span className="text-sm"><strong>{row.name}</strong> <span className="text-night/55">{row.section_name}</span>
                    {row.mark.status === 'excused' && row.mark.by === 'Absence request' && <span className="block text-xs text-night/55">Excused by an approved absence request</span>}</span>
                  {can ? (
                    <span className="flex flex-wrap gap-1" role="group" aria-label={`Mark ${row.name}`}>
                      {(['present', 'late', 'absent', 'excused'] as const).map((s) => (
                        <button key={s} type="button" onClick={() => set(row.membership_id, s)} aria-pressed={current === s}
                          className={`rounded-lg border px-2.5 py-1 text-xs font-semibold ${current === s ? 'border-night bg-night text-paper' : 'border-night/20 hover:border-night/40'}`}>{MARKS[s]}</button>
                      ))}
                    </span>
                  ) : <Badge tone={MARK_TONE[current]}>{MARKS[current]}</Badge>}
                </li>
              )
            })}
          </ul>
        )}
        {editable && changes.length > 0 && (
          <div className="mt-4 flex flex-wrap items-end gap-3 border-t border-night/10 pt-4">
            {closed && <TextInput className="flex-1" label="Reason for the correction" required value={reason} onChange={(e) => setReason(e.target.value)} />}
            <Button busy={busy} onClick={async () => {
              setBusy(true); setError(null)
              try { await rpc('attendance_mark', { p_choir: choir.id, p_id: r.id, p_marks: changes.map(([membership_id, status]) => ({ membership_id, status })), p_reason: reason }); setReason(''); reload() }
              catch (e) { setError(e) } finally { setBusy(false) }
            }}>Save {changes.length} mark{changes.length > 1 ? 's' : ''}</Button>
          </div>
        )}
      </Card>
      <ReasonModal open={!!action} onClose={() => setAction(null)} title={action === 'close' ? 'Close the register' : action === 'reopen' ? 'Reopen the register' : 'Lock the register'}
        body={action === 'close' ? 'Everyone not yet marked will be marked absent.' : action === 'lock' ? 'Nothing can change after this.' : 'Marking becomes possible again.'}
        confirmLabel="Confirm" requireReason={action === 'reopen'}
        onConfirm={async (why) => { if (changes.length) throw new Error('Save or discard the unsaved marks first.'); await rpc('attendance_set_status', { p_choir: choir.id, p_id: r.id, p_action: action, p_reason: why }); reload() }} />
    </>
  )
}

function MyAttendance() {
  const { choir } = useChoir()
  const data = useQuery({ queryKey: ['att-mine', choir.id], queryFn: () => rpc<{ rows: { event_title: string; event_date: string; status: string }[] }>('attendance_mine', { p_choir: choir.id }) })
  if (data.isLoading) return <Loading />
  const rowsMine = data.data?.rows ?? []
  const count = (s: string) => rowsMine.filter((r) => r.status === s).length
  const counted = rowsMine.filter((r) => r.status !== 'pending').length
  return (
    <div className="grid gap-6">
      <Card title="Summary">
        <p className="text-sm">{counted ? `${Math.round(((count('present') + count('late')) / counted) * 100)}% attended` : 'Nothing recorded yet'} · {count('present')} present · {count('late')} late · {count('absent')} absent · {count('excused')} excused</p>
      </Card>
      <Card title="Events">
        {!rowsMine.length ? <EmptyState title="No registers include you yet" /> : (
          <Table head={['Event', 'Date', 'Mark']}>
            {rowsMine.map((r, i) => <tr key={i}><Td>{r.event_title}</Td><Td className="text-night/70">{fmtDate(r.event_date)}</Td><Td><Badge tone={MARK_TONE[r.status]}>{MARKS[r.status]}</Badge></Td></tr>)}
          </Table>
        )}
      </Card>
    </div>
  )
}

function Absences() {
  const { choir, can, access } = useChoir()
  const qc = useQueryClient()
  const list = useQuery({ queryKey: ['absences', choir.id], queryFn: () => rows<Absence[]>(supabase.from('absence_requests').select('*').eq('choir_id', choir.id).order('created_at', { ascending: false })) })
  const [asking, setAsking] = useState(false)
  const [deciding, setDeciding] = useState<{ a: Absence; decision: string } | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => qc.invalidateQueries({ queryKey: ['absences', choir.id] })
  const officer = can('attendance.approve_absence')
  return (
    <Card title={officer ? 'Absence requests' : 'My absence requests'} actions={access.membership_id && <Button size="sm" onClick={() => setAsking(true)}>Ask to be excused</Button>}>
      <ErrorNote error={error} />
      {list.isLoading ? <Loading /> : !list.data?.length ? <EmptyState title="No requests" /> : (
        <Table head={['Member', 'Dates', 'Reason', 'Status', '']}>
          {list.data.map((a) => {
            const own = a.membership_id === access.membership_id
            return (
              <tr key={a.id}>
                <Td className="font-medium">{a.member_name}</Td>
                <Td className="whitespace-nowrap text-night/70">{fmtDate(a.start_date)}{a.end_date !== a.start_date ? ` – ${fmtDate(a.end_date)}` : ''}</Td>
                <Td className="text-night/70">{a.reason}{a.review_note && <span className="block text-xs">Reply: {a.review_note}</span>}</Td>
                <Td><StatusBadge status={a.status === 'approved' ? 'active' : a.status === 'pending' ? 'suspended' : 'inactive'} /> {a.status}</Td>
                <Td className="whitespace-nowrap text-right">
                  {a.status === 'pending' && officer && !own && <><Button size="sm" onClick={() => setDeciding({ a, decision: 'approve' })}>Approve</Button> <Button size="sm" variant="secondary" onClick={() => setDeciding({ a, decision: 'decline' })}>Decline</Button></>}
                  {a.status === 'pending' && own && <Button size="sm" variant="ghost" onClick={async () => { setError(null); try { await rpc('absence_decide', { p_choir: choir.id, p_id: a.id, p_decision: 'withdraw', p_note: '' }); reload() } catch (e) { setError(e) } }}>Withdraw</Button>}
                </Td>
              </tr>
            )
          })}
        </Table>
      )}
      <Modal open={asking} onClose={() => setAsking(false)} title="Ask to be excused">{asking && <AbsenceForm onDone={() => { setAsking(false); reload() }} />}</Modal>
      <ReasonModal open={!!deciding} onClose={() => setDeciding(null)} title={deciding?.decision === 'approve' ? 'Approve the request' : 'Decline the request'}
        body={deciding?.decision === 'approve' ? 'The member is marked excused on any register for those days.' : 'The member will see your note.'}
        confirmLabel="Confirm" requireReason={deciding?.decision === 'decline'}
        onConfirm={async (note) => { await rpc('absence_decide', { p_choir: choir.id, p_id: deciding!.a.id, p_decision: deciding!.decision, p_note: note }); reload() }} />
    </Card>
  )
}

function AbsenceForm({ onDone }: { onDone: () => void }) {
  const { choir } = useChoir()
  const [start, setStart] = useState('')
  const [end, setEnd] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('absence_request', { p_choir: choir.id, p_start: start, p_end: end || start, p_reason: reason }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="From" type="date" required value={start} onChange={(e) => setStart(e.target.value)} />
        <TextInput label="Until (optional)" type="date" value={end} onChange={(e) => setEnd(e.target.value)} />
      </div>
      <TextArea label="Reason" required minLength={3} maxLength={1000} value={reason} onChange={(e) => setReason(e.target.value)} hint="Seen only by you and the officers who decide requests." />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Send request</Button></div>
    </form>
  )
}

function Report() {
  const { choir } = useChoir()
  const today = new Date().toISOString().slice(0, 10)
  const [from, setFrom] = useState(`${today.slice(0, 4)}-01-01`)
  const [to, setTo] = useState(today)
  const data = useQuery({ queryKey: ['att-report', choir.id, from, to], queryFn: () => rpc<{ name: string; section_name: string; present: number; late: number; absent: number; excused: number; expected: number }[]>('attendance_report', { p_choir: choir.id, p_from: from, p_to: to }) })
  return (
    <Card title="Attendance by member">
      <div className="mb-4 grid gap-3 sm:grid-cols-2">
        <TextInput label="From" type="date" value={from} onChange={(e) => setFrom(e.target.value)} />
        <TextInput label="To" type="date" value={to} onChange={(e) => setTo(e.target.value)} />
      </div>
      <ErrorNote error={data.error} />
      {data.isLoading ? <Loading /> : !data.data?.length ? <EmptyState title="No closed registers in this period" /> : (
        <Table head={['Member', 'Section', 'Present', 'Late', 'Absent', 'Excused', 'Rate']}>
          {data.data.map((r, i) => {
            const counted = r.present + r.late + r.absent
            return <tr key={i}><Td className="font-medium">{r.name}</Td><Td>{r.section_name || '—'}</Td><Td>{r.present}</Td><Td>{r.late}</Td><Td>{r.absent}</Td><Td>{r.excused}</Td><Td>{counted ? `${Math.round(((r.present + r.late) / counted) * 100)}%` : '—'}</Td></tr>
          })}
        </Table>
      )}
    </Card>
  )
}

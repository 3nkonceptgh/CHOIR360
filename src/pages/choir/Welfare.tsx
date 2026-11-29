// Welfare: confidential cases, visible only to the people named on each case.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { Badge, Button, Card, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from '../../components/ui'
import { rpc } from '../../lib/api'
import { download, toCsv } from '../../lib/csv'
import { fmtDate, fmtDateTime, statusLabel } from '../../lib/format'
import { fmtMoney, toMinor } from '../../lib/money'
import { useChoir } from './Choir'

type CaseRow = { id: string; case_number: string; subject_membership_id: string | null; subject_name: string; case_type: string; sensitivity: string; status: string; assigned_name: string; opened_at: string; closed_at: string | null; my_level: string; my_access_until: string | null }
type ListData = { cases: CaseRow[]; closed_count: number; other_count: number; emergency_candidates: { id: string; case_number: string; status: string; opened_at: string }[]; can: { create: boolean; summary: boolean; export: boolean; emergency: boolean } }
type Options = { case_types: string[]; members: { id: string; full_name: string; member_number: string }[]; officers: { id: string; name: string; manage: boolean }[]; currency: string }
type WAction = { id: string; action_type: string; action_date: string; notes: string; amount_minor: number; support_status: string; decided_by_name: string; decision_note: string; created_by_name: string; created_by_me: boolean; at: string; payment: { number: string; status: string } | null }
type WAccess = { id: string; person_name: string; level: string; expires_at: string | null; granted_by_name: string; reason: string; is_me: boolean }
type CaseData = CaseRow & { summary: string; outcome: string; retention: string; created_by_name: string; assigned_to: string | null; currency: string; actions: WAction[]; access: WAccess[]; can: { manage: boolean; approve_support: boolean; emergency: boolean } }
type Summary = { year: number; opened: string; closed: string; open_now: string; by_status: { label: string; count: string }[]; by_type: { label: string; count: string }[] }

const STATUSES = ['open', 'assigned', 'in_progress', 'resolved']
const ACTION_TYPES = ['note', 'contact', 'visit', 'referral', 'other']

export function WelfarePage() {
  const { choir } = useChoir()
  const [tab, setTab] = useState<'open' | 'closed' | 'summary'>('open')
  const [adding, setAdding] = useState(false)
  const [emergency, setEmergency] = useState<string | null>(null)
  const [error, setError] = useState<unknown>(null)
  const nav = useNavigate()
  const data = useQuery({ queryKey: ['welfare', choir.id, tab === 'closed'], queryFn: () => rpc<ListData>('welfare_list', { p_choir: choir.id, p_closed: tab === 'closed' }) })
  if (data.isLoading) return <Loading />
  if (data.error) return <><PageHeader eyebrow="Choir" title="Welfare" /><ErrorNote error={data.error} /><p className="mt-3 text-sm text-night/60">Welfare is open only to the choir's welfare roles.</p></>
  const d = data.data!
  const exportCases = async () => {
    setError(null)
    try {
      const r = await rpc<{ denied?: boolean; rows?: Record<string, unknown>[] }>('welfare_export', { p_choir: choir.id })
      if (r.denied || !r.rows) throw new Error('Exporting welfare records needs a permission given to named people only.')
      const cols = ['case_number', 'subject_name', 'case_type', 'sensitivity', 'status', 'assigned_name', 'opened', 'closed', 'retention']
      download(`${choir.slug}-welfare-${new Date().toISOString().slice(0, 10)}.csv`, toCsv(r.rows, cols.map((k) => ({ key: k, label: statusLabel(k) }))))
    } catch (e) { setError(e) }
  }
  return (
    <>
      <PageHeader eyebrow="Choir" title="Welfare" subtitle="Confidential. You see only the cases you are named on, and every opening is recorded."
        actions={<>{d.can.export && <Button variant="secondary" onClick={exportCases}>Export my cases</Button>}{d.can.create && <Button onClick={() => setAdding(true)}>Open a case</Button>}</>} />
      <ErrorNote error={error} className="mb-4" />
      <div className="mb-5"><Tabs value={tab} onChange={setTab} tabs={[{ value: 'open', label: 'Open cases' }, { value: 'closed', label: `Closed (${d.closed_count})` }, ...(d.can.summary ? [{ value: 'summary' as const, label: 'Summary' }] : [])]} /></div>
      {tab === 'summary' ? <WelfareSummary /> : (
        <div className="grid gap-6">
          {!d.cases.length ? <EmptyState title={tab === 'open' ? 'No open cases for you' : 'No closed cases'}>{d.other_count > 0 ? `${d.other_count} other case${d.other_count === 1 ? '' : 's'} in this choir ${d.other_count === 1 ? 'is' : 'are'} not shared with you.` : 'Cases you open or are named on appear here.'}</EmptyState> : (
            <Card>
              <Table head={['Case', 'Member', 'Status', 'Assigned', 'Opened']}>
                {d.cases.map((c) => (
                  <tr key={c.id}>
                    <Td><Link className="font-semibold hover:text-accent" to={c.id}>{c.case_number}</Link> {c.sensitivity === 'high' && <Badge tone="warn">High</Badge>} {c.my_level === 'emergency' && <Badge tone="warn">Emergency access</Badge>}<span className="block text-xs text-night/55">{c.case_type}</span></Td>
                    <Td>{c.subject_name}</Td>
                    <Td><StatusBadge status={c.status} /></Td>
                    <Td>{c.assigned_name || '—'}</Td>
                    <Td className="whitespace-nowrap">{fmtDate(c.opened_at)}</Td>
                  </tr>
                ))}
              </Table>
              {d.other_count > 0 && <p className="mt-3 text-xs text-night/55">{d.other_count} other case{d.other_count === 1 ? '' : 's'} not shared with you.</p>}
            </Card>
          )}
          {d.can.emergency && d.emergency_candidates.length > 0 && (
            <Card title="Emergency access (Super Administrator)">
              <p className="mb-3 text-sm text-night/65">Opening a case you are not named on needs a written justification. It lasts 24 hours, is recorded, and the people running the case are told.</p>
              <Table head={['Case', 'Status', 'Opened', '']}>
                {d.emergency_candidates.map((c) => (
                  <tr key={c.id}><Td className="font-semibold">{c.case_number}</Td><Td>{statusLabel(c.status)}</Td><Td>{fmtDate(c.opened_at)}</Td><Td><Button size="sm" variant="danger" onClick={() => setEmergency(c.id)}>Emergency access</Button></Td></tr>
                ))}
              </Table>
            </Card>
          )}
        </div>
      )}
      <Modal open={adding} onClose={() => setAdding(false)} title="Open a welfare case" wide>{adding && <CaseForm onDone={(id) => { setAdding(false); if (id) nav(id) }} />}</Modal>
      <ReasonModal open={!!emergency} onClose={() => setEmergency(null)} title="Emergency access" confirmLabel="Open for 24 hours" danger
        body="Write why this case must be opened now. The justification is recorded and shown to the people running the case."
        onConfirm={async (r) => { const res = await rpc<{ denied?: boolean }>('welfare_emergency', { p_choir: choir.id, p_id: emergency, p_reason: r }); if (res.denied) throw new Error('Only the Super Administrator can use emergency access.'); nav(emergency!) }} />
    </>
  )
}

function WelfareSummary() {
  const { choir } = useChoir()
  const [year, setYear] = useState(new Date().getFullYear())
  const s = useQuery({ queryKey: ['welfare-summary', choir.id, year], queryFn: () => rpc<Summary>('welfare_summary', { p_choir: choir.id, p_year: year }) })
  if (s.isLoading) return <Loading />
  if (s.error) return <ErrorNote error={s.error} />
  const d = s.data!
  return (
    <Card title={`Welfare in ${d.year}`} actions={<Select label="Year" value={String(year)} onChange={(e) => setYear(Number(e.target.value))} options={[0, 1, 2, 3].map((n) => ({ value: String(new Date().getFullYear() - n), label: String(new Date().getFullYear() - n) }))} />}>
      <p className="mb-4 text-sm text-night/65">Counts only, with no names. Numbers below 3 are shown as "fewer than 3" so no one can be identified.</p>
      <div className="grid gap-3 sm:grid-cols-3">
        {[['Opened', d.opened], ['Closed', d.closed], ['Open now', d.open_now]].map(([l, v]) => <div key={l} className="rounded-xl border border-night/10 p-4"><div className="text-xs font-semibold uppercase tracking-wide text-night/55">{l}</div><div className="mt-1 font-display text-xl font-bold">{v}</div></div>)}
      </div>
      <div className="mt-5 grid gap-5 sm:grid-cols-2">
        <div><h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-accent">By status (all years)</h3><ul className="text-sm">{d.by_status.map((r) => <li key={r.label} className="flex justify-between py-0.5"><span>{statusLabel(r.label)}</span><span>{r.count}</span></li>)}</ul></div>
        <div><h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-accent">By type</h3>{!d.by_type.length ? <p className="text-sm text-night/60">None.</p> : <ul className="text-sm">{d.by_type.map((r) => <li key={r.label} className="flex justify-between py-0.5"><span>{r.label}</span><span>{r.count}</span></li>)}</ul>}</div>
      </div>
    </Card>
  )
}

function CaseForm({ current, onDone }: { current?: CaseData; onDone: (id?: string) => void }) {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const opts = useQuery({ queryKey: ['welfare-opts', choir.id], queryFn: () => rpc<Options>('welfare_options', { p_choir: choir.id }) })
  const [f, setF] = useState({ subject_membership_id: current?.subject_membership_id ?? '', case_type: current?.case_type ?? '', summary: current?.summary ?? '', sensitivity: current?.sensitivity ?? 'standard', assigned_to: current?.assigned_to ?? '', status: current?.status ?? 'open' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  if (opts.isLoading) return <Loading />
  if (opts.error) return <ErrorNote error={opts.error} />
  const o = opts.data!
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        if (current) {
          await rpc('welfare_update', { p_choir: choir.id, p_id: current.id, p: { case_type: f.case_type, summary: f.summary, sensitivity: f.sensitivity, status: f.status, assigned_to: f.assigned_to } })
          qc.invalidateQueries({ queryKey: ['welfare-case', current.id] }); qc.invalidateQueries({ queryKey: ['welfare', choir.id] })
          onDone()
        } else {
          const r = await rpc<{ id: string }>('welfare_create', { p_choir: choir.id, p: f })
          qc.invalidateQueries({ queryKey: ['welfare', choir.id] })
          onDone(r.id)
        }
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        {current ? <TextInput label="Member" value={current.subject_name} disabled /> :
          <Select label="Member" required value={f.subject_membership_id} onChange={(e) => setF({ ...f, subject_membership_id: e.target.value })} options={[{ value: '', label: 'Choose' }, ...o.members.map((m) => ({ value: m.id, label: `${m.full_name}${m.member_number ? ` (${m.member_number})` : ''}` }))]} />}
        <Select label="Type" required value={f.case_type} onChange={(e) => setF({ ...f, case_type: e.target.value })} options={[{ value: '', label: 'Choose' }, ...o.case_types.map((t) => ({ value: t, label: t }))]} />
        <Select label="Assigned officer" value={f.assigned_to} onChange={(e) => setF({ ...f, assigned_to: e.target.value })} options={[{ value: '', label: current ? 'Keep as is' : 'Not yet' }, ...o.officers.filter((p) => p.manage).map((p) => ({ value: p.id, label: p.name }))]} />
        <Select label="Sensitivity" value={f.sensitivity} onChange={(e) => setF({ ...f, sensitivity: e.target.value })} options={[{ value: 'standard', label: 'Standard' }, { value: 'high', label: 'High (urgent notices)' }]} />
        {current && <Select label="Status" value={f.status} onChange={(e) => setF({ ...f, status: e.target.value })} options={STATUSES.map((s) => ({ value: s, label: statusLabel(s) }))} />}
        <TextArea className="sm:col-span-2" label="Summary" required minLength={5} maxLength={4000} rows={5} value={f.summary} onChange={(e) => setF({ ...f, summary: e.target.value })} />
      </div>
      {!current && <Notice>You and the assigned officer will be named on the case. Nobody else sees it unless one of you shares it.</Notice>}
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>{current ? 'Save' : 'Open case'}</Button></div>
    </form>
  )
}

export function WelfareCasePage() {
  const { caseId = '' } = useParams()
  const { choir } = useChoir()
  const qc = useQueryClient()
  const key = ['welfare-case', caseId]
  const data = useQuery({ queryKey: key, queryFn: () => rpc<CaseData>('welfare_get', { p_choir: choir.id, p_id: caseId }), staleTime: Infinity })
  const [modal, setModal] = useState<'edit' | 'action' | 'support' | 'share' | 'close' | null>(null)
  const [decline, setDecline] = useState<string | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { qc.invalidateQueries({ queryKey: key }); qc.invalidateQueries({ queryKey: ['welfare', choir.id] }) }
  const call = async (fn: string, args: Record<string, unknown>) => { setError(null); try { const r = await rpc(fn, { p_choir: choir.id, p_id: caseId, ...args }); reload(); return r } catch (e) { setError(e); throw e } }
  if (data.isLoading) return <Loading />
  if (data.error) return <><Link to={`/app/c/${choir.id}/welfare`} className="text-sm font-semibold text-night/60">← Welfare</Link><div className="mt-4"><ErrorNote error={data.error} /></div></>
  const c = data.data!
  return (
    <>
      <Link to={`/app/c/${choir.id}/welfare`} className="text-sm font-semibold text-night/60 hover:text-night">← Welfare</Link>
      <PageHeader title={`${c.case_number} · ${c.subject_name}`} subtitle={<>{c.case_type} · opened {fmtDate(c.opened_at)} by {c.created_by_name} <StatusBadge status={c.status} /> {c.sensitivity === 'high' && <Badge tone="warn">High sensitivity</Badge>}</>}
        actions={c.can.manage && <>
          <Button variant="secondary" onClick={() => setModal('edit')}>Edit</Button>
          <Button variant="secondary" onClick={() => setModal('close')}>Close case</Button>
        </>} />
      {c.can.emergency && <div className="mb-4"><Notice tone="warn">You are using emergency access{c.my_access_until ? ` until ${fmtDateTime(c.my_access_until)}` : ''}. Everything you do is recorded.</Notice></div>}
      {c.my_level === 'view' && <div className="mb-4"><Notice>You can read this case{c.my_access_until ? ` until ${fmtDateTime(c.my_access_until)}` : ''}, not change it.</Notice></div>}
      <ErrorNote error={error} className="mb-4" />
      <div className="grid gap-6 lg:grid-cols-3">
        <div className="grid gap-6 lg:col-span-2">
          <Card title="Summary"><p className="whitespace-pre-wrap text-sm">{c.summary}</p>{c.status === 'closed' && <p className="mt-3 text-sm"><strong>Outcome:</strong> {c.outcome} <span className="text-night/55">(record kept: {c.retention})</span></p>}</Card>
          <Card title="What has been done" actions={c.can.manage && <><Button size="sm" variant="secondary" onClick={() => setModal('support')}>Propose support</Button> <Button size="sm" onClick={() => setModal('action')}>Add note</Button></>}>
            {!c.actions.length ? <p className="text-sm text-night/60">Nothing recorded yet.</p> : (
              <ul className="divide-y divide-night/5">
                {c.actions.map((a) => (
                  <li key={a.id} className="py-3 text-sm">
                    <div className="flex flex-wrap items-center gap-2"><strong>{statusLabel(a.action_type)}</strong><span className="text-night/55">{fmtDate(a.action_date)} · {a.created_by_name}</span>
                      {a.action_type === 'support' && <><span className="font-semibold">{fmtMoney(a.amount_minor, c.currency)}</span><StatusBadge status={a.support_status} /></>}
                    </div>
                    <p className="mt-1 whitespace-pre-wrap">{a.notes}</p>
                    {a.decided_by_name && <p className="mt-1 text-xs text-night/55">{statusLabel(a.support_status)} by {a.decided_by_name}{a.decision_note ? `: ${a.decision_note}` : ''}</p>}
                    {a.payment && <p className="mt-1 text-xs text-night/55">Payment {a.payment.number}: {statusLabel(a.payment.status)} in finance</p>}
                    {a.support_status === 'proposed' && c.can.approve_support && (a.created_by_me
                      ? <p className="mt-2 text-xs text-night/55">You proposed this, so another person must decide it.</p>
                      : <div className="mt-2 flex gap-2"><Button size="sm" onClick={() => call('welfare_support_decide', { p_action: a.id, p_decision: 'approve', p_note: '' }).catch(() => undefined)}>Approve support</Button><Button size="sm" variant="secondary" onClick={() => setDecline(a.id)}>Decline</Button></div>)}
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </div>
        <Card title="Who can see this case" actions={c.can.manage && <Button size="sm" variant="secondary" onClick={() => setModal('share')}>Share</Button>}>
          {!c.can.manage ? <p className="text-sm text-night/60">Only the people running the case see this list.</p> : (
            <ul className="space-y-2 text-sm">
              {c.access.map((x) => (
                <li key={x.id} className="flex items-start justify-between gap-2">
                  <span><strong>{x.person_name}</strong>{x.is_me && ' (you)'}<span className="block text-xs text-night/55">{x.level === 'manage' ? 'Runs the case' : x.level === 'view' ? 'Can read' : 'Emergency access'}{x.expires_at ? ` · until ${fmtDateTime(x.expires_at)}` : ''}{x.reason ? ` · ${x.reason}` : ''}</span></span>
                  {x.level !== 'emergency' && c.status !== 'closed' && <Button size="sm" variant="secondary" onClick={() => call('welfare_revoke', { p_access: x.id }).catch(() => undefined)}>Remove</Button>}
                </li>
              ))}
            </ul>
          )}
        </Card>
      </div>
      <Modal open={modal === 'edit'} onClose={() => setModal(null)} title="Edit case" wide>{modal === 'edit' && <CaseForm current={c} onDone={() => setModal(null)} />}</Modal>
      <Modal open={modal === 'action'} onClose={() => setModal(null)} title="Record what was done">{modal === 'action' && <ActionForm onSave={async (p) => { await call('welfare_action_add', { p }); setModal(null) }} />}</Modal>
      <Modal open={modal === 'support'} onClose={() => setModal(null)} title="Propose support">{modal === 'support' && <SupportForm currency={c.currency} onSave={async (amount, notes) => { await call('welfare_support_propose', { p_amount_minor: amount, p_notes: notes }); setModal(null) }} />}</Modal>
      <Modal open={modal === 'share'} onClose={() => setModal(null)} title="Share this case">{modal === 'share' && <ShareForm onSave={async (args) => { await call('welfare_grant', args); setModal(null) }} />}</Modal>
      <Modal open={modal === 'close'} onClose={() => setModal(null)} title="Close case">{modal === 'close' && <CloseForm onSave={async (outcome, retention) => { await call('welfare_close', { p_outcome: outcome, p_retention: retention }); setModal(null) }} />}</Modal>
      <ReasonModal open={!!decline} onClose={() => setDecline(null)} title="Decline support" confirmLabel="Decline" danger onConfirm={(r) => call('welfare_support_decide', { p_action: decline, p_decision: 'decline', p_note: r })} />
    </>
  )
}

function useSubmit() {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const run = async (fn: () => Promise<unknown>) => { setBusy(true); setError(null); try { await fn() } catch (e) { setError(e) } finally { setBusy(false) } }
  return { busy, error, run, setError }
}

function ActionForm({ onSave }: { onSave: (p: Record<string, string>) => Promise<void> }) {
  const [f, setF] = useState({ action_type: 'note', action_date: new Date().toISOString().slice(0, 10), notes: '' })
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(() => onSave(f)) }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <Select label="What was done" value={f.action_type} onChange={(e) => setF({ ...f, action_type: e.target.value })} options={ACTION_TYPES.map((t) => ({ value: t, label: statusLabel(t) }))} />
        <TextInput label="Date" type="date" max={new Date().toISOString().slice(0, 10)} value={f.action_date} onChange={(e) => setF({ ...f, action_date: e.target.value })} />
      </div>
      <TextArea label="Notes" required minLength={2} maxLength={4000} rows={5} value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Save</Button></div>
    </form>
  )
}

function SupportForm({ currency, onSave }: { currency: string; onSave: (amount: number, notes: string) => Promise<void> }) {
  const [amount, setAmount] = useState('')
  const [notes, setNotes] = useState('')
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); const n = toMinor(amount); if (!n) { s.setError('Enter the amount, for example 500.'); return } s.run(() => onSave(n, notes)) }}>
      <TextInput label={`Amount (${currency})`} inputMode="decimal" required value={amount} onChange={(e) => setAmount(e.target.value)} />
      <TextArea label="What the support is for" required minLength={3} maxLength={4000} rows={3} value={notes} onChange={(e) => setNotes(e.target.value)} />
      <Notice>Another person named on the case decides it. Once approved, finance pays it as "Welfare support" with only the case number, never the member's name.</Notice>
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Propose</Button></div>
    </form>
  )
}

function ShareForm({ onSave }: { onSave: (args: Record<string, unknown>) => Promise<void> }) {
  const { choir } = useChoir()
  const opts = useQuery({ queryKey: ['welfare-opts', choir.id], queryFn: () => rpc<Options>('welfare_options', { p_choir: choir.id }) })
  const [f, setF] = useState({ user: '', level: 'view', until: '', reason: '' })
  const s = useSubmit()
  const person = opts.data?.officers.find((p) => p.id === f.user)
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(() => onSave({ p_user: f.user, p_level: f.level, p_until: f.until || null, p_reason: f.reason })) }}>
      <Select label="Person" required hint="Only people whose role in this choir includes welfare." value={f.user} onChange={(e) => setF({ ...f, user: e.target.value, level: 'view' })} options={[{ value: '', label: 'Choose' }, ...(opts.data?.officers ?? []).map((p) => ({ value: p.id, label: p.name }))]} />
      <Select label="Access" value={f.level} onChange={(e) => setF({ ...f, level: e.target.value })} options={[{ value: 'view', label: 'Can read' }, ...(person?.manage ? [{ value: 'manage', label: 'Runs the case' }] : [])]} />
      <TextInput label="Until (optional)" type="date" min={new Date().toISOString().slice(0, 10)} value={f.until} onChange={(e) => setF({ ...f, until: e.target.value })} />
      <TextInput label="Why (optional)" maxLength={500} value={f.reason} onChange={(e) => setF({ ...f, reason: e.target.value })} />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Share</Button></div>
    </form>
  )
}

function CloseForm({ onSave }: { onSave: (outcome: string, retention: string) => Promise<void> }) {
  const [outcome, setOutcome] = useState('')
  const [retention, setRetention] = useState('standard')
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(() => onSave(outcome, retention)) }}>
      <TextArea label="Outcome" required minLength={3} maxLength={2000} rows={4} value={outcome} onChange={(e) => setOutcome(e.target.value)} />
      <Select label="How long to keep the record" value={retention} onChange={(e) => setRetention(e.target.value)} options={[{ value: 'standard', label: 'Standard' }, { value: 'extended', label: 'Extended' }, { value: 'review', label: 'Review before removing' }]} />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Close case</Button></div>
    </form>
  )
}

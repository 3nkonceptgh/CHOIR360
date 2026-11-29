// Asset register (issue, receive, maintenance) and training (courses, sessions, completions).
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { fmtDate, statusLabel } from '../../lib/format'
import { fmtMoney, toMajor, toMinor } from '../../lib/money'
import { supabase } from '../../lib/supabase'
import { dayLabel, inTz } from '../../lib/time'
import { useChoir } from './Choir'

type Asset = { id: string; asset_code: string; name: string; category: string; serial_number: string; condition: string; acquired_on: string | null; value_minor: number; currency: string; location: string; notes: string; status: string; status_reason: string }
type Assignment = { id: string; asset_id: string; membership_id: string | null; member_name: string; asset_name: string; assigned_on: string; due_on: string | null; returned_on: string | null; condition_out: string; condition_in: string; status: string; note: string }
type Maint = { id: string; asset_id: string; done_on: string; description: string; cost_minor: number; finance_transaction_id: string | null; by_name: string }
type Course = { id: string; title: string; category: string; description: string; resources: string; status: string; target_section_ids: string[] }
type TSession = { id: string; course_id: string; title: string; starts_at: string; timezone: string; location: string; facilitator: string; notes: string; status: string }
type Completion = { id: string; course_id: string; membership_id: string; member_name: string; completed_on: string }
type Mark = { session_id: string; membership_id: string; mark: string }

const CATEGORIES = ['Robes and uniforms', 'Instruments', 'Sound equipment', 'Music stands', 'Folders and scores', 'Furniture', 'Other']
const TRAINING_CATS = ['Vocal technique', 'Sight-reading', 'Music theory', 'Liturgy', 'Conducting', 'Leadership', 'Other']
const CONDITIONS = ['new', 'good', 'fair', 'poor', 'damaged']
const today = () => new Date().toISOString().slice(0, 10)

function useMembers() {
  const { choir } = useChoir()
  return useQuery({ queryKey: ['asset-members', choir.id], queryFn: () => rows<{ id: string; full_name: string; section_id: string | null; status: string }[]>(supabase.from('memberships').select('id, full_name, section_id, status').eq('choir_id', choir.id).eq('archived', false).order('full_name')) })
}

// ---------------------------------------------------------------------------------------- assets

export function AssetsPage() {
  const { choir, can } = useChoir()
  const [showRetired, setShowRetired] = useState(false)
  const [q, setQ] = useState('')
  const [open, setOpen] = useState<string | null>(null)
  const [adding, setAdding] = useState(false)
  const assets = useQuery({ queryKey: ['assets', choir.id], queryFn: () => rows<Asset[]>(supabase.from('assets').select('*').eq('choir_id', choir.id).order('asset_code')) })
  const outs = useQuery({ queryKey: ['asset-outs', choir.id], queryFn: () => rows<Assignment[]>(supabase.from('asset_assignments').select('*').eq('choir_id', choir.id).eq('status', 'out')) })
  if (assets.isLoading) return <Loading />
  if (assets.error) return <ErrorNote error={assets.error} />
  const holder = (id: string) => outs.data?.find((o) => o.asset_id === id)
  const live = assets.data!.filter((a) => !['retired', 'lost'].includes(a.status))
  const overdue = (outs.data ?? []).filter((o) => o.due_on && o.due_on < today())
  const list = assets.data!.filter((a) => (showRetired ? ['retired', 'lost'].includes(a.status) : !['retired', 'lost'].includes(a.status)) && (!q || [a.asset_code, a.name, a.serial_number, holder(a.id)?.member_name].some((v) => (v ?? '').toLowerCase().includes(q.toLowerCase()))))
  return (
    <>
      <PageHeader eyebrow="Choir" title="Assets" actions={can('assets.manage') && <Button onClick={() => setAdding(true)}>Add item</Button>} />
      <div className="mb-6 grid gap-3 sm:grid-cols-4">
        {[['Items in use', String(live.length)], ['Issued', String(outs.data?.length ?? 0)], ['Overdue', String(overdue.length)], ['Value', fmtMoney(live.reduce((n, a) => n + Number(a.value_minor), 0), choir.currency)]].map(([l, v]) => (
          <div key={l} className="rounded-xl border border-night/10 bg-white p-4"><div className="text-xs font-semibold uppercase tracking-wide text-night/55">{l}</div><div className="mt-1 font-display text-xl font-bold">{v}</div></div>
        ))}
      </div>
      <div className="mb-4 flex flex-wrap items-end gap-3">
        <TextInput label="Search" placeholder="Code, name, serial or holder" value={q} onChange={(e) => setQ(e.target.value)} />
        <Checkbox label="Show retired and lost" checked={showRetired} onChange={setShowRetired} />
      </div>
      {!list.length ? <EmptyState title="No items">{can('assets.manage') ? 'Add robes, instruments and equipment to keep track of who has what.' : 'Nothing in the register yet.'}</EmptyState> : (
        <Card>
          <Table head={['Item', 'Category', 'Condition', 'Status', 'With']}>
            {list.map((a) => {
              const h = holder(a.id)
              return (
                <tr key={a.id} className="cursor-pointer hover:bg-paper" onClick={() => setOpen(a.id)}>
                  <Td><span className="font-semibold">{a.name}</span><span className="block text-xs text-night/55">{a.asset_code}{a.serial_number ? ` · ${a.serial_number}` : ''}</span></Td>
                  <Td>{a.category}</Td>
                  <Td>{statusLabel(a.condition)}</Td>
                  <Td><StatusBadge status={a.status} /></Td>
                  <Td>{h ? <>{h.member_name}{h.due_on && <span className={`block text-xs ${h.due_on < today() ? 'font-semibold text-accent' : 'text-night/55'}`}>Due {fmtDate(h.due_on)}</span>}</> : '—'}</Td>
                </tr>
              )
            })}
          </Table>
        </Card>
      )}
      <Modal open={adding} onClose={() => setAdding(false)} title="Add item" wide>{adding && <AssetForm onDone={() => setAdding(false)} />}</Modal>
      <Modal open={!!open} onClose={() => setOpen(null)} title="Item" wide>{open && <AssetDetail id={open} />}</Modal>
    </>
  )
}

function AssetForm({ asset, onDone }: { asset?: Asset; onDone: () => void }) {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const [f, setF] = useState({ asset_code: asset?.asset_code ?? '', name: asset?.name ?? '', category: asset?.category ?? CATEGORIES[0], serial_number: asset?.serial_number ?? '', condition: asset?.condition ?? 'good', acquired_on: asset?.acquired_on ?? '', value: toMajor(asset?.value_minor ?? 0), location: asset?.location ?? '', notes: asset?.notes ?? '' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const value = toMinor(f.value || '0')
      if (value == null) { setError('Enter the value as an amount, or 0.'); return }
      setBusy(true)
      try {
        const { value: _v, ...rest } = f
        void _v
        await rpc('asset_save', { p_choir: choir.id, p_id: asset?.id ?? null, p: { ...rest, value_minor: value, acquired_on: f.acquired_on || null } })
        qc.invalidateQueries({ queryKey: ['assets', choir.id] }); qc.invalidateQueries({ queryKey: ['asset', asset?.id] })
        onDone()
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Name" required minLength={2} maxLength={150} value={f.name} onChange={(e) => set('name', e.target.value)} />
        <TextInput label="Code" hint={asset ? undefined : 'Leave empty for the next AST number.'} maxLength={30} value={f.asset_code} onChange={(e) => set('asset_code', e.target.value)} />
        <Select label="Category" value={f.category} onChange={(e) => set('category', e.target.value)} options={CATEGORIES.map((c) => ({ value: c, label: c }))} />
        <Select label="Condition" value={f.condition} onChange={(e) => set('condition', e.target.value)} options={CONDITIONS.map((c) => ({ value: c, label: statusLabel(c) }))} />
        <TextInput label="Serial number" maxLength={100} value={f.serial_number} onChange={(e) => set('serial_number', e.target.value)} />
        <TextInput label={`Value (${choir.currency})`} inputMode="decimal" value={f.value} onChange={(e) => set('value', e.target.value)} />
        <TextInput label="Acquired on" type="date" max={today()} value={f.acquired_on} onChange={(e) => set('acquired_on', e.target.value)} />
        <TextInput label="Kept at" maxLength={150} value={f.location} onChange={(e) => set('location', e.target.value)} />
        <TextArea className="sm:col-span-2" label="Notes" rows={2} maxLength={1000} value={f.notes} onChange={(e) => set('notes', e.target.value)} />
      </div>
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

function AssetDetail({ id }: { id: string }) {
  const { choir, can } = useChoir()
  const qc = useQueryClient()
  const a = useQuery({ queryKey: ['asset', id], queryFn: () => rows<Asset>(supabase.from('assets').select('*').eq('id', id).single()) })
  const hist = useQuery({ queryKey: ['asset-hist', id], queryFn: () => rows<Assignment[]>(supabase.from('asset_assignments').select('*').eq('asset_id', id).order('assigned_on', { ascending: false }).order('created_at', { ascending: false })) })
  const maint = useQuery({ queryKey: ['asset-maint', id], queryFn: () => rows<Maint[]>(supabase.from('asset_maintenance').select('*').eq('asset_id', id).order('done_on', { ascending: false })) })
  const members = useMembers()
  const [modal, setModal] = useState<'edit' | 'issue' | 'receive' | 'maintain' | 'retire' | 'lost' | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { ['asset', 'asset-hist', 'asset-maint'].forEach((k) => qc.invalidateQueries({ queryKey: [k, id] })); qc.invalidateQueries({ queryKey: ['assets', choir.id] }); qc.invalidateQueries({ queryKey: ['asset-outs', choir.id] }) }
  if (a.isLoading) return <Loading />
  if (a.error) return <ErrorNote error={a.error} />
  const x = a.data!
  const out = hist.data?.find((h) => h.status === 'out')
  const manage = can('assets.manage')
  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center gap-2"><span className="font-display text-2xl font-bold">{x.name}</span><Badge>{x.asset_code}</Badge><StatusBadge status={x.status} /></div>
      <p className="text-sm text-night/70">{x.category} · {statusLabel(x.condition)}{x.serial_number ? ` · serial ${x.serial_number}` : ''}{x.location ? ` · kept at ${x.location}` : ''}{x.value_minor ? ` · ${fmtMoney(x.value_minor, x.currency)}` : ''}</p>
      {x.status_reason && <Notice tone="warn">{statusLabel(x.status)}: {x.status_reason}</Notice>}
      {out && <Notice>With <strong>{out.member_name}</strong> since {fmtDate(out.assigned_on)}{out.due_on ? `, due back ${fmtDate(out.due_on)}` : ''}.</Notice>}
      <ErrorNote error={error} />
      {manage && (
        <div className="flex flex-wrap gap-2">
          <Button size="sm" variant="secondary" onClick={() => setModal('edit')}>Edit</Button>
          {x.status === 'available' && <Button size="sm" onClick={() => setModal('issue')}>Issue to member</Button>}
          {out && <Button size="sm" onClick={() => setModal('receive')}>Receive back</Button>}
          {!['retired', 'lost'].includes(x.status) && <Button size="sm" variant="secondary" onClick={() => setModal('maintain')}>Log maintenance</Button>}
          {!['retired', 'lost'].includes(x.status) && !out && <Button size="sm" variant="secondary" onClick={() => setModal('retire')}>Retire</Button>}
          {!['retired', 'lost'].includes(x.status) && <Button size="sm" variant="danger" onClick={() => setModal('lost')}>Report lost</Button>}
          {['retired', 'lost'].includes(x.status) && <Button size="sm" variant="secondary" onClick={async () => { setError(null); try { await rpc('asset_set_status', { p_choir: choir.id, p_id: id, p_action: 'restore' }); reload() } catch (e) { setError(e) } }}>Restore</Button>}
        </div>
      )}
      <div>
        <h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-accent">Issued to</h3>
        {!hist.data?.length ? <p className="text-sm text-night/60">Never issued.</p> : (
          <ul className="space-y-1 text-sm">{hist.data.map((h) => <li key={h.id}><strong>{h.member_name}</strong> · {fmtDate(h.assigned_on)} – {h.returned_on ? `${fmtDate(h.returned_on)} (${h.condition_in})` : 'now'}{h.note ? <span className="text-night/55"> · {h.note}</span> : null}</li>)}</ul>
        )}
      </div>
      <div>
        <h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-accent">Maintenance</h3>
        {!maint.data?.length ? <p className="text-sm text-night/60">None logged.</p> : (
          <ul className="space-y-1 text-sm">{maint.data.map((m) => <li key={m.id}>{fmtDate(m.done_on)} · {m.description}{m.cost_minor ? ` · ${fmtMoney(m.cost_minor, x.currency)}` : ''}{m.finance_transaction_id ? ' · expense raised' : ''} <span className="text-night/55">({m.by_name})</span></li>)}</ul>
        )}
      </div>
      <Modal open={modal === 'edit'} onClose={() => setModal(null)} title="Edit item" wide>{modal === 'edit' && <AssetForm asset={x} onDone={() => setModal(null)} />}</Modal>
      <Modal open={modal === 'issue'} onClose={() => setModal(null)} title="Issue to member">{modal === 'issue' && <IssueForm members={(members.data ?? []).filter((m) => ['active', 'on_leave', 'inactive'].includes(m.status))} onSave={async (p) => { await rpc('asset_issue', { p_choir: choir.id, p_id: id, ...p }); reload(); setModal(null) }} />}</Modal>
      <Modal open={modal === 'receive'} onClose={() => setModal(null)} title="Receive back">{modal === 'receive' && <ReceiveForm onSave={async (condition, note) => { await rpc('asset_receive', { p_choir: choir.id, p_id: id, p_condition: condition, p_note: note }); reload(); setModal(null) }} />}</Modal>
      <Modal open={modal === 'maintain'} onClose={() => setModal(null)} title="Log maintenance">{modal === 'maintain' && <MaintainForm asset={x} onSave={async (p) => { await rpc('asset_maintain', { p_choir: choir.id, p_id: id, p }); reload(); setModal(null) }} />}</Modal>
      <ReasonModal open={modal === 'retire' || modal === 'lost'} onClose={() => setModal(null)} title={modal === 'retire' ? 'Retire item' : 'Report lost'} confirmLabel={modal === 'retire' ? 'Retire' : 'Report lost'} danger={modal === 'lost'}
        body={modal === 'lost' && out ? `It will be marked as returned lost by ${out.member_name}.` : undefined}
        onConfirm={async (r) => { await rpc('asset_set_status', { p_choir: choir.id, p_id: id, p_action: modal === 'retire' ? 'retire' : 'lost', p_reason: r }); reload() }} />
    </div>
  )
}

function useSubmit() {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const run = async (fn: () => Promise<unknown>) => { setBusy(true); setError(null); try { await fn() } catch (e) { setError(e) } finally { setBusy(false) } }
  return { busy, error, run, setError }
}

function IssueForm({ members, onSave }: { members: { id: string; full_name: string }[]; onSave: (p: Record<string, unknown>) => Promise<void> }) {
  const [f, setF] = useState({ member: '', due: '', note: '' })
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(() => onSave({ p_membership: f.member, p_due: f.due || null, p_note: f.note })) }}>
      <Select label="Member" required value={f.member} onChange={(e) => setF({ ...f, member: e.target.value })} options={[{ value: '', label: 'Choose' }, ...members.map((m) => ({ value: m.id, label: m.full_name }))]} />
      <TextInput label="Due back (optional)" type="date" min={today()} value={f.due} onChange={(e) => setF({ ...f, due: e.target.value })} />
      <TextInput label="Note" maxLength={500} value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Issue</Button></div>
    </form>
  )
}

function ReceiveForm({ onSave }: { onSave: (condition: string, note: string) => Promise<void> }) {
  const [condition, setCondition] = useState('good')
  const [note, setNote] = useState('')
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(() => onSave(condition, note)) }}>
      <Select label="Condition on return" value={condition} onChange={(e) => setCondition(e.target.value)} options={CONDITIONS.map((c) => ({ value: c, label: statusLabel(c) }))} />
      {condition === 'damaged' && <Notice tone="warn">A damaged item goes to maintenance.</Notice>}
      <TextInput label="Note" maxLength={500} value={note} onChange={(e) => setNote(e.target.value)} />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Receive</Button></div>
    </form>
  )
}

function MaintainForm({ asset, onSave }: { asset: Asset; onSave: (p: Record<string, unknown>) => Promise<void> }) {
  const { can, choir } = useChoir()
  const [f, setF] = useState({ description: '', done_on: today(), cost: '', status: asset.status === 'assigned' ? 'assigned' : asset.status, condition: asset.condition, record_expense: false })
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => {
      e.preventDefault()
      const cost = toMinor(f.cost || '0')
      if (cost == null) { s.setError('Enter the cost as an amount, or leave it empty.'); return }
      s.run(() => onSave({ description: f.description, done_on: f.done_on, cost_minor: cost, status: f.status, condition: f.condition, record_expense: f.record_expense }))
    }}>
      <TextInput label="What was done" required minLength={3} maxLength={500} value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} />
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Date" type="date" max={today()} value={f.done_on} onChange={(e) => setF({ ...f, done_on: e.target.value })} />
        <TextInput label={`Cost (${choir.currency})`} inputMode="decimal" value={f.cost} onChange={(e) => setF({ ...f, cost: e.target.value })} />
        {asset.status !== 'assigned' && <Select label="Item is now" value={f.status} onChange={(e) => setF({ ...f, status: e.target.value })} options={[{ value: 'available', label: 'Available' }, { value: 'maintenance', label: 'In maintenance' }]} />}
        <Select label="Condition" value={f.condition} onChange={(e) => setF({ ...f, condition: e.target.value })} options={CONDITIONS.map((c) => ({ value: c, label: statusLabel(c) }))} />
      </div>
      {can('finance.record') && <Checkbox label="Raise a draft expense in finance for the cost" checked={f.record_expense} onChange={(v) => setF({ ...f, record_expense: v })} />}
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Save</Button></div>
    </form>
  )
}

/** Items issued to the signed-in member (for My membership). */
export function MyItemsCard() {
  const { choir, access } = useChoir()
  const q = useQuery({ queryKey: ['my-items', choir.id], enabled: !!access.membership_id, queryFn: () => rows<Assignment[]>(supabase.from('asset_assignments').select('*').eq('choir_id', choir.id).eq('membership_id', access.membership_id!).order('assigned_on', { ascending: false })) })
  if (!q.data?.length) return null
  return (
    <Card title="Items issued to you">
      <ul className="space-y-1 text-sm">
        {q.data.map((o) => <li key={o.id}><strong>{o.asset_name}</strong> · {fmtDate(o.assigned_on)}{o.status === 'out' ? (o.due_on ? <span className={o.due_on < today() ? ' font-semibold text-accent' : ''}> · due back {fmtDate(o.due_on)}</span> : ' · with you') : ` · returned ${fmtDate(o.returned_on)}`}</li>)}
      </ul>
    </Card>
  )
}

// ---------------------------------------------------------------------------------------- training

export function TrainingPage() {
  const { choir, can, access, sections } = useChoir()
  const manage = can('training.manage')
  const [archived, setArchived] = useState(false)
  const [adding, setAdding] = useState(false)
  const courses = useQuery({ queryKey: ['courses', choir.id], queryFn: () => rows<Course[]>(supabase.from('training_courses').select('*').eq('choir_id', choir.id).order('title')) })
  const sessions = useQuery({ queryKey: ['tsessions', choir.id], queryFn: () => rows<TSession[]>(supabase.from('training_sessions').select('*').eq('choir_id', choir.id).eq('status', 'scheduled').gte('starts_at', new Date().toISOString()).order('starts_at')) })
  const mine = useQuery({ queryKey: ['my-completions', choir.id], enabled: !!access.membership_id, queryFn: () => rows<Completion[]>(supabase.from('training_completions').select('*').eq('choir_id', choir.id).eq('membership_id', access.membership_id!)) })
  if (courses.isLoading) return <Loading />
  if (courses.error) return <ErrorNote error={courses.error} />
  const list = courses.data!.filter((c) => (archived ? c.status === 'archived' : c.status !== 'archived'))
  const secName = (ids: string[]) => ids.map((id) => sections.find((s) => s.id === id)?.name).filter(Boolean).join(', ')
  return (
    <>
      <PageHeader eyebrow="Choir" title="Training" actions={manage && <Button onClick={() => setAdding(true)}>New course</Button>} />
      {!!mine.data?.length && <div className="mb-5"><Notice tone="success">You have completed {mine.data.length} course{mine.data.length === 1 ? '' : 's'}: {mine.data.map((d) => courses.data!.find((c) => c.id === d.course_id)?.title).filter(Boolean).join(', ')}.</Notice></div>}
      {manage && <div className="mb-4"><Checkbox label="Show archived courses" checked={archived} onChange={setArchived} /></div>}
      {!list.length ? <EmptyState title="No courses">{manage ? 'Create a course, then schedule its sessions.' : 'No training is running at the moment.'}</EmptyState> : (
        <div className="grid gap-4 sm:grid-cols-2">
          {list.map((c) => {
            const next = sessions.data?.find((x) => x.course_id === c.id)
            const at = next ? inTz(next.starts_at, next.timezone) : null
            return (
              <Link key={c.id} to={c.id} className="rounded-xl border border-night/10 bg-white p-5 transition hover:border-accent">
                <div className="flex items-center gap-2"><h2 className="font-display text-lg font-bold">{c.title}</h2>{c.status !== 'active' && <StatusBadge status={c.status} />}{mine.data?.some((d) => d.course_id === c.id) && <Badge tone="active">Completed</Badge>}</div>
                <p className="text-xs text-night/55">{c.category}{c.target_section_ids.length ? ` · for ${secName(c.target_section_ids)}` : ' · whole choir'}</p>
                {c.description && <p className="mt-2 line-clamp-2 text-sm text-night/75">{c.description}</p>}
                <p className="mt-3 text-sm">{at ? <>Next: <strong>{dayLabel(at.date)} {at.time}</strong>{next!.location ? ` · ${next!.location}` : ''}</> : <span className="text-night/55">No session scheduled</span>}</p>
              </Link>
            )
          })}
        </div>
      )}
      <Modal open={adding} onClose={() => setAdding(false)} title="New course" wide>{adding && <CourseForm onDone={() => setAdding(false)} />}</Modal>
    </>
  )
}

function CourseForm({ course, onDone }: { course?: Course; onDone: () => void }) {
  const { choir, sections } = useChoir()
  const qc = useQueryClient()
  const [f, setF] = useState({ title: course?.title ?? '', category: course?.category ?? TRAINING_CATS[0], description: course?.description ?? '', resources: course?.resources ?? '', status: course?.status ?? 'draft' })
  const [secs, setSecs] = useState<string[]>(course?.target_section_ids ?? [])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('training_course_save', { p_choir: choir.id, p_id: course?.id ?? null, p: { ...f, target_section_ids: secs } }); qc.invalidateQueries({ queryKey: ['courses', choir.id] }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput className="sm:col-span-2" label="Title" required minLength={2} maxLength={150} value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} />
        <Select label="Category" value={f.category} onChange={(e) => setF({ ...f, category: e.target.value })} options={TRAINING_CATS.map((c) => ({ value: c, label: c }))} />
        <Select label="Status" value={f.status} onChange={(e) => setF({ ...f, status: e.target.value })} options={[{ value: 'draft', label: 'Draft (officers only)' }, { value: 'active', label: 'Active (members see it)' }, { value: 'archived', label: 'Archived' }]} />
        <TextArea className="sm:col-span-2" label="About the course" rows={3} maxLength={3000} value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} />
        <TextArea className="sm:col-span-2" label="Resources (links, books, exercises)" rows={3} maxLength={5000} value={f.resources} onChange={(e) => setF({ ...f, resources: e.target.value })} />
      </div>
      <fieldset className="rounded-lg border border-night/10 p-4">
        <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">For</legend>
        <p className="mb-2 text-xs text-night/60">Leave all unticked for the whole choir.</p>
        <div className="flex flex-wrap gap-4">{sections.filter((s) => s.active).map((s) => <Checkbox key={s.id} label={s.name} checked={secs.includes(s.id)} onChange={(v) => setSecs((x) => (v ? [...x, s.id] : x.filter((y) => y !== s.id)))} />)}</div>
      </fieldset>
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

export function CoursePage() {
  const { courseId = '' } = useParams()
  const { choir, can, access, sections } = useChoir()
  const qc = useQueryClient()
  const manage = can('training.manage')
  const course = useQuery({ queryKey: ['course', courseId], queryFn: () => rows<Course>(supabase.from('training_courses').select('*').eq('id', courseId).single()) })
  const sessions = useQuery({ queryKey: ['course-sessions', courseId], queryFn: () => rows<TSession[]>(supabase.from('training_sessions').select('*').eq('course_id', courseId).order('starts_at')) })
  const done = useQuery({ queryKey: ['course-done', courseId], queryFn: () => rows<Completion[]>(supabase.from('training_completions').select('*').eq('course_id', courseId).order('member_name')) })
  const marks = useQuery({ queryKey: ['course-marks', courseId], enabled: !!sessions.data?.length, queryFn: () => rows<Mark[]>(supabase.from('training_marks').select('*').in('session_id', sessions.data!.map((s) => s.id))) })
  const members = useMembers()
  const [modal, setModal] = useState<'edit' | 'session' | 'complete' | null>(null)
  const [editSession, setEditSession] = useState<TSession | null>(null)
  const [register, setRegister] = useState<TSession | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => ['course', 'course-sessions', 'course-done', 'course-marks'].forEach((k) => qc.invalidateQueries({ queryKey: [k, courseId] }))
  if (course.isLoading) return <Loading />
  if (course.error) return <ErrorNote error={course.error} />
  const c = course.data!
  const forCourse = (members.data ?? []).filter((m) => m.status === 'active' && (!c.target_section_ids.length || (m.section_id && c.target_section_ids.includes(m.section_id))))
  const now = new Date().toISOString()
  const myDone = done.data?.find((d) => d.membership_id === access.membership_id)
  return (
    <>
      <Link to={`/app/c/${choir.id}/training`} className="text-sm font-semibold text-night/60 hover:text-night">← Training</Link>
      <PageHeader title={c.title} subtitle={<>{c.category} · {c.target_section_ids.length ? `for ${c.target_section_ids.map((id) => sections.find((s) => s.id === id)?.name).filter(Boolean).join(', ')}` : 'whole choir'} {c.status !== 'active' && <StatusBadge status={c.status} />}</>}
        actions={manage && <><Button variant="secondary" onClick={() => setModal('edit')}>Edit</Button>{c.status !== 'archived' && <Button onClick={() => { setEditSession(null); setModal('session') }}>Schedule session</Button>}</>} />
      {myDone && <div className="mb-4"><Notice tone="success">You completed this course on {fmtDate(myDone.completed_on)}.</Notice></div>}
      <ErrorNote error={error} className="mb-4" />
      <div className="grid gap-6 lg:grid-cols-3">
        <div className="grid gap-6 lg:col-span-2">
          {(c.description || c.resources) && <Card title="About">{c.description && <p className="whitespace-pre-wrap text-sm">{c.description}</p>}{c.resources && <><h3 className="mt-4 text-xs font-semibold uppercase tracking-wide text-accent">Resources</h3><p className="whitespace-pre-wrap text-sm">{c.resources}</p></>}</Card>}
          <Card title="Sessions">
            {!sessions.data?.length ? <p className="text-sm text-night/60">None scheduled.</p> : (
              <Table head={['When', 'Topic', 'Status', '']}>
                {sessions.data.map((x) => {
                  const at = inTz(x.starts_at, x.timezone)
                  const present = marks.data?.filter((m) => m.session_id === x.id && m.mark === 'present').length ?? 0
                  const mine = marks.data?.find((m) => m.session_id === x.id && m.membership_id === access.membership_id)
                  return (
                    <tr key={x.id}>
                      <Td className="whitespace-nowrap">{dayLabel(at.date)} {at.time}{x.location && <span className="block text-xs text-night/55">{x.location}</span>}</Td>
                      <Td>{x.title || '—'}{x.facilitator && <span className="block text-xs text-night/55">{x.facilitator}</span>}</Td>
                      <Td>{statusLabel(x.status)}{x.status === 'held' && <span className="block text-xs text-night/55">{manage ? `${present} present` : mine ? statusLabel(mine.mark) : ''}</span>}</Td>
                      <Td className="whitespace-nowrap">{manage && x.status === 'scheduled' && <>
                        {x.starts_at <= now ? <Button size="sm" onClick={() => setRegister(x)}>Attendance</Button> : <Button size="sm" variant="secondary" onClick={() => { setEditSession(x); setModal('session') }}>Edit</Button>}{' '}
                        <Button size="sm" variant="secondary" onClick={async () => { setError(null); try { await rpc('training_session_record', { p_choir: choir.id, p_id: x.id, p_action: 'cancel' }); reload() } catch (e) { setError(e) } }}>Cancel</Button>
                      </>}{manage && x.status === 'held' && <Button size="sm" variant="secondary" onClick={() => setRegister(x)}>Update</Button>}</Td>
                    </tr>
                  )
                })}
              </Table>
            )}
          </Card>
        </div>
        {manage && (
          <Card title={`Completed (${done.data?.length ?? 0})`} actions={<Button size="sm" variant="secondary" onClick={() => setModal('complete')}>Record</Button>}>
            {!done.data?.length ? <p className="text-sm text-night/60">Nobody yet.</p> : (
              <ul className="space-y-1 text-sm">{done.data.map((d) => <li key={d.id} className="flex items-center justify-between gap-2"><span>{d.member_name} <span className="text-night/55">· {fmtDate(d.completed_on)}</span></span><button type="button" className="text-xs font-semibold text-night/50 hover:text-accent" onClick={async () => { setError(null); try { await rpc('training_complete', { p_choir: choir.id, p_course: c.id, p_memberships: [], p_remove: d.id }); reload() } catch (e) { setError(e) } }}>Remove</button></li>)}</ul>
            )}
          </Card>
        )}
      </div>
      <Modal open={modal === 'edit'} onClose={() => setModal(null)} title="Edit course" wide>{modal === 'edit' && <CourseForm course={c} onDone={() => { setModal(null); reload() }} />}</Modal>
      <Modal open={modal === 'session'} onClose={() => setModal(null)} title={editSession ? 'Edit session' : 'Schedule session'}>{modal === 'session' && <SessionForm courseId={c.id} session={editSession ?? undefined} onDone={() => { setModal(null); reload() }} />}</Modal>
      <Modal open={modal === 'complete'} onClose={() => setModal(null)} title="Record completions" wide>{modal === 'complete' && <CompleteForm people={forCourse.filter((m) => !done.data?.some((d) => d.membership_id === m.id))} onSave={async (ids, on) => { await rpc('training_complete', { p_choir: choir.id, p_course: c.id, p_memberships: ids, p_on: on }); reload(); setModal(null) }} />}</Modal>
      <Modal open={!!register} onClose={() => setRegister(null)} title="Attendance" wide>{register && <RegisterForm people={forCourse} marks={(marks.data ?? []).filter((m) => m.session_id === register.id)} onSave={async (list) => { await rpc('training_session_record', { p_choir: choir.id, p_id: register.id, p_action: 'attendance', p_marks: list }); reload(); setRegister(null) }} />}</Modal>
    </>
  )
}

function SessionForm({ courseId, session, onDone }: { courseId: string; session?: TSession; onDone: () => void }) {
  const { choir } = useChoir()
  const at = session ? inTz(session.starts_at, session.timezone) : null
  const [f, setF] = useState({ date: at?.date ?? '', time: at?.time ?? '16:00', title: session?.title ?? '', location: session?.location ?? '', facilitator: session?.facilitator ?? '', notes: session?.notes ?? '' })
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(async () => { await rpc('training_session_save', { p_choir: choir.id, p_id: session?.id ?? null, p: { ...f, course_id: courseId } }); onDone() }) }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Date" type="date" required value={f.date} onChange={(e) => setF({ ...f, date: e.target.value })} />
        <TextInput label="Time" type="time" required value={f.time} onChange={(e) => setF({ ...f, time: e.target.value })} />
        <TextInput label="Topic" maxLength={150} value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} />
        <TextInput label="Where" maxLength={150} value={f.location} onChange={(e) => setF({ ...f, location: e.target.value })} />
        <TextInput label="Facilitator" maxLength={120} value={f.facilitator} onChange={(e) => setF({ ...f, facilitator: e.target.value })} />
      </div>
      <TextArea label="Notes" rows={2} maxLength={1000} value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} />
      {!session && <p className="text-xs text-night/60">Members the course is for are notified if the course is active.</p>}
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Save</Button></div>
    </form>
  )
}

function RegisterForm({ people, marks, onSave }: { people: { id: string; full_name: string }[]; marks: Mark[]; onSave: (list: { membership_id: string; mark: string }[]) => Promise<void> }) {
  const [m, setM] = useState<Record<string, string>>(Object.fromEntries(people.map((p) => [p.id, marks.find((x) => x.membership_id === p.id)?.mark ?? 'absent'])))
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); s.run(() => onSave(Object.entries(m).map(([membership_id, mark]) => ({ membership_id, mark })))) }}>
      {!people.length ? <p className="text-sm text-night/60">No active members in the sections this course is for.</p> : (
        <div className="max-h-[55vh] divide-y divide-night/5 overflow-y-auto">
          {people.map((p) => (
            <div key={p.id} className="flex flex-wrap items-center justify-between gap-2 py-2 text-sm">
              <span>{p.full_name}</span>
              <div className="flex gap-1">{['present', 'absent', 'excused'].map((k) => <button key={k} type="button" onClick={() => setM({ ...m, [p.id]: k })} className={`rounded-full px-3 py-1 text-xs font-semibold ${m[p.id] === k ? 'bg-night text-paper' : 'bg-night/5 text-night/70'}`}>{statusLabel(k)}</button>)}</div>
            </div>
          ))}
        </div>
      )}
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Save attendance</Button></div>
    </form>
  )
}

function CompleteForm({ people, onSave }: { people: { id: string; full_name: string }[]; onSave: (ids: string[], on: string) => Promise<void> }) {
  const [ids, setIds] = useState<string[]>([])
  const [on, setOn] = useState(today())
  const s = useSubmit()
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); if (!ids.length) { s.setError('Choose who completed the course.'); return } s.run(() => onSave(ids, on)) }}>
      <TextInput label="Completed on" type="date" max={today()} value={on} onChange={(e) => setOn(e.target.value)} />
      {!people.length ? <p className="text-sm text-night/60">Everyone the course is for has completed it.</p> : (
        <div className="grid max-h-[50vh] gap-2 overflow-y-auto sm:grid-cols-2">{people.map((p) => <Checkbox key={p.id} label={p.full_name} checked={ids.includes(p.id)} onChange={(v) => setIds((x) => (v ? [...x, p.id] : x.filter((y) => y !== p.id)))} />)}</div>
      )}
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy}>Record {ids.length || ''}</Button></div>
    </form>
  )
}

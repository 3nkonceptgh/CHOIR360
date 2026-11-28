// Executive positions, who holds them, past terms, and committees.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from '../../components/ui'
import { rpc } from '../../lib/api'
import { fmtDate, statusLabel } from '../../lib/format'
import { useChoir } from './Choir'

type Holder = { id: string; member_name: string; start_date: string; end_date: string | null; appointment_method: string; upcoming: boolean; membership_id?: string; notes?: string }
type Position = { id: string; title: string; description: string; seats: number; active: boolean; sort_order: number; holders: Holder[] }
type Past = { id: string; position_title: string; member_name: string; start_date: string; end_date: string | null; appointment_method: string; status: string; end_reason: string; notes: string }
type Seat = { id: string; member_name: string; role_title: string; start_date: string; membership_id?: string; end_date?: string | null; status?: string }
type Committee = { id: string; name: string; description: string; status: string; members: Seat[] }
type Leadership = { can: { view_history: boolean; manage: boolean; committees: boolean }; positions: Position[]; history: Past[]; committees: Committee[] }
type Pick = { id: string; full_name: string; member_number: string }

const METHODS = [
  { value: 'elected', label: 'Elected' },
  { value: 'appointed', label: 'Appointed' },
  { value: 'acting', label: 'Acting' },
  { value: 'other', label: 'Other' },
]

export function LeadershipPage() {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const [tab, setTab] = useState<'offices' | 'history' | 'committees'>('offices')
  const data = useQuery({ queryKey: ['leadership', choir.id], queryFn: () => rpc<Leadership>('leadership_get', { p_choir: choir.id }) })
  const picks = useQuery({
    queryKey: ['leadership-members', choir.id],
    enabled: !!data.data && (data.data.can.manage || data.data.can.committees),
    queryFn: () => rpc<Pick[]>('leadership_members', { p_choir: choir.id }),
  })
  const reload = () => qc.invalidateQueries({ queryKey: ['leadership', choir.id] })
  const [posEdit, setPosEdit] = useState<Position | 'new' | null>(null)
  const [appoint, setAppoint] = useState<Position | null>(null)
  const [ending, setEnding] = useState<{ holder: Holder; position: Position } | null>(null)
  const [comEdit, setComEdit] = useState<Committee | 'new' | null>(null)
  const [seatFor, setSeatFor] = useState<Committee | null>(null)
  const [error, setError] = useState<unknown>(null)

  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const d = data.data!
  const tabs: { value: 'offices' | 'history' | 'committees'; label: string }[] = [{ value: 'offices', label: 'Offices' }]
  if (d.can.view_history) tabs.push({ value: 'history', label: 'Past terms' })
  tabs.push({ value: 'committees', label: 'Committees' })

  return (
    <>
      <PageHeader eyebrow="Choir" title="Leadership" subtitle="Who holds office and who serves on committees. Holding an office gives no access by itself: roles are given under Roles and access."
        actions={tab === 'offices' && d.can.manage ? <Button onClick={() => setPosEdit('new')}>Add position</Button> : tab === 'committees' && d.can.committees ? <Button onClick={() => setComEdit('new')}>Add committee</Button> : undefined} />
      <Tabs value={tab} onChange={setTab} tabs={tabs} />
      <ErrorNote error={error} className="mb-4" />

      {tab === 'offices' && (
        <div className="grid gap-4 md:grid-cols-2">
          {d.positions.map((p) => (
            <Card key={p.id} className={p.active ? '' : 'opacity-60'}>
              <div className="flex items-start justify-between gap-2">
                <div>
                  <p className="font-display text-lg font-semibold">{p.title} {!p.active && <Badge tone="inactive">Inactive</Badge>}</p>
                  {p.description && <p className="text-sm text-night/60">{p.description}</p>}
                </div>
                {d.can.manage && <Button size="sm" variant="ghost" onClick={() => setPosEdit(p)}>Edit</Button>}
              </div>
              <ul className="mt-3 space-y-2">
                {p.holders.length ? p.holders.map((h) => (
                  <li key={h.id} className="flex flex-wrap items-center justify-between gap-2 text-sm">
                    <span>
                      <strong>{h.member_name}</strong> {h.upcoming && <Badge>From {fmtDate(h.start_date)}</Badge>}
                      <span className="block text-xs text-night/55">{statusLabel(h.appointment_method)} · since {fmtDate(h.start_date)}{h.end_date ? ` · until ${fmtDate(h.end_date)}` : ''}</span>
                    </span>
                    {d.can.manage && <Button size="sm" variant="secondary" onClick={() => setEnding({ holder: h, position: p })}>End term</Button>}
                  </li>
                )) : <li className="text-sm text-night/55">Vacant</li>}
              </ul>
              {d.can.manage && p.active && p.holders.length < p.seats && <Button className="mt-3" size="sm" onClick={() => setAppoint(p)}>Appoint</Button>}
            </Card>
          ))}
        </div>
      )}

      {tab === 'history' && (
        <Card>
          {!d.history.length ? <EmptyState title="No past terms yet" /> : (
            <Table head={['Office', 'Person', 'Period', 'How', 'Ended because']}>
              {d.history.map((t) => (
                <tr key={t.id}>
                  <Td className="font-medium">{t.position_title}</Td>
                  <Td>{t.member_name}</Td>
                  <Td className="text-night/70">{fmtDate(t.start_date)} – {fmtDate(t.end_date) || '…'}</Td>
                  <Td>{statusLabel(t.appointment_method)}</Td>
                  <Td className="text-night/70">{t.end_reason}
                    {d.can.manage && <button type="button" className="ml-2 text-xs text-accent underline" onClick={async () => {
                      const reason = prompt('This removes a term recorded by mistake. Why is it being removed?')
                      if (!reason) return
                      try { await rpc('term_delete', { p_choir: choir.id, p_id: t.id, p_reason: reason }); reload() } catch (e) { setError(e) }
                    }}>Remove</button>}
                  </Td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
      )}

      {tab === 'committees' && (
        !d.committees.length ? <EmptyState title="No committees yet" /> : (
          <div className="grid gap-4 md:grid-cols-2">
            {d.committees.map((c) => (
              <Card key={c.id} className={c.status === 'active' ? '' : 'opacity-60'}>
                <div className="flex items-start justify-between gap-2">
                  <div>
                    <p className="font-display text-lg font-semibold">{c.name} {c.status !== 'active' && <StatusBadge status={c.status} />}</p>
                    {c.description && <p className="text-sm text-night/60">{c.description}</p>}
                  </div>
                  {d.can.committees && <Button size="sm" variant="ghost" onClick={() => setComEdit(c)}>Edit</Button>}
                </div>
                <ul className="mt-3 space-y-2">
                  {c.members.filter((s) => !s.status || s.status === 'serving').map((s) => (
                    <li key={s.id} className="flex flex-wrap items-center justify-between gap-2 text-sm">
                      <span><strong>{s.member_name}</strong>{s.role_title && ` · ${s.role_title}`}</span>
                      {d.can.committees && c.status === 'active' && <Button size="sm" variant="ghost" onClick={async () => {
                        if (!confirm(`${s.member_name} leaves the committee today?`)) return
                        try { await rpc('seat_end', { p_choir: choir.id, p_id: s.id, p_end: null }); reload() } catch (e) { setError(e) }
                      }}>Remove</Button>}
                    </li>
                  ))}
                  {!c.members.some((s) => !s.status || s.status === 'serving') && <li className="text-sm text-night/55">No members</li>}
                </ul>
                {d.can.committees && c.status === 'active' && <Button className="mt-3" size="sm" onClick={() => setSeatFor(c)}>Add member</Button>}
              </Card>
            ))}
          </div>
        )
      )}

      <Modal open={!!posEdit} onClose={() => setPosEdit(null)} title={posEdit === 'new' ? 'Add position' : 'Edit position'}>
        {posEdit && <PositionForm key={posEdit === 'new' ? 'new' : posEdit.id} position={posEdit === 'new' ? null : posEdit} onDone={() => { setPosEdit(null); reload() }} />}
      </Modal>
      <Modal open={!!appoint} onClose={() => setAppoint(null)} title={appoint ? `Appoint: ${appoint.title}` : ''}>
        {appoint && <AppointForm key={appoint.id} position={appoint} picks={picks.data ?? []} onDone={() => { setAppoint(null); reload() }} />}
      </Modal>
      <ReasonModal open={!!ending} onClose={() => setEnding(null)} title="End this term" requireReason={false} confirmLabel="End term"
        body={ending && <>{ending.holder.member_name} stops being {ending.position.title} today. The term stays in the history.</>}
        onConfirm={async (reason) => { await rpc('term_end', { p_choir: choir.id, p_id: ending!.holder.id, p_end: null, p_reason: reason }); reload() }} />
      <Modal open={!!comEdit} onClose={() => setComEdit(null)} title={comEdit === 'new' ? 'Add committee' : 'Edit committee'}>
        {comEdit && <CommitteeForm key={comEdit === 'new' ? 'new' : comEdit.id} committee={comEdit === 'new' ? null : comEdit} onDone={() => { setComEdit(null); reload() }} />}
      </Modal>
      <Modal open={!!seatFor} onClose={() => setSeatFor(null)} title={seatFor ? `Add to ${seatFor.name}` : ''}>
        {seatFor && <SeatForm key={seatFor.id} committee={seatFor} picks={picks.data ?? []} onDone={() => { setSeatFor(null); reload() }} />}
      </Modal>
    </>
  )
}

function useSubmit(fn: () => Promise<unknown>, onDone: () => void) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return {
    busy, error,
    submit: async (e: React.FormEvent) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await fn(); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    },
  }
}

function PositionForm({ position, onDone }: { position: Position | null; onDone: () => void }) {
  const { choir } = useChoir()
  const [title, setTitle] = useState(position?.title ?? '')
  const [description, setDescription] = useState(position?.description ?? '')
  const [seats, setSeats] = useState(String(position?.seats ?? 1))
  const [active, setActive] = useState(position?.active ?? true)
  const [delError, setDelError] = useState<unknown>(null)
  const s = useSubmit(() => rpc('position_save', { p_choir: choir.id, p_id: position?.id ?? null, p: { title, description, seats: Number(seats), active } }), onDone)
  return (
    <form className="flex flex-col gap-4" onSubmit={s.submit}>
      <TextInput label="Title" required minLength={2} maxLength={80} value={title} onChange={(e) => setTitle(e.target.value)} />
      <TextInput label="Description (optional)" maxLength={300} value={description} onChange={(e) => setDescription(e.target.value)} />
      <TextInput label="Seats" type="number" min={1} max={20} value={seats} onChange={(e) => setSeats(e.target.value)} hint="How many people can hold this office at once." />
      <Checkbox label="Active" checked={active} onChange={setActive} hint="Inactive offices are kept for history." />
      <ErrorNote error={s.error ?? delError} />
      <div className="flex justify-between gap-2">
        {position ? <Button variant="ghost" onClick={async () => { if (!confirm('Delete this position?')) return; try { await rpc('position_delete', { p_choir: choir.id, p_id: position.id }); onDone() } catch (e) { setDelError(e) } }}>Delete</Button> : <span />}
        <Button type="submit" busy={s.busy}>Save</Button>
      </div>
    </form>
  )
}

function AppointForm({ position, picks, onDone }: { position: Position; picks: Pick[]; onDone: () => void }) {
  const { choir } = useChoir()
  const [member, setMember] = useState('')
  const [start, setStart] = useState(new Date().toISOString().slice(0, 10))
  const [end, setEnd] = useState('')
  const [method, setMethod] = useState('elected')
  const [notes, setNotes] = useState('')
  const s = useSubmit(() => rpc('term_save', { p_choir: choir.id, p_id: null, p: { position_id: position.id, membership_id: member, start_date: start, end_date: end, appointment_method: method, notes } }), onDone)
  if (!picks.length) return <Notice>Add members to the register first.</Notice>
  return (
    <form className="flex flex-col gap-4" onSubmit={s.submit}>
      <Select label="Member" required value={member} onChange={(e) => setMember(e.target.value)} options={[{ value: '', label: 'Choose a member' }, ...picks.map((p) => ({ value: p.id, label: `${p.full_name}${p.member_number ? ` (${p.member_number})` : ''}` }))]} />
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Start date" type="date" required value={start} onChange={(e) => setStart(e.target.value)} />
        <TextInput label="End date (optional)" type="date" value={end} onChange={(e) => setEnd(e.target.value)} />
      </div>
      <Select label="How" value={method} onChange={(e) => setMethod(e.target.value)} options={METHODS} />
      <TextArea label="Notes (optional)" maxLength={1000} value={notes} onChange={(e) => setNotes(e.target.value)} hint="Seen only by officers." />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy} disabled={!member}>Appoint</Button></div>
    </form>
  )
}

function CommitteeForm({ committee, onDone }: { committee: Committee | null; onDone: () => void }) {
  const { choir } = useChoir()
  const [name, setName] = useState(committee?.name ?? '')
  const [description, setDescription] = useState(committee?.description ?? '')
  const [dissolve, setDissolve] = useState(false)
  const [delError, setDelError] = useState<unknown>(null)
  const s = useSubmit(() => rpc('committee_save', { p_choir: choir.id, p_id: committee?.id ?? null, p: { name, description, ...(dissolve ? { status: 'dissolved' } : committee?.status === 'dissolved' ? {} : {}) } }), onDone)
  return (
    <form className="flex flex-col gap-4" onSubmit={s.submit}>
      <TextInput label="Name" required minLength={2} maxLength={100} value={name} onChange={(e) => setName(e.target.value)} />
      <TextArea label="Description (optional)" maxLength={1000} value={description} onChange={(e) => setDescription(e.target.value)} />
      {committee?.status === 'active' && <Checkbox label="Dissolve this committee" hint="Its members' seats end today. The history is kept." checked={dissolve} onChange={setDissolve} />}
      <ErrorNote error={s.error ?? delError} />
      <div className="flex justify-between gap-2">
        {committee ? <Button variant="ghost" onClick={async () => { if (!confirm('Delete this committee?')) return; try { await rpc('committee_delete', { p_choir: choir.id, p_id: committee.id }); onDone() } catch (e) { setDelError(e) } }}>Delete</Button> : <span />}
        <Button type="submit" busy={s.busy}>Save</Button>
      </div>
    </form>
  )
}

function SeatForm({ committee, picks, onDone }: { committee: Committee; picks: Pick[]; onDone: () => void }) {
  const { choir } = useChoir()
  const [member, setMember] = useState('')
  const [role, setRole] = useState('')
  const s = useSubmit(() => rpc('seat_save', { p_choir: choir.id, p_committee: committee.id, p_membership: member, p_role_title: role, p_start: null }), onDone)
  return (
    <form className="flex flex-col gap-4" onSubmit={s.submit}>
      <Select label="Member" required value={member} onChange={(e) => setMember(e.target.value)} options={[{ value: '', label: 'Choose a member' }, ...picks.map((p) => ({ value: p.id, label: p.full_name }))]} />
      <TextInput label="Role on the committee (optional)" maxLength={80} value={role} onChange={(e) => setRole(e.target.value)} placeholder="e.g. Chair" />
      <ErrorNote error={s.error} />
      <div className="flex justify-end"><Button type="submit" busy={s.busy} disabled={!member}>Add</Button></div>
    </form>
  )
}

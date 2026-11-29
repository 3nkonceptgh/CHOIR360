// Calendar, events with replies, and music programmes of one choir.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { fmtDateTime } from '../../lib/format'
import { supabase } from '../../lib/supabase'
import { addMonths, dayLabel, inTz, monthLabel, whenLabel } from '../../lib/time'
import { useChoir } from './Choir'
import { CalendarLinkCard } from './Reports'

export const EVENT_CATEGORIES = ['Rehearsal', 'Mass', 'Service', 'Concert', 'Wedding', 'Funeral', 'Meeting', 'Outreach', 'Social', 'Other']
type Ev = {
  id: string; choir_id: string; series_id: string | null; title: string; category: string; description: string; venue: string; starts_at: string; ends_at: string
  timezone: string; status: string; cancel_reason: string; target_section_ids: string[]; attendance_required: boolean; organiser_membership_id: string | null
  organiser_name: string; coordinator_membership_id: string | null; coordinator_name: string; rsvp_enabled: boolean; rsvp_deadline: string | null; created_by_name: string
}
type Rsvp = { event_id: string; response: string; note: string }
type Programme = {
  id: string; event_id: string; title: string; notes: string; status: string; version_number: number; item_count: number; content: { slots: Slot[] }
  submitted_by_name: string; submitted_at: string | null; reviewed_by_name: string; reviewed_at: string | null; review_note: string; published_by_name: string; published_at: string | null
}
type Slot = { id: string; name: string; instructions: string; items: Item[] }
type Item = { id: string; song_id: string; song_version_id: string; title: string; composer: string; version_label: string; section_id: string | null; note: string; performed: string; performed_note: string }

const RESPONSE: Record<string, string> = { yes: 'Coming', no: 'Not coming', maybe: 'Maybe' }

function useMyMembership() {
  const { access } = useChoir()
  return useQuery({
    queryKey: ['my-membership-row', access.membership_id],
    enabled: !!access.membership_id,
    queryFn: () => rows<{ id: string; section_id: string | null }>(supabase.from('memberships').select('id, section_id').eq('id', access.membership_id!).single()),
  })
}

// ---------------------------------------------------------------------------------------
export function CalendarPage() {
  const { choir, sections, can } = useChoir()
  const tz = choir.timezone || 'Africa/Accra'
  const [month, setMonth] = useState(() => inTz(new Date().toISOString(), tz).date.slice(0, 7))
  const [category, setCategory] = useState('')
  const [adding, setAdding] = useState(false)
  const me = useMyMembership()
  const from = new Date(`${month}-01T00:00:00Z`)
  from.setUTCDate(from.getUTCDate() - 1)
  const to = new Date(`${addMonths(month, 1)}-01T00:00:00Z`)
  to.setUTCDate(to.getUTCDate() + 1)
  const events = useQuery({
    queryKey: ['events', choir.id, month],
    queryFn: () => rows<Ev[]>(supabase.from('events').select('*').eq('choir_id', choir.id).gte('starts_at', from.toISOString()).lt('starts_at', to.toISOString()).order('starts_at')),
  })
  const rsvps = useQuery({
    queryKey: ['my-rsvps', choir.id, month],
    enabled: !!me.data && !!events.data?.length,
    queryFn: () => rows<Rsvp[]>(supabase.from('event_rsvps').select('event_id, response, note').eq('membership_id', me.data!.id).in('event_id', events.data!.map((e) => e.id))),
  })
  const days = useMemo(() => {
    const m = new Map<string, Ev[]>()
    for (const e of events.data ?? []) {
      if (category && e.category !== category) continue
      const d = inTz(e.starts_at, tz).date
      if (!d.startsWith(month)) continue
      m.set(d, [...(m.get(d) ?? []), e])
    }
    return [...m.entries()]
  }, [events.data, category, month, tz])
  const secName = (ids: string[]) => ids.map((id) => sections.find((s) => s.id === id)?.name).filter(Boolean).join(', ')

  return (
    <>
      <PageHeader eyebrow="Choir" title="Calendar" subtitle={`Times are shown in ${tz}.`} actions={can('events.create') && <Button onClick={() => setAdding(true)}>Add event</Button>} />
      <Card>
        <div className="mb-4 flex flex-wrap items-end justify-between gap-3">
          <div className="flex items-center gap-2">
            <Button size="sm" variant="secondary" onClick={() => setMonth((m) => addMonths(m, -1))} aria-label="Previous month">‹</Button>
            <p className="min-w-40 text-center font-display text-lg font-semibold">{monthLabel(month)}</p>
            <Button size="sm" variant="secondary" onClick={() => setMonth((m) => addMonths(m, 1))} aria-label="Next month">›</Button>
          </div>
          <div className="w-48"><Select label="Category" value={category} onChange={(e) => setCategory(e.target.value)} options={[{ value: '', label: 'All' }, ...EVENT_CATEGORIES.map((c) => ({ value: c, label: c }))]} /></div>
        </div>
        <ErrorNote error={events.error} />
        {events.isLoading ? <Loading /> : !days.length ? <EmptyState title="Nothing planned this month" /> : (
          <div className="space-y-5">
            {days.map(([d, list]) => (
              <div key={d}>
                <p className="mb-2 border-b border-night/10 pb-1 text-sm font-semibold text-accent">{dayLabel(d)}</p>
                <ul className="space-y-2">
                  {list.map((e) => {
                    const forMe = me.data && (!e.target_section_ids.length || (me.data.section_id && e.target_section_ids.includes(me.data.section_id)))
                    const mine = rsvps.data?.find((r) => r.event_id === e.id)
                    return (
                      <li key={e.id} className="flex flex-wrap items-start gap-3">
                        <span className="w-24 shrink-0 text-sm text-night/70">{inTz(e.starts_at, tz).time}–{inTz(e.ends_at, tz).time}</span>
                        <span className="min-w-0 flex-1">
                          <Link to={e.id} className={`font-semibold hover:text-accent ${e.status === 'cancelled' ? 'line-through' : ''}`}>{e.title}</Link>
                          {e.status !== 'published' && <> <StatusBadge status={e.status} /></>}
                          {forMe && e.target_section_ids.length > 0 && <> <Badge>For your section</Badge></>}
                          {mine && <> <Badge tone={mine.response === 'yes' ? 'active' : 'inactive'}>{RESPONSE[mine.response]}</Badge></>}
                          <span className="block text-xs text-night/55">{[e.category, e.venue, e.target_section_ids.length ? secName(e.target_section_ids) : ''].filter(Boolean).join(' · ')}</span>
                        </span>
                      </li>
                    )
                  })}
                </ul>
              </div>
            ))}
          </div>
        )}
      </Card>
      <div className="mt-6"><CalendarLinkCard /></div>
      <Modal open={adding} onClose={() => setAdding(false)} title="Add event" wide>
        {adding && <EventForm onDone={() => setAdding(false)} />}
      </Modal>
    </>
  )
}

function EventForm({ event, onDone }: { event?: Ev; onDone: () => void }) {
  const { choir, sections, can } = useChoir()
  const qc = useQueryClient()
  const nav = useNavigate()
  const tz = choir.timezone || 'Africa/Accra'
  const members = useQuery({ queryKey: ['event-members', choir.id], queryFn: () => rpc<{ id: string; full_name: string }[]>('event_member_options', { p_choir: choir.id }) })
  const s0 = event ? inTz(event.starts_at, tz) : null, e0 = event ? inTz(event.ends_at, tz) : null
  const [f, setF] = useState<Record<string, string>>({
    title: event?.title ?? '', category: event?.category ?? 'Rehearsal', description: event?.description ?? '', venue: event?.venue ?? '',
    start_date: s0?.date ?? '', start_time: s0?.time ?? '18:00', end_date: e0 && e0.date !== s0?.date ? e0.date : '', end_time: e0?.time ?? '',
    rsvp_deadline: event?.rsvp_deadline ?? '', organiser_membership_id: event?.organiser_membership_id ?? '', coordinator_membership_id: event?.coordinator_membership_id ?? '',
  })
  const [targets, setTargets] = useState<string[]>(event?.target_section_ids ?? [])
  const [rsvp, setRsvp] = useState(event?.rsvp_enabled ?? false)
  const [attendance, setAttendance] = useState(event?.attendance_required ?? false)
  const [freq, setFreq] = useState('')
  const [until, setUntil] = useState('')
  const [warnings, setWarnings] = useState<{ title: string; starts_at: string; why: string }[] | null>(null)
  const [savedId, setSavedId] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))
  const memberOpts = [{ value: '', label: 'Nobody named' }, ...(members.data ?? []).map((m) => ({ value: m.id, label: m.full_name }))]

  const finish = (id: string) => {
    qc.invalidateQueries({ queryKey: ['events', choir.id] })
    qc.invalidateQueries({ queryKey: ['event', id] })
    onDone()
    if (!event) nav(`/app/c/${choir.id}/calendar/${id}`)
  }

  if (warnings && savedId) return (
    <div className="flex flex-col gap-4">
      <Notice tone="warn">Saved. Note: at the same time there is {warnings.map((w) => `"${w.title}" (${w.why}, ${whenLabel(w.starts_at, w.starts_at, tz).split(',')[0]})`).join('; ')}.</Notice>
      <div className="flex justify-end"><Button onClick={() => finish(savedId)}>OK</Button></div>
    </div>
  )

  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try {
        const r = await rpc<{ id: string; count: number; warnings: { title: string; starts_at: string; why: string }[] }>('event_save', {
          p_choir: choir.id, p_id: event?.id ?? null,
          p: { ...f, target_section_ids: targets, rsvp_enabled: rsvp, attendance_required: attendance },
          p_repeat: !event && freq ? { frequency: freq, until } : null,
        })
        if (r.warnings?.length) { setSavedId(r.id); setWarnings(r.warnings) } else finish(r.id)
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Title" required minLength={2} maxLength={200} value={f.title} onChange={(e) => set('title', e.target.value)} />
        <Select label="Category" value={f.category} onChange={(e) => set('category', e.target.value)} options={EVENT_CATEGORIES.map((c) => ({ value: c, label: c }))} />
        <TextInput label="Date" type="date" required value={f.start_date} onChange={(e) => set('start_date', e.target.value)} />
        <div className="grid grid-cols-2 gap-3">
          <TextInput label="Starts" type="time" required value={f.start_time} onChange={(e) => set('start_time', e.target.value)} />
          <TextInput label="Ends" type="time" value={f.end_time} onChange={(e) => set('end_time', e.target.value)} hint="Empty: 2 hours" />
        </div>
        <TextInput label="Ends on another day (optional)" type="date" value={f.end_date} onChange={(e) => set('end_date', e.target.value)} />
        <TextInput label="Venue" maxLength={200} value={f.venue} onChange={(e) => set('venue', e.target.value)} />
        <TextArea className="sm:col-span-2" label="Description" maxLength={5000} value={f.description} onChange={(e) => set('description', e.target.value)} />
        <Select label="Organiser" value={f.organiser_membership_id} onChange={(e) => set('organiser_membership_id', e.target.value)} options={memberOpts} />
        <Select label="Coordinator" value={f.coordinator_membership_id} onChange={(e) => set('coordinator_membership_id', e.target.value)} options={memberOpts} />
      </div>
      <fieldset className="rounded-lg border border-night/10 p-4">
        <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">Who it is for</legend>
        <p className="mb-2 text-xs text-night/60">Leave all unticked for the whole choir.</p>
        <div className="grid gap-2 sm:grid-cols-3">
          {sections.filter((s) => s.active).map((s) => <Checkbox key={s.id} label={s.name} checked={targets.includes(s.id)} onChange={(v) => setTargets((t) => (v ? [...t, s.id] : t.filter((x) => x !== s.id)))} />)}
        </div>
        <div className="mt-3 grid gap-3 sm:grid-cols-2">
          <Checkbox label="Ask members to reply (coming / not coming)" checked={rsvp} onChange={setRsvp} />
          <Checkbox label="Attendance is taken" checked={attendance} onChange={setAttendance} />
          {rsvp && <TextInput label="Reply by (optional)" type="date" value={f.rsvp_deadline} onChange={(e) => set('rsvp_deadline', e.target.value)} />}
        </div>
      </fieldset>
      {!event && can('events.create') && (
        <fieldset className="grid gap-3 rounded-lg border border-night/10 p-4 sm:grid-cols-2">
          <legend className="px-1 text-xs font-semibold uppercase tracking-wide text-accent">Repeat</legend>
          <Select label="Repeats" value={freq} onChange={(e) => setFreq(e.target.value)} options={[{ value: '', label: 'Does not repeat' }, { value: 'weekly', label: 'Every week' }, { value: 'fortnightly', label: 'Every two weeks' }, { value: 'monthly', label: 'Every month' }]} />
          {freq && <TextInput label="Until" type="date" required value={until} onChange={(e) => setUntil(e.target.value)} hint="At most a year, 60 events." />}
        </fieldset>
      )}
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>{event ? 'Save' : 'Create (as a draft)'}</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------
export function EventPage() {
  const { eventId = '' } = useParams()
  const { choir, sections, can, access } = useChoir()
  const qc = useQueryClient()
  const me = useMyMembership()
  const ev = useQuery({ queryKey: ['event', eventId], queryFn: () => rows<Ev | null>(supabase.from('events').select('*').eq('id', eventId).eq('choir_id', choir.id).maybeSingle()) })
  const mine = useQuery({
    queryKey: ['my-rsvp', eventId, me.data?.id], enabled: !!me.data,
    queryFn: () => rows<Rsvp | null>(supabase.from('event_rsvps').select('event_id, response, note').eq('event_id', eventId).eq('membership_id', me.data!.id).maybeSingle()),
  })
  const programme = useQuery({ queryKey: ['event-programme', eventId], queryFn: async () => (await rows<unknown[]>(supabase.from('programmes').select('id, title, status, item_count, version_number').eq('event_id', eventId).neq('status', 'archived'))) as Programme[] })
  const [editing, setEditing] = useState(false)
  const [action, setAction] = useState<string | null>(null)
  const [scope, setScope] = useState('one')
  const [error, setError] = useState<unknown>(null)
  const [creating, setCreating] = useState(false)
  const reload = () => { ['event', 'my-rsvp', 'event-programme', 'rsvp-list'].forEach((k) => qc.invalidateQueries({ queryKey: [k, eventId] })); qc.invalidateQueries({ queryKey: ['events', choir.id] }) }

  if (ev.isLoading) return <Loading />
  if (ev.error) return <ErrorNote error={ev.error} />
  const e = ev.data
  if (!e) return <EmptyState title="Event not found" />
  const now = new Date().toISOString()
  const today = inTz(now, e.timezone).date
  const forMe = me.data && (!e.target_section_ids.length || (me.data.section_id && e.target_section_ids.includes(me.data.section_id)))
  const canReply = !!me.data && e.status === 'published' && e.rsvp_enabled && forMe && now < e.ends_at && (!e.rsvp_deadline || e.rsvp_deadline >= today)
  const prog = programme.data?.[0]

  const reply = async (response: string) => {
    setError(null)
    try { await rpc('event_rsvp', { p_choir: choir.id, p_id: e.id, p_response: response, p_note: mine.data?.note ?? '' }); reload() } catch (err) { setError(err) }
  }

  return (
    <>
      <Link to={`/app/c/${choir.id}/calendar`} className="text-sm font-semibold text-night/60 hover:text-night">← Calendar</Link>
      <PageHeader title={e.title} subtitle={<>{whenLabel(e.starts_at, e.ends_at, e.timezone)} · {e.category} {e.status !== 'published' && <StatusBadge status={e.status} />}</>}
        actions={<>
          {can('events.edit') && !['cancelled', 'archived'].includes(e.status) && <Button variant="secondary" onClick={() => setEditing(true)}>Edit</Button>}
          {can('events.publish') && e.status === 'draft' && <Button onClick={() => setAction('publish')}>Publish</Button>}
          {can('events.cancel') && e.status === 'published' && <Button variant="ghost" onClick={() => setAction('cancel')}>Cancel event</Button>}
          {can('events.edit') && e.status === 'published' && now >= e.starts_at && <Button variant="secondary" onClick={() => setAction('complete')}>Mark completed</Button>}
          {can('events.edit') && ['draft', 'completed', 'cancelled'].includes(e.status) && <Button variant="ghost" onClick={() => setAction('archive')}>Archive</Button>}
        </>} />
      <ErrorNote error={error} className="mb-4" />
      {e.status === 'cancelled' && <div className="mb-4"><Notice tone="warn">This event is cancelled: {e.cancel_reason}</Notice></div>}
      <div className="grid gap-6 lg:grid-cols-3">
        <div className="grid content-start gap-6 lg:col-span-2">
          <Card title="Details">
            <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
              <dt className="text-night/60">Venue</dt><dd>{e.venue || '—'}</dd>
              <dt className="text-night/60">For</dt><dd>{e.target_section_ids.length ? e.target_section_ids.map((id) => sections.find((s) => s.id === id)?.name).join(', ') : 'The whole choir'}</dd>
              {e.organiser_name && <><dt className="text-night/60">Organiser</dt><dd>{e.organiser_name}</dd></>}
              {e.coordinator_name && <><dt className="text-night/60">Coordinator</dt><dd>{e.coordinator_name}</dd></>}
              {e.attendance_required && <><dt className="text-night/60">Attendance</dt><dd>Taken</dd></>}
              {e.series_id && <><dt className="text-night/60">Series</dt><dd>Part of a repeating series</dd></>}
              {e.description && <><dt className="text-night/60">About</dt><dd className="whitespace-pre-line">{e.description}</dd></>}
            </dl>
          </Card>
          {(prog || (can('programmes.create') && !['cancelled', 'archived'].includes(e.status))) && (
            <Card title="Music programme">
              {prog ? (
                <p className="text-sm"><Link className="font-semibold text-accent" to={`/app/c/${choir.id}/programmes/${prog.id}`}>{prog.title}</Link> · {prog.item_count} songs {prog.status !== 'published' && <StatusBadge status={prog.status} />}</p>
              ) : <Button size="sm" onClick={() => setCreating(true)}>Create programme</Button>}
            </Card>
          )}
          {can('events.rsvp_manage') && e.rsvp_enabled && <RsvpList ev={e} onChanged={reload} />}
        </div>
        <div className="grid content-start gap-6">
          {e.rsvp_enabled && access.membership_id && (
            <Card title="Your reply">
              {mine.data && <p className="mb-3 text-sm">You said: <strong>{RESPONSE[mine.data.response]}</strong></p>}
              {canReply ? (
                <div className="flex flex-wrap gap-2">
                  {(['yes', 'maybe', 'no'] as const).map((r) => <Button key={r} size="sm" variant={mine.data?.response === r ? 'primary' : 'secondary'} onClick={() => reply(r)}>{RESPONSE[r]}</Button>)}
                </div>
              ) : <p className="text-sm text-night/60">{!forMe ? 'This event is for other sections.' : e.status !== 'published' ? 'Replies are closed.' : e.rsvp_deadline && e.rsvp_deadline < today ? 'The date for replies has passed. Speak to the secretary.' : 'Replies are closed.'}</p>}
              {e.rsvp_deadline && <p className="mt-2 text-xs text-night/55">Reply by {dayLabel(e.rsvp_deadline)}</p>}
            </Card>
          )}
        </div>
      </div>
      <Modal open={editing} onClose={() => setEditing(false)} title="Edit event" wide>{editing && <EventForm event={e} onDone={() => { setEditing(false); reload() }} />}</Modal>
      <ReasonModal open={!!action} onClose={() => setAction(null)}
        title={action === 'publish' ? 'Publish this event' : action === 'cancel' ? 'Cancel this event' : action === 'complete' ? 'Mark as completed' : 'Archive this event'}
        body={<div className="space-y-3">
          <p>{action === 'publish' ? 'Members will see it in their calendar.' : action === 'cancel' ? 'Members will see that it is cancelled, and why.' : action === 'complete' ? 'The event took place.' : 'It leaves the calendar. Nothing is deleted.'}</p>
          {e.series_id && (action === 'publish' || action === 'cancel') && <Select label="Apply to" value={scope} onChange={(x) => setScope(x.target.value)} options={[{ value: 'one', label: 'This event only' }, { value: 'following', label: 'This and following events in the series' }]} />}
        </div>}
        confirmLabel={action === 'cancel' ? 'Cancel event' : 'Confirm'} danger={action === 'cancel'} requireReason={action === 'cancel'}
        onConfirm={async (reason) => { await rpc('event_set_status', { p_choir: choir.id, p_id: e.id, p_action: action, p_reason: reason, p_scope: scope }); reload() }} />
      <Modal open={creating} onClose={() => setCreating(false)} title="Create programme">{creating && <NewProgramme ev={e} onDone={() => setCreating(false)} />}</Modal>
    </>
  )
}

function RsvpList({ ev, onChanged }: { ev: Ev; onChanged: () => void }) {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const list = useQuery({ queryKey: ['rsvp-list', ev.id], queryFn: () => rpc<{ membership_id: string; full_name: string; section: string; response: string; note: string }[]>('event_rsvp_list', { p_choir: choir.id, p_id: ev.id }) })
  const [error, setError] = useState<unknown>(null)
  const counts = { yes: 0, no: 0, maybe: 0, none: 0 }
  for (const r of list.data ?? []) counts[(r.response || 'none') as keyof typeof counts]++
  return (
    <Card title="Replies">
      <p className="mb-3 text-sm">{counts.yes} coming · {counts.maybe} maybe · {counts.no} not coming · {counts.none} no reply</p>
      <ErrorNote error={error} />
      {list.isLoading ? <Loading /> : (
        <Table head={['Member', 'Section', 'Reply', '']}>
          {(list.data ?? []).map((r) => (
            <tr key={r.membership_id}>
              <Td>{r.full_name}{r.note && <span className="block text-xs text-night/55">{r.note}</span>}</Td>
              <Td>{r.section || '—'}</Td>
              <Td>{r.response ? RESPONSE[r.response] : <span className="text-night/50">No reply</span>}</Td>
              <Td className="text-right">
                {!['cancelled', 'archived'].includes(ev.status) && (
                  <select aria-label={`Record reply for ${r.full_name}`} className="rounded border border-night/20 px-2 py-1 text-xs" value={r.response} onChange={async (e) => {
                    setError(null)
                    try { await rpc('event_rsvp_for', { p_choir: choir.id, p_id: ev.id, p_membership: r.membership_id, p_response: e.target.value, p_note: '' }); qc.invalidateQueries({ queryKey: ['rsvp-list', ev.id] }); onChanged() }
                    catch (err) { setError(err) }
                  }}>
                    <option value="">No reply</option><option value="yes">Coming</option><option value="maybe">Maybe</option><option value="no">Not coming</option>
                  </select>
                )}
              </Td>
            </tr>
          ))}
        </Table>
      )}
    </Card>
  )
}

function NewProgramme({ ev, onDone }: { ev: Ev; onDone: () => void }) {
  const { choir } = useChoir()
  const nav = useNavigate()
  const templates = useQuery({ queryKey: ['prog-templates', choir.id], queryFn: () => rpc<{ id: string; name: string; builtin: boolean; slots: string[] }[]>('programme_templates_list', { p_choir: choir.id }) })
  const [tpl, setTpl] = useState(ev.category === 'Mass' ? 'builtin:mass' : ev.category === 'Concert' ? 'builtin:concert' : 'builtin:blank')
  const [title, setTitle] = useState(ev.title)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { const id = await rpc<string>('programme_create', { p_choir: choir.id, p_event: ev.id, p_title: title, p_template: tpl }); onDone(); nav(`/app/c/${choir.id}/programmes/${id}`) }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label="Title" required maxLength={200} value={title} onChange={(e) => setTitle(e.target.value)} />
      <Select label="Start from" value={tpl} onChange={(e) => setTpl(e.target.value)} options={(templates.data ?? []).map((t) => ({ value: t.id, label: `${t.name}${t.slots.length ? ` (${t.slots.length} slots)` : ''}` }))} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Create</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------
export function ProgrammesPage() {
  const { choir } = useChoir()
  const tz = choir.timezone || 'Africa/Accra'
  const list = useQuery({
    queryKey: ['programmes', choir.id],
    queryFn: async () => (await rows<unknown[]>(supabase.from('programmes').select('id, title, status, item_count, version_number, event_id, events(title, starts_at)').eq('choir_id', choir.id).order('created_at', { ascending: false }).limit(200))) as (Programme & { events: { title: string; starts_at: string } | null })[],
  })
  return (
    <>
      <PageHeader eyebrow="Choir" title="Music programmes" subtitle="What the choir sings at each event. Create a programme from the event's page." />
      <Card>
        <ErrorNote error={list.error} />
        {list.isLoading ? <Loading /> : !list.data?.length ? <EmptyState title="No programmes yet">Open an event in the calendar and choose "Create programme".</EmptyState> : (
          <Table head={['Programme', 'Event', 'Songs', 'Status']}>
            {[...list.data].sort((a, b) => (b.events?.starts_at ?? '').localeCompare(a.events?.starts_at ?? '')).map((p) => (
              <tr key={p.id}>
                <Td><Link className="font-semibold hover:text-accent" to={p.id}>{p.title}</Link>{p.version_number > 1 && <span className="block text-xs text-night/55">Version {p.version_number}</span>}</Td>
                <Td className="text-night/70">{p.events ? `${dayLabel(inTz(p.events.starts_at, tz).date)}` : '—'}</Td>
                <Td>{p.item_count}</Td>
                <Td><StatusBadge status={p.status} /></Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  )
}

type SongOpt = { id: string; title: string; composer: string; category: string; followed: boolean; preferred_version_id: string | null; versions: { id: string; label: string }[] }
const newId = () => crypto.randomUUID().replace(/-/g, '').slice(0, 16)
const PERFORMED: Record<string, string> = { planned: 'Planned', performed: 'Sung', skipped: 'Skipped', replaced: 'Replaced' }

export function ProgrammePage() {
  const { programmeId = '' } = useParams()
  const { choir, sections, can } = useChoir()
  const qc = useQueryClient()
  const key = ['programme', programmeId]
  const p = useQuery({ queryKey: key, queryFn: () => rows<(Programme & { events: Ev }) | null>(supabase.from('programmes').select('*, events(*)').eq('id', programmeId).eq('choir_id', choir.id).maybeSingle()) })
  const [mode, setMode] = useState<'view' | 'edit' | 'record'>('view')
  const [action, setAction] = useState<string | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = () => { qc.invalidateQueries({ queryKey: key }); qc.invalidateQueries({ queryKey: ['programmes', choir.id] }) }
  if (p.isLoading) return <Loading />
  if (p.error) return <ErrorNote error={p.error} />
  const pr = p.data
  if (!pr) return <EmptyState title="Programme not found">It may not be published yet.</EmptyState>
  const ev = pr.events
  const editable = ['draft', 'returned'].includes(pr.status)
  const secName = (id: string | null) => sections.find((s) => s.id === id)?.name

  return (
    <>
      <Link to={`/app/c/${choir.id}/programmes`} className="text-sm font-semibold text-night/60 hover:text-night">← Programmes</Link>
      <PageHeader title={pr.title} subtitle={<><Link className="underline" to={`/app/c/${choir.id}/calendar/${pr.event_id}`}>{ev ? whenLabel(ev.starts_at, ev.ends_at, ev.timezone) : 'Event'}</Link> · <StatusBadge status={pr.status} /> {pr.version_number > 1 && `· version ${pr.version_number}`}</>}
        actions={mode === 'view' && <>
          {can('programmes.edit') && editable && <Button variant="secondary" onClick={() => setMode('edit')}>Edit</Button>}
          {can('programmes.submit') && editable && <Button onClick={() => setAction('submit')}>Submit for approval</Button>}
          {can('programmes.approve') && pr.status === 'submitted' && <><Button onClick={() => setAction('approve')}>Approve</Button><Button variant="secondary" onClick={() => setAction('return')}>Return</Button></>}
          {can('programmes.publish') && pr.status === 'approved' && <Button onClick={() => setAction('publish')}>Publish</Button>}
          {can('programmes.record_performed') && ['published', 'completed'].includes(pr.status) && <Button variant="secondary" onClick={() => setMode('record')}>Record what was sung</Button>}
          {(can('programmes.record_performed') || can('programmes.publish')) && pr.status === 'published' && ev && new Date().toISOString() >= ev.starts_at && <Button variant="secondary" onClick={() => setAction('complete')}>Mark completed</Button>}
          {can('programmes.edit') && ['submitted', 'approved', 'published'].includes(pr.status) && <Button variant="ghost" onClick={() => setAction('reopen')}>Reopen for changes</Button>}
          {can('programmes.edit') && ['draft', 'returned', 'completed'].includes(pr.status) && <Button variant="ghost" onClick={() => setAction('archive')}>Archive</Button>}
        </>} />
      <ErrorNote error={error} className="mb-4" />
      {pr.review_note && ['returned', 'draft'].includes(pr.status) && <div className="mb-4"><Notice tone="warn">Returned by {pr.reviewed_by_name}: "{pr.review_note}"</Notice></div>}
      {pr.status === 'submitted' && <div className="mb-4"><Notice>Submitted by {pr.submitted_by_name} on {fmtDateTime(pr.submitted_at)}. Waiting for approval.</Notice></div>}
      {mode === 'edit' ? <ProgrammeEditor pr={pr} onDone={() => { setMode('view'); reload() }} />
        : mode === 'record' ? <RecordForm pr={pr} onDone={() => { setMode('view'); reload() }} />
        : (
          <div className="grid gap-6 lg:grid-cols-3">
            <Card className="lg:col-span-2" title="Order">
              {!pr.content.slots.length ? <EmptyState title="No slots yet" /> : (
                <ol className="space-y-4">
                  {pr.content.slots.map((s) => (
                    <li key={s.id}>
                      <p className="text-xs font-semibold uppercase tracking-wide text-accent">{s.name}</p>
                      {s.instructions && <p className="text-xs text-night/60">{s.instructions}</p>}
                      <ul className="mt-1 space-y-1">
                        {s.items.length ? s.items.map((i) => (
                          <li key={i.id} className="text-sm">
                            <Link className="font-semibold hover:text-accent" to={`/app/c/${choir.id}/library/${i.song_id}`}>{i.title}</Link>
                            <span className="text-night/60">{[i.composer, i.version_label, secName(i.section_id)].filter(Boolean).map((x) => ` · ${x}`).join('')}</span>
                            {i.note && <span className="block text-xs text-night/60">{i.note}</span>}
                            {i.performed !== 'planned' && <span className="block text-xs"><Badge tone={i.performed === 'performed' ? 'active' : 'inactive'}>{PERFORMED[i.performed]}</Badge> {i.performed_note}</span>}
                          </li>
                        )) : <li className="text-sm text-night/45">—</li>}
                      </ul>
                    </li>
                  ))}
                </ol>
              )}
            </Card>
            <Card title="Notes">
              <p className="whitespace-pre-line text-sm">{pr.notes || '—'}</p>
              {pr.published_at && <p className="mt-3 text-xs text-night/55">Published by {pr.published_by_name}, {fmtDateTime(pr.published_at)}</p>}
              {pr.reviewed_at && pr.status !== 'returned' && <p className="text-xs text-night/55">Approved by {pr.reviewed_by_name}</p>}
            </Card>
          </div>
        )}
      <ReasonModal open={!!action} onClose={() => setAction(null)}
        title={{ submit: 'Submit for approval', approve: 'Approve', return: 'Return for changes', publish: 'Publish to members', reopen: 'Reopen for changes', complete: 'Mark completed', archive: 'Archive' }[action ?? ''] ?? ''}
        body={action === 'reopen' ? 'It goes back to draft with a new version number. Members stop seeing it until it is published again.' : action === 'publish' ? 'Everyone in the choir will see it.' : undefined}
        confirmLabel="Confirm" requireReason={action === 'return'}
        onConfirm={async (note) => { setError(null); await rpc('programme_set_status', { p_choir: choir.id, p_id: pr.id, p_action: action, p_note: note }); reload() }} />
    </>
  )
}

function ProgrammeEditor({ pr, onDone }: { pr: Programme; onDone: () => void }) {
  const { choir, sections } = useChoir()
  const songs = useQuery({ queryKey: ['prog-songs', choir.id], queryFn: () => rpc<SongOpt[]>('programme_song_options', { p_choir: choir.id }) })
  const [title, setTitle] = useState(pr.title)
  const [notes, setNotes] = useState(pr.notes)
  const [slots, setSlots] = useState<Slot[]>(() => structuredClone(pr.content.slots))
  const [picking, setPicking] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [tplName, setTplName] = useState('')
  const [tplMsg, setTplMsg] = useState<string | null>(null)
  const upd = (id: string, f: (s: Slot) => Slot) => setSlots((xs) => xs.map((s) => (s.id === id ? f(s) : s)))
  const move = (i: number, d: number) => setSlots((xs) => { const ys = [...xs]; const j = i + d; if (j < 0 || j >= ys.length) return xs; [ys[i], ys[j]] = [ys[j], ys[i]]; return ys })

  return (
    <div className="grid gap-6">
      <Card title="Programme">
        <div className="grid gap-4 sm:grid-cols-2">
          <TextInput label="Title" required maxLength={200} value={title} onChange={(e) => setTitle(e.target.value)} />
          <TextArea label="Notes for the choir" rows={2} maxLength={3000} value={notes} onChange={(e) => setNotes(e.target.value)} />
        </div>
      </Card>
      {slots.map((s, i) => (
        <Card key={s.id}>
          <div className="mb-3 grid gap-3 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
            <TextInput label="Slot" required maxLength={80} value={s.name} onChange={(e) => upd(s.id, (x) => ({ ...x, name: e.target.value }))} />
            <TextInput label="Instructions (optional)" maxLength={500} value={s.instructions} onChange={(e) => upd(s.id, (x) => ({ ...x, instructions: e.target.value }))} />
            <div className="flex gap-1">
              <Button size="sm" variant="ghost" aria-label="Move up" onClick={() => move(i, -1)}>↑</Button>
              <Button size="sm" variant="ghost" aria-label="Move down" onClick={() => move(i, 1)}>↓</Button>
              <Button size="sm" variant="ghost" onClick={() => setSlots((xs) => xs.filter((x) => x.id !== s.id))}>Remove</Button>
            </div>
          </div>
          <ul className="space-y-2">
            {s.items.map((it) => {
              const song = songs.data?.find((x) => x.id === it.song_id)
              return (
                <li key={it.id} className="grid gap-2 rounded-lg border border-night/10 p-3 sm:grid-cols-[1fr_160px_140px_auto] sm:items-end">
                  <div><p className="font-semibold">{it.title}</p><p className="text-xs text-night/55">{it.composer}</p>
                    <input aria-label="Note" className="mt-1 w-full rounded border border-night/15 px-2 py-1 text-xs" placeholder="Note (optional)" maxLength={300} value={it.note}
                      onChange={(e) => upd(s.id, (x) => ({ ...x, items: x.items.map((y) => (y.id === it.id ? { ...y, note: e.target.value } : y)) }))} /></div>
                  <Select label="Version" value={it.song_version_id} onChange={(e) => upd(s.id, (x) => ({ ...x, items: x.items.map((y) => (y.id === it.id ? { ...y, song_version_id: e.target.value } : y)) }))}
                    options={(song?.versions ?? [{ id: it.song_version_id, label: it.version_label }]).map((v) => ({ value: v.id, label: v.label }))} />
                  <Select label="Sung by" value={it.section_id ?? ''} onChange={(e) => upd(s.id, (x) => ({ ...x, items: x.items.map((y) => (y.id === it.id ? { ...y, section_id: e.target.value || null } : y)) }))}
                    options={[{ value: '', label: 'Everyone' }, ...sections.filter((x) => x.active).map((x) => ({ value: x.id, label: x.name }))]} />
                  <Button size="sm" variant="ghost" onClick={() => upd(s.id, (x) => ({ ...x, items: x.items.filter((y) => y.id !== it.id) }))}>Remove</Button>
                </li>
              )
            })}
          </ul>
          <Button className="mt-3" size="sm" variant="secondary" onClick={() => setPicking(s.id)}>Add song</Button>
        </Card>
      ))}
      <div className="flex flex-wrap gap-2">
        <Button variant="secondary" onClick={() => setSlots((xs) => [...xs, { id: newId(), name: 'New slot', instructions: '', items: [] }])}>Add slot</Button>
      </div>
      <ErrorNote error={error} />
      <div className="flex flex-wrap justify-end gap-2">
        <Button variant="secondary" onClick={onDone}>Cancel</Button>
        <Button busy={busy} onClick={async () => {
          setBusy(true); setError(null)
          try { await rpc('programme_save', { p_choir: choir.id, p_id: pr.id, p_title: title, p_notes: notes, p_content: { slots } }); onDone() }
          catch (e) { setError(e) } finally { setBusy(false) }
        }}>Save programme</Button>
      </div>
      <Card title="Save this order as a template">
        <div className="grid gap-2 sm:grid-cols-[1fr_auto] sm:items-end">
          <TextInput label="Template name" maxLength={80} value={tplName} onChange={(e) => { setTplName(e.target.value); setTplMsg(null) }} placeholder="e.g. Our Sunday order" />
          <Button variant="secondary" disabled={tplName.trim().length < 2} onClick={async () => {
            try { await rpc('programme_template_save', { p_choir: choir.id, p_id: null, p_name: tplName, p_slots: slots.map((s) => s.name) }); setTplMsg('Template saved.') } catch (e) { setTplMsg(e instanceof Error ? e.message : String(e)) }
          }}>Save template</Button>
        </div>
        {tplMsg && <p className="mt-2 text-sm">{tplMsg}</p>}
      </Card>
      <Modal open={!!picking} onClose={() => setPicking(null)} title="Add a song" wide>
        {picking && <SongPicker songs={songs.data ?? []} loading={songs.isLoading} onPick={(song) => {
          upd(picking, (x) => ({ ...x, items: [...x.items, { id: newId(), song_id: song.id, song_version_id: song.preferred_version_id ?? song.versions[0]?.id ?? '', title: song.title, composer: song.composer, version_label: '', section_id: null, note: '', performed: 'planned', performed_note: '' }] }))
          setPicking(null)
        }} />}
      </Modal>
    </div>
  )
}

function SongPicker({ songs, loading, onPick }: { songs: SongOpt[]; loading: boolean; onPick: (s: SongOpt) => void }) {
  const [q, setQ] = useState('')
  const [onlyOurs, setOnlyOurs] = useState(true)
  const list = songs.filter((s) => (!onlyOurs || s.followed) && (!q || `${s.title} ${s.composer}`.toLowerCase().includes(q.toLowerCase()))).slice(0, 100)
  return (
    <div className="flex flex-col gap-3">
      <TextInput label="Search" value={q} onChange={(e) => setQ(e.target.value)} />
      <Checkbox label="Only songs in our library" checked={onlyOurs} onChange={setOnlyOurs} />
      {loading ? <Loading /> : !list.length ? <EmptyState title="No songs found">{onlyOurs ? 'Untick "Only songs in our library" to search everything shared with the choir.' : 'Publish songs in the music library first.'}</EmptyState> : (
        <ul className="max-h-[50vh] divide-y divide-night/5 overflow-y-auto">
          {list.map((s) => (
            <li key={s.id} className="flex items-center justify-between gap-2 py-2 text-sm">
              <span><strong>{s.title}</strong> <span className="text-night/55">{[s.composer, s.category].filter(Boolean).join(' · ')}</span></span>
              <Button size="sm" variant="secondary" onClick={() => onPick(s)}>Add</Button>
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}

function RecordForm({ pr, onDone }: { pr: Programme; onDone: () => void }) {
  const { choir } = useChoir()
  const [marks, setMarks] = useState<Record<string, { performed: string; performed_note: string }>>(() => Object.fromEntries(pr.content.slots.flatMap((s) => s.items).map((i) => [i.id, { performed: i.performed, performed_note: i.performed_note }])))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <Card title="What was sung">
      <ul className="space-y-3">
        {pr.content.slots.flatMap((s) => s.items.map((i) => (
          <li key={i.id} className="grid gap-2 sm:grid-cols-[1fr_150px_1fr] sm:items-end">
            <p className="text-sm"><span className="text-xs uppercase text-accent">{s.name}</span><br /><strong>{i.title}</strong></p>
            <Select label="Result" value={marks[i.id].performed} onChange={(e) => setMarks((m) => ({ ...m, [i.id]: { ...m[i.id], performed: e.target.value } }))} options={Object.entries(PERFORMED).map(([value, label]) => ({ value, label }))} />
            <TextInput label="Note" maxLength={300} value={marks[i.id].performed_note} onChange={(e) => setMarks((m) => ({ ...m, [i.id]: { ...m[i.id], performed_note: e.target.value } }))} placeholder="e.g. replaced by …" />
          </li>
        )))}
      </ul>
      <ErrorNote error={error} className="mt-3" />
      <div className="mt-4 flex justify-end gap-2">
        <Button variant="secondary" onClick={onDone}>Cancel</Button>
        <Button busy={busy} onClick={async () => {
          setBusy(true); setError(null)
          try { await rpc('programme_record', { p_choir: choir.id, p_id: pr.id, p_marks: Object.entries(marks).map(([item_id, m]) => ({ item_id, ...m })) }); onDone() }
          catch (e) { setError(e) } finally { setBusy(false) }
        }}>Save record</Button>
      </div>
    </Card>
  )
}


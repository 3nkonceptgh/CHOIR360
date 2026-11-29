// Applications (reviewers), My membership (the member themselves), and joining a choir.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { Shell } from '../../components/Shell'
import { Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, Select, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { fmtDate, fmtDateTime, statusLabel } from '../../lib/format'
import { useSession } from '../../lib/session'
import { supabase } from '../../lib/supabase'
import { useChoir } from './Choir'
import type { Member } from './Members'
import { MyItemsCard } from './Assets'
import { StatementCard } from './Finance'

type Application = {
  id: string; choir_id: string; user_id: string; full_name: string; email: string; phone: string; gender: string; date_of_birth: string | null
  preferred_section_id: string | null; experience: string; message: string; status: string; submitted_at: string; review_note: string
  reviewed_by_name: string; reviewed_at: string | null; membership_id: string | null
}
type Dup = { id: string; full_name: string; member_number: string; status: string; match: string[] }

// ---------------------------------------------------------------------------------------
export function ApplicationsPage() {
  const { choir, sections, can } = useChoir()
  const [tab, setTab] = useState<'submitted' | 'changes_requested' | 'decided'>('submitted')
  const [open, setOpen] = useState<Application | null>(null)
  const apps = useQuery({
    queryKey: ['applications', choir.id],
    enabled: can('members.approve'),
    queryFn: () => rows<Application[]>(supabase.from('membership_applications').select('*').eq('choir_id', choir.id).order('submitted_at', { ascending: false })),
  })
  if (!can('members.approve')) return <EmptyState title="No access" />
  const list = (apps.data ?? []).filter((a) => (tab === 'decided' ? !['submitted', 'changes_requested'].includes(a.status) : a.status === tab))
  const count = (s: string) => (apps.data ?? []).filter((a) => a.status === s).length
  const sec = (id: string | null) => sections.find((s) => s.id === id)?.name ?? '—'

  return (
    <>
      <PageHeader eyebrow="Choir" title="Applications" subtitle={choir.accepting_applications ? 'People who applied online to join the choir.' : 'The choir is not taking applications at the moment (Choir settings).'} />
      <Tabs value={tab} onChange={setTab} tabs={[
        { value: 'submitted', label: `Waiting (${count('submitted')})` },
        { value: 'changes_requested', label: `Changes asked (${count('changes_requested')})` },
        { value: 'decided', label: 'Decided' },
      ]} />
      <Card>
        <ErrorNote error={apps.error} />
        {apps.isLoading ? <Loading /> : !list.length ? <EmptyState title="Nothing here" /> : (
          <Table head={['Applicant', 'Section wanted', 'Sent', 'Status', '']}>
            {list.map((a) => (
              <tr key={a.id}>
                <Td><span className="font-semibold">{a.full_name}</span><span className="block text-xs text-night/55">{a.email} · {a.phone}</span></Td>
                <Td>{sec(a.preferred_section_id)}</Td>
                <Td className="text-night/70">{fmtDate(a.submitted_at)}</Td>
                <Td><StatusBadge status={a.status} /></Td>
                <Td className="text-right"><Button size="sm" variant="secondary" onClick={() => setOpen(a)}>Open</Button></Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={!!open} onClose={() => setOpen(null)} title={open ? `Application: ${open.full_name}` : ''} wide>
        {open && <Review key={open.id} app={open} onDone={() => setOpen(null)} />}
      </Modal>
    </>
  )
}

function Review({ app, onDone }: { app: Application; onDone: () => void }) {
  const { choir, sections } = useChoir()
  const qc = useQueryClient()
  const { me } = useSession()
  const dups = useQuery({
    queryKey: ['app-dups', app.id],
    enabled: app.status === 'submitted',
    queryFn: () => rpc<Dup[]>('application_duplicates', { p_choir: choir.id, p_id: app.id }),
  })
  const [decision, setDecision] = useState('approve')
  const [note, setNote] = useState('')
  const [section, setSection] = useState(app.preferred_section_id ?? '')
  const [link, setLink] = useState('')
  const [confirmDup, setConfirmDup] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [result, setResult] = useState<string | null>(null)
  const own = app.user_id === me?.profile.id
  const hasDups = (dups.data?.length ?? 0) > 0

  return (
    <div className="flex flex-col gap-5">
      <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
        <dt className="text-night/60">Email</dt><dd>{app.email}</dd>
        <dt className="text-night/60">Phone</dt><dd>{app.phone}</dd>
        <dt className="text-night/60">Gender</dt><dd>{statusLabel(app.gender === 'unspecified' ? 'not stated' : app.gender)}</dd>
        <dt className="text-night/60">Date of birth</dt><dd>{fmtDate(app.date_of_birth) || '—'}</dd>
        <dt className="text-night/60">Section wanted</dt><dd>{sections.find((s) => s.id === app.preferred_section_id)?.name ?? '—'}</dd>
        <dt className="text-night/60">Experience</dt><dd className="whitespace-pre-line">{app.experience || '—'}</dd>
        <dt className="text-night/60">Message</dt><dd className="whitespace-pre-line">{app.message || '—'}</dd>
        <dt className="text-night/60">Sent</dt><dd>{fmtDateTime(app.submitted_at)}</dd>
        {app.reviewed_at && <><dt className="text-night/60">Last decision</dt><dd>{statusLabel(app.status)} by {app.reviewed_by_name}, {fmtDate(app.reviewed_at)}{app.review_note ? `: "${app.review_note}"` : ''}</dd></>}
      </dl>
      {result && <Notice tone="success">{result}</Notice>}
      {app.status === 'submitted' && !result && (own ? <Notice tone="warn">This is your own application. Another officer must decide it.</Notice> : (
        <form className="flex flex-col gap-4 border-t border-night/10 pt-4" onSubmit={async (e) => {
          e.preventDefault(); setBusy(true); setError(null)
          try {
            const r = await rpc<{ status: string; member_number?: string; duplicates?: Dup[] }>('application_decide', {
              p_choir: choir.id, p_id: app.id, p_decision: decision, p_note: note, p_section: section || null, p_link_membership: link || null, p_confirm_duplicate: confirmDup,
            })
            if (r.duplicates) { setError(new Error('This person may already be on the register. Link the existing record, or tick "Add as a new member".')); return }
            setResult(r.status === 'approved' ? `Approved. Member number ${r.member_number}.` : r.status === 'rejected' ? 'Application rejected.' : 'Changes requested. The applicant can edit and resend it.')
            qc.invalidateQueries({ queryKey: ['applications', choir.id] })
            qc.invalidateQueries({ queryKey: ['members', choir.id] })
          } catch (err) { setError(err) } finally { setBusy(false) }
        }}>
          <Select label="Decision" value={decision} onChange={(e) => setDecision(e.target.value)} options={[{ value: 'approve', label: 'Approve' }, { value: 'request_changes', label: 'Ask for changes' }, { value: 'reject', label: 'Reject' }]} />
          {decision === 'approve' && (
            <>
              <Select label="Section" value={section} onChange={(e) => setSection(e.target.value)} options={[{ value: '', label: 'No section yet' }, ...sections.filter((s) => s.active).map((s) => ({ value: s.id, label: s.name }))]} />
              {hasDups && (
                <Notice tone="warn">
                  Possibly already on the register:
                  <div className="mt-2 flex flex-col gap-2">
                    {dups.data!.map((d) => (
                      <Checkbox key={d.id} checked={link === d.id} onChange={(v) => { setLink(v ? d.id : ''); setConfirmDup(false) }}
                        label={<>Link to <strong>{d.full_name}</strong> {d.member_number && `(${d.member_number})`}</>} hint={`Same ${d.match.join(' and ')}`} />
                    ))}
                    <Checkbox checked={confirmDup && !link} onChange={(v) => { setConfirmDup(v); if (v) setLink('') }} label="Add as a new member anyway" />
                  </div>
                </Notice>
              )}
            </>
          )}
          <TextArea label={decision === 'approve' ? 'Note to the applicant (optional)' : 'Tell the applicant why'} required={decision !== 'approve'} maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} />
          <ErrorNote error={error} />
          <div className="flex justify-end gap-2">
            <Button variant="secondary" onClick={onDone}>Close</Button>
            <Button type="submit" busy={busy} variant={decision === 'reject' ? 'danger' : 'primary'}>Confirm decision</Button>
          </div>
        </form>
      ))}
    </div>
  )
}

// ---------------------------------------------------------------------------------------
type Private = { date_of_birth: string | null; address: string; occupation: string; emergency_contact_name: string; emergency_contact_phone: string }

export function MyMembershipPage() {
  const { access, choir, sections } = useChoir()
  const qc = useQueryClient()
  const data = useQuery({
    queryKey: ['my-membership', access.membership_id],
    enabled: !!access.membership_id,
    queryFn: async () => ({
      m: await rows<Member>(supabase.from('memberships').select('*').eq('id', access.membership_id!).single()),
      p: await rows<Private | null>(supabase.from('member_private').select('*').eq('membership_id', access.membership_id!).maybeSingle()),
    }),
  })
  const [f, setF] = useState<Record<string, string> | null>(null)
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  if (!access.membership_id) return <EmptyState title="You are not a member of this choir" />
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const { m, p } = data.data!
  const v = f ?? { phone: m.phone, date_of_birth: p?.date_of_birth ?? '', address: p?.address ?? '', occupation: p?.occupation ?? '', emergency_contact_name: p?.emergency_contact_name ?? '', emergency_contact_phone: p?.emergency_contact_phone ?? '' }
  const set = (k: string, val: string) => { setSaved(false); setF({ ...v, [k]: val }) }

  return (
    <>
      <PageHeader eyebrow={choir.name} title="My membership" subtitle="Keep your contact and emergency details up to date. Other changes go through the choir secretary." />
      <div className="grid gap-6 lg:grid-cols-2">
        <Card title="Your record">
          <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
            <dt className="text-night/60">Name</dt><dd>{m.full_name}</dd>
            <dt className="text-night/60">Member number</dt><dd>{m.member_number || '—'}</dd>
            <dt className="text-night/60">Section</dt><dd>{sections.find((s) => s.id === m.section_id)?.name ?? '—'}</dd>
            <dt className="text-night/60">Status</dt><dd><StatusBadge status={m.status} /></dd>
            <dt className="text-night/60">Joined</dt><dd>{fmtDate(m.joined_on) || '—'}</dd>
            <dt className="text-night/60">Email</dt><dd>{m.email || '—'}</dd>
          </dl>
        </Card>
        <Card title="Your details">
          <form className="grid gap-4" onSubmit={async (e) => {
            e.preventDefault(); setBusy(true); setError(null); setSaved(false)
            try { await rpc('member_update_mine', { p_choir: choir.id, p: v }); await qc.invalidateQueries({ queryKey: ['my-membership'] }); setF(null); setSaved(true) }
            catch (err) { setError(err) } finally { setBusy(false) }
          }}>
            <TextInput label="Phone" required maxLength={40} value={v.phone} onChange={(e) => set('phone', e.target.value)} />
            <TextInput label="Date of birth" type="date" value={v.date_of_birth} onChange={(e) => set('date_of_birth', e.target.value)} />
            <TextArea label="Address" rows={2} maxLength={500} value={v.address} onChange={(e) => set('address', e.target.value)} />
            <TextInput label="Occupation" maxLength={120} value={v.occupation} onChange={(e) => set('occupation', e.target.value)} />
            <TextInput label="Emergency contact" maxLength={120} value={v.emergency_contact_name} onChange={(e) => set('emergency_contact_name', e.target.value)} />
            <TextInput label="Emergency contact phone" maxLength={40} value={v.emergency_contact_phone} onChange={(e) => set('emergency_contact_phone', e.target.value)} />
            <ErrorNote error={error} />
            {saved && <Notice tone="success">Saved.</Notice>}
            <div><Button type="submit" busy={busy}>Save</Button></div>
          </form>
        </Card>
        <div className="lg:col-span-2"><StatementCard /></div>
        <MyItemsCard />
      </div>
    </>
  )
}

// ---------------------------------------------------------------------------------------
type JoinChoir = { id: string; name: string; description: string; organisation_name: string; accepting_applications: boolean; is_member: boolean; application_status: string | null }
const joinNav = [{ items: [{ to: '/app', label: 'My workspaces', end: true }, { to: '/app/join', label: 'Join a choir' }, { to: '/app/account', label: 'My account' }] }]

export function JoinListPage() {
  const list = useQuery({ queryKey: ['join-choirs'], queryFn: () => rpc<JoinChoir[]>('join_choirs') })
  return (
    <Shell groups={joinNav}>
      <PageHeader eyebrow="Join" title="Join a choir" subtitle="Choirs that welcome new members. Apply online; the choir's officers will review your application." />
      <ErrorNote error={list.error} />
      {list.isLoading ? <Loading /> : !list.data?.length ? <EmptyState title="No choirs are listed yet" /> : (
        <div className="grid gap-4 sm:grid-cols-2">
          {list.data.map((c) => (
            <Card key={c.id}>
              <p className="font-display text-lg font-semibold">{c.name}</p>
              <p className="text-sm text-night/60">{c.organisation_name}</p>
              {c.description && <p className="mt-2 line-clamp-3 text-sm text-night/75">{c.description}</p>}
              <div className="mt-4 text-sm">
                {c.is_member ? <span className="font-semibold text-green-700">You are a member</span>
                  : c.application_status && ['submitted', 'changes_requested'].includes(c.application_status) ? <Link to={c.id} className="font-semibold text-accent">See your application ({statusLabel(c.application_status)}) →</Link>
                  : c.accepting_applications ? <Link to={c.id} className="font-semibold text-accent">Apply to join →</Link>
                  : <span className="text-night/60">Not taking applications at the moment</span>}
              </div>
            </Card>
          ))}
        </div>
      )}
    </Shell>
  )
}

type JoinOptions = {
  choir: { id: string; name: string; description: string; accepting_applications: boolean; application_note: string; organisation_name: string }
  sections: { id: string; name: string }[]
  already_member: boolean
  open_application: Application | null
  privacy_notice: string
  defaults: { full_name: string; phone: string; email: string }
}

export function JoinChoirPage() {
  const { choirId = '' } = useParams()
  const qc = useQueryClient()
  const nav = useNavigate()
  const opts = useQuery({ queryKey: ['join', choirId], queryFn: () => rpc<JoinOptions>('join_options', { p_choir: choirId }) })
  const [f, setF] = useState<Record<string, string> | null>(null)
  const [consent, setConsent] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const o = opts.data
  const app = o?.open_application
  const editing = !app || app.status === 'changes_requested'
  const v = f ?? (app
    ? { full_name: app.full_name, phone: app.phone, gender: app.gender, date_of_birth: app.date_of_birth ?? '', preferred_section_id: app.preferred_section_id ?? '', experience: app.experience, message: app.message }
    : { full_name: o?.defaults.full_name ?? '', phone: o?.defaults.phone ?? '', gender: 'unspecified', date_of_birth: '', preferred_section_id: '', experience: '', message: '' })
  const set = (k: string, val: string) => setF({ ...v, [k]: val })
  const reload = () => { qc.invalidateQueries({ queryKey: ['join', choirId] }); qc.invalidateQueries({ queryKey: ['join-choirs'] }); setF(null) }

  return (
    <Shell groups={joinNav}>
      <Link to="/app/join" className="text-sm font-semibold text-night/60 hover:text-night">← All choirs</Link>
      {opts.isLoading ? <Loading /> : opts.error ? <ErrorNote error={opts.error} /> : o && (
        <>
          <PageHeader eyebrow={o.choir.organisation_name} title={`Join ${o.choir.name}`} subtitle={o.choir.description || undefined} />
          {o.already_member ? <Notice tone="success">You are already a member of this choir. <Link className="font-semibold underline" to="/app">Go to your workspaces</Link>.</Notice>
            : !app && !o.choir.accepting_applications ? <Notice>This choir is not taking applications at the moment.</Notice>
            : (
              <div className="grid gap-6 lg:grid-cols-[1fr_320px]">
                <Card title={app ? 'Your application' : 'Application'}>
                  {app && (
                    <div className="mb-4">
                      <Notice tone={app.status === 'changes_requested' ? 'warn' : 'info'}>
                        {app.status === 'submitted' ? `Sent on ${fmtDate(app.submitted_at)}. The choir's officers will review it.` : <>The choir asked for a change: <strong>"{app.review_note}"</strong>. Edit your application and send it again.</>}
                      </Notice>
                    </div>
                  )}
                  <form className="grid gap-4 sm:grid-cols-2" onSubmit={async (e) => {
                    e.preventDefault(); setBusy(true); setError(null)
                    try {
                      const p = { ...v, consent }
                      if (app) await rpc('application_resubmit', { p_id: app.id, p })
                      else await rpc('application_submit', { p_choir: choirId, p })
                      reload()
                    } catch (err) { setError(err) } finally { setBusy(false) }
                  }}>
                    <fieldset disabled={!editing} className="contents">
                      <TextInput label="Full name" required minLength={2} maxLength={120} value={v.full_name} onChange={(e) => set('full_name', e.target.value)} />
                      <TextInput label="Phone" required maxLength={40} value={v.phone} onChange={(e) => set('phone', e.target.value)} />
                      <Select label="Gender" value={v.gender} onChange={(e) => set('gender', e.target.value)} options={[{ value: 'unspecified', label: 'Prefer not to say' }, { value: 'female', label: 'Female' }, { value: 'male', label: 'Male' }]} />
                      <TextInput label="Date of birth (optional)" type="date" value={v.date_of_birth} onChange={(e) => set('date_of_birth', e.target.value)} />
                      <Select className="sm:col-span-2" label="Section you would like to sing in" value={v.preferred_section_id} onChange={(e) => set('preferred_section_id', e.target.value)} options={[{ value: '', label: 'Not sure yet' }, ...o.sections.map((s) => ({ value: s.id, label: s.name }))]} />
                      <TextArea className="sm:col-span-2" label="Singing experience (optional)" maxLength={2000} value={v.experience} onChange={(e) => set('experience', e.target.value)} />
                      <TextArea className="sm:col-span-2" label="Message to the choir (optional)" maxLength={2000} value={v.message} onChange={(e) => set('message', e.target.value)} />
                      {editing && <div className="sm:col-span-2"><Checkbox checked={consent} onChange={setConsent} label="I agree that the choir may keep these details to manage my membership." hint={o.privacy_notice} /></div>}
                    </fieldset>
                    <ErrorNote error={error} className="sm:col-span-2" />
                    <div className="flex flex-wrap gap-2 sm:col-span-2">
                      {editing && <Button type="submit" busy={busy}>{app ? 'Send again' : 'Send application'}</Button>}
                      {app && <Button variant="ghost" onClick={async () => { if (!confirm('Withdraw your application?')) return; try { await rpc('application_withdraw', { p_id: app.id }); reload(); nav('/app/join') } catch (err) { setError(err) } }}>Withdraw</Button>}
                    </div>
                  </form>
                </Card>
                {o.choir.application_note && <Card title="From the choir"><p className="whitespace-pre-line text-sm">{o.choir.application_note}</p></Card>}
              </div>
            )}
        </>
      )}
    </Shell>
  )
}

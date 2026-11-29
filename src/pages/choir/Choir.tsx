// A choir's workspace: dashboard, details and settings, sections, roles, audit.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { createContext, useContext, useState } from 'react'
import { Navigate, Outlet, useParams } from 'react-router-dom'
import { AccessPanel } from '../../components/AccessPanel'
import { AuditPanel } from '../../components/AuditPanel'
import { LibraryPage, SongPage } from '../../components/Library'
import { PatronsPanel } from '../../components/PatronsPanel'
import { Shell, type NavItem } from '../../components/Shell'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, Select, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc, useOptions } from '../../lib/api'
import { makeCan, useSession, type ChoirAccess } from '../../lib/session'
import { supabase } from '../../lib/supabase'

export type Choir = {
  id: string; organisation_id: string; name: string; slug: string; description: string; logo_url: string; timezone: string; currency: string; language: string
  member_no_prefix: string; member_no_digits: number; accepting_applications: boolean; public_listed: boolean; application_note: string; status: string; status_reason: string
}
export type Section = { id: string; choir_id: string; name: string; section_type: string; sort_order: number; active: boolean }

type ChoirCtx = { access: ChoirAccess; choir: Choir; sections: Section[]; can: (k: string, s?: string) => boolean }
const Ctx = createContext<ChoirCtx | null>(null)
export const useChoir = () => useContext(Ctx)!

export function useSections(choirId: string) {
  return useQuery({
    queryKey: ['sections', choirId],
    queryFn: () => rows<Section[]>(supabase.from('sections').select('*').eq('choir_id', choirId).order('sort_order').order('name')),
  })
}

export function ChoirLayout() {
  const { choirId = '' } = useParams()
  const { me } = useSession()
  const access = me?.choirs.find((c) => c.id === choirId)
  const choir = useQuery({
    queryKey: ['choir', choirId],
    enabled: !!access,
    queryFn: () => rows<Choir>(supabase.from('choirs').select('*').eq('id', choirId).single()),
  })
  const sections = useSections(choirId)
  if (!me) return null
  if (!access) return <Navigate to="/app" replace />

  const can = makeCan(access.perms, access.section_perms)
  const base = `/app/c/${choirId}`
  const anySection = (k: string) => can(k) || Object.values(access.section_perms).some((l) => l.includes(k))
  const items: NavItem[] = [{ to: base, label: 'Dashboard', end: true }]
  if (access.membership_id) items.push({ to: `${base}/me`, label: 'My membership' })
  if (anySection('members.view')) items.push({ to: `${base}/members`, label: 'Members' })
  if (can('members.approve')) items.push({ to: `${base}/applications`, label: 'Applications' })
  items.push({ to: `${base}/announcements`, label: 'Announcements' })
  items.push({ to: `${base}/calendar`, label: 'Calendar' })
  items.push({ to: `${base}/programmes`, label: 'Programmes' })
  if (access.membership_id || anySection('attendance.view') || anySection('attendance.mark') || can('attendance.approve_absence')) items.push({ to: `${base}/attendance`, label: 'Attendance' })
  items.push({ to: `${base}/meetings`, label: 'Meetings' })
  items.push({ to: `${base}/documents`, label: 'Documents' })
  items.push({ to: `${base}/leadership`, label: 'Leadership' })
  items.push({ to: `${base}/library`, label: 'Music library' })
  if (can('patrons.view')) items.push({ to: `${base}/patrons`, label: 'Patrons' })
  if (access.membership_id || ['finance.view', 'finance.record', 'finance.approve', 'finance.manage_budgets', 'patrons.view_support_records'].some((k) => can(k))) items.push({ to: `${base}/finance`, label: 'Finance' })
  if (['welfare.view_assigned', 'welfare.create', 'welfare.manage', 'welfare.approve_support'].some((k) => can(k))) items.push({ to: `${base}/welfare`, label: 'Welfare' })
  if (can('assets.view') || can('assets.manage')) items.push({ to: `${base}/assets`, label: 'Assets' })
  items.push({ to: `${base}/training`, label: 'Training' })
  const admin: NavItem[] = []
  if (anySection('members.view') || can('sections.manage')) admin.push({ to: `${base}/sections`, label: 'Sections' })
  if (can('roles.view')) admin.push({ to: `${base}/access`, label: 'Roles and access' })
  if (can('audit.view')) admin.push({ to: `${base}/audit`, label: 'Audit log' })
  if (can('choirs.manage')) admin.push({ to: `${base}/settings`, label: 'Choir settings' })
  const others = me.choirs.length + me.organisations.length + (me.is_super_admin ? 1 : 0) > 1

  return (
    <Shell
      context={{ eyebrow: access.organisation_name, title: access.name }}
      groups={[{ title: 'Choir', items }, ...(admin.length ? [{ title: 'Administration', items: admin }] : []), ...(others ? [{ items: [{ to: '/app', label: 'All my workspaces', end: true }] }] : [])]}
    >
      {choir.isLoading || sections.isLoading ? (
        <Loading />
      ) : choir.error ? (
        <ErrorNote error={choir.error} />
      ) : (
        <Ctx.Provider value={{ access, choir: choir.data!, sections: sections.data ?? [], can }}>
          {choir.data!.status !== 'active' && (
            <div className="mb-6">
              <Notice tone="warn">
                This choir is <strong>{choir.data!.status}</strong>
                {choir.data!.status_reason ? `: ${choir.data!.status_reason}` : ''}. Only organisation administrators can work in it until it is reactivated.
              </Notice>
            </div>
          )}
          <Outlet />
        </Ctx.Provider>
      )}
    </Shell>
  )
}

export function ChoirDashboard() {
  const { access, choir, sections } = useChoir()
  const active = sections.filter((s) => s.active)
  return (
    <>
      <PageHeader eyebrow="Dashboard" title={choir.name} subtitle={choir.description || undefined} />
      <div className="grid gap-6 md:grid-cols-3">
        <Card title="Your roles here">
          {access.roles.length || access.membership_id ? (
            <ul className="space-y-1 text-sm">
              {[...(access.membership_id ? ['Member'] : []), ...access.roles].map((r) => (
                <li key={r}>{r}</li>
              ))}
            </ul>
          ) : (
            <p className="text-sm text-night/65">No role</p>
          )}
        </Card>
        <Card title="Sections">
          <p className="font-display text-4xl font-bold">{active.length}</p>
          <p className="mt-1 text-sm text-night/65">{active.map((s) => s.name).join(', ') || 'None yet'}</p>
        </Card>
        <Card title="Choir">
          <dl className="space-y-1 text-sm">
            <div className="flex justify-between gap-2">
              <dt className="text-night/60">Organisation</dt>
              <dd className="text-right">{access.organisation_name}</dd>
            </div>
            <div className="flex justify-between gap-2">
              <dt className="text-night/60">Timezone</dt>
              <dd>{choir.timezone}</dd>
            </div>
            <div className="flex justify-between gap-2">
              <dt className="text-night/60">Currency</dt>
              <dd>{choir.currency}</dd>
            </div>
            <div className="flex justify-between gap-2">
              <dt className="text-night/60">Applications</dt>
              <dd>{choir.accepting_applications ? 'Open' : 'Closed'}</dd>
            </div>
          </dl>
        </Card>
      </div>
      <div className="mt-6">
        <Notice>Music, events, attendance and the other parts of CHOIR360 will appear here as each phase is added.</Notice>
      </div>
    </>
  )
}

export function ChoirSettings() {
  const { choir, can } = useChoir()
  const qc = useQueryClient()
  const { refresh } = useSession()
  const timezones = useOptions('timezone')
  const currencies = useOptions('default_currency')
  const [f, setF] = useState<Choir>(choir)
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  if (!can('choirs.manage')) return <EmptyState title="No access">You need permission to manage this choir's settings.</EmptyState>
  const set = <K extends keyof Choir>(k: K, v: Choir[K]) => {
    setSaved(false)
    setF((x) => ({ ...x, [k]: v }))
  }
  const opts = (list: string[], current: string) => [...new Set([current, ...list])].map((v) => ({ value: v, label: v }))

  return (
    <>
      <PageHeader eyebrow="Settings" title="Choir settings" />
      <form
        onSubmit={async (e) => {
          e.preventDefault()
          setBusy(true)
          setError(null)
          try {
            await rpc('choir_update', {
              p_choir: choir.id,
              p: {
                name: f.name, slug: f.slug, description: f.description, timezone: f.timezone, currency: f.currency, language: f.language,
                member_no_prefix: f.member_no_prefix, member_no_digits: Number(f.member_no_digits),
                accepting_applications: f.accepting_applications, public_listed: f.public_listed, application_note: f.application_note,
              },
            })
            await qc.invalidateQueries({ queryKey: ['choir', choir.id] })
            await refresh()
            setSaved(true)
          } catch (err) {
            setError(err)
          } finally {
            setBusy(false)
          }
        }}
        className="grid gap-6"
      >
        <Card title="Details">
          <div className="grid gap-4 sm:grid-cols-2">
            <TextInput label="Name" required minLength={2} maxLength={150} value={f.name} onChange={(e) => set('name', e.target.value)} />
            <TextInput label="Short name (web address)" required pattern="[a-z0-9]+(-[a-z0-9]+)*" maxLength={60} value={f.slug} onChange={(e) => set('slug', e.target.value.toLowerCase())} hint="Lowercase letters, numbers and hyphens." />
            <TextArea className="sm:col-span-2" label="Description" maxLength={2000} value={f.description} onChange={(e) => set('description', e.target.value)} />
            <Select label="Timezone" value={f.timezone} onChange={(e) => set('timezone', e.target.value)} options={opts(timezones, f.timezone)} />
            <Select label="Currency" value={f.currency} onChange={(e) => set('currency', e.target.value)} options={opts(currencies, f.currency)} />
          </div>
        </Card>
        <Card title="Membership">
          <div className="grid gap-4 sm:grid-cols-2">
            <TextInput label="Member number prefix" maxLength={12} value={f.member_no_prefix} onChange={(e) => set('member_no_prefix', e.target.value)} hint={`Example: ${f.member_no_prefix}${'1'.padStart(Number(f.member_no_digits) || 4, '0')}`} />
            <TextInput label="Digits in member numbers" type="number" min={3} max={8} value={f.member_no_digits} onChange={(e) => set('member_no_digits', Number(e.target.value))} />
            <div className="flex flex-col gap-3 sm:col-span-2">
              <Checkbox label="Accept applications to join online" checked={f.accepting_applications} onChange={(v) => set('accepting_applications', v)} />
              <Checkbox label="List this choir publicly" hint="People looking for a choir to join can find it." checked={f.public_listed} onChange={(v) => set('public_listed', v)} />
            </div>
            <TextArea className="sm:col-span-2" label="Note for applicants" maxLength={2000} value={f.application_note} onChange={(e) => set('application_note', e.target.value)} hint="Shown on the application form, e.g. rehearsal times." />
          </div>
        </Card>
        <ErrorNote error={error} />
        {saved && <Notice tone="success">Settings saved.</Notice>}
        <div>
          <Button type="submit" busy={busy}>
            Save settings
          </Button>
        </div>
      </form>
    </>
  )
}

export function ChoirSections() {
  const { choir, sections, can } = useChoir()
  const qc = useQueryClient()
  const [editing, setEditing] = useState<Section | 'new' | null>(null)
  const [error, setError] = useState<unknown>(null)
  const manage = can('sections.manage')
  const reload = () => qc.invalidateQueries({ queryKey: ['sections', choir.id] })

  return (
    <>
      <PageHeader eyebrow="Choir" title="Sections" subtitle="Voice parts and other groups within the choir. Section leaders can be limited to one section." actions={manage && <Button onClick={() => setEditing('new')}>Add section</Button>} />
      <ErrorNote error={error} className="mb-4" />
      <Card>
        {!sections.length ? (
          <EmptyState title="No sections yet" />
        ) : (
          <Table head={['Section', 'Order', 'Type', 'Status', '']}>
            {sections.map((s) => (
              <tr key={s.id}>
                <Td className="font-medium">{s.name}</Td>
                <Td className="text-night/50">{s.sort_order}</Td>
                <Td>{s.section_type === 'voice' ? 'Voice part' : s.section_type === 'instrument' ? 'Instrumental' : 'Other'}</Td>
                <Td>{s.active ? <Badge tone="active">Active</Badge> : <Badge tone="inactive">Inactive</Badge>}</Td>
                <Td className="whitespace-nowrap text-right">
                  {manage && (
                    <>
                      <Button size="sm" variant="secondary" onClick={() => setEditing(s)}>
                        Edit
                      </Button>{' '}
                      <Button
                        size="sm"
                        variant="ghost"
                        onClick={async () => {
                          if (!confirm(`Delete the section "${s.name}"? This cannot be undone.`)) return
                          setError(null)
                          try {
                            await rpc('section_delete', { p_choir: choir.id, p_id: s.id })
                            reload()
                          } catch (err) {
                            setError(err)
                          }
                        }}
                      >
                        Delete
                      </Button>
                    </>
                  )}
                </Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing === 'new' ? 'Add section' : 'Edit section'}>
        {editing && (
          <SectionForm
            key={editing === 'new' ? 'new' : editing.id}
            choirId={choir.id}
            section={editing === 'new' ? null : editing}
            onDone={() => {
              setEditing(null)
              reload()
            }}
          />
        )}
      </Modal>
    </>
  )
}

function SectionForm({ choirId, section, onDone }: { choirId: string; section: Section | null; onDone: () => void }) {
  const [name, setName] = useState(section?.name ?? '')
  const [type, setType] = useState(section?.section_type ?? 'voice')
  const [order, setOrder] = useState(section ? String(section.sort_order) : '')
  const [active, setActive] = useState(section?.active ?? true)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={async (e) => {
        e.preventDefault()
        setBusy(true)
        setError(null)
        try {
          await rpc('section_save', { p_choir: choirId, p_id: section?.id ?? null, p: { name: name.trim(), section_type: type, active, ...(order ? { sort_order: Number(order) } : {}) } })
          onDone()
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      <TextInput label="Name" required maxLength={60} value={name} onChange={(e) => setName(e.target.value)} />
      <Select label="Type" value={type} onChange={(e) => setType(e.target.value)} options={[{ value: 'voice', label: 'Voice part' }, { value: 'instrument', label: 'Instrumental' }, { value: 'other', label: 'Other' }]} />
      <TextInput label="Display order" type="number" value={order} onChange={(e) => setOrder(e.target.value)} hint="Lower numbers come first. Leave empty to add at the end." />
      <Checkbox label="Active" hint="Inactive sections are kept for history but not offered for new members." checked={active} onChange={setActive} />
      <ErrorNote error={error} />
      <div className="flex justify-end">
        <Button type="submit" busy={busy}>
          Save
        </Button>
      </div>
    </form>
  )
}

export function ChoirAccess() {
  const { access, choir, sections } = useChoir()
  return (
    <>
      <PageHeader eyebrow="Choir" title="Roles and access" subtitle="Officers hold roles; ordinary members need none. You can only give roles whose permissions you hold yourself." />
      <AccessPanel level="choir" scopeId={choir.id} perms={access.perms} sections={sections} />
    </>
  )
}

export function ChoirAudit() {
  const { choir, can } = useChoir()
  if (!can('audit.view')) return <EmptyState title="No access" />
  return (
    <>
      <PageHeader eyebrow="Choir" title="Audit log" subtitle="Every change in this choir: who, what and when. Entries cannot be edited or deleted from the app." />
      <AuditPanel choirId={choir.id} />
    </>
  )
}


export function ChoirPatrons() {
  const { access, choir, can } = useChoir()
  if (!can('patrons.view')) return <EmptyState title="No access" />
  return (
    <>
      <PageHeader eyebrow="Choir" title="Patrons" subtitle="Supporters of the choir. Phone numbers, consent and exports each need their own permission." />
      <PatronsPanel level="choir" scopeId={choir.id} perms={access.perms} />
    </>
  )
}

export function ChoirLibrary() {
  const { choir } = useChoir()
  return <LibraryPage choirId={choir.id} base={`/app/c/${choir.id}/library`} />
}

export function ChoirSong() {
  const { choir } = useChoir()
  return <SongPage choirId={choir.id} base={`/app/c/${choir.id}/library`} />
}

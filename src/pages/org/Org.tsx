// An organisation's workspace: its details, its choirs, organisation roles and audit.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { createContext, useContext, useState } from 'react'
import { Link, Navigate, Outlet, useParams } from 'react-router-dom'
import { AccessPanel } from '../../components/AccessPanel'
import { AuditPanel } from '../../components/AuditPanel'
import { PatronsPanel } from '../../components/PatronsPanel'
import { Shell, type NavItem } from '../../components/Shell'
import { Button, Card, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc, useOptions } from '../../lib/api'
import { fmtDate } from '../../lib/format'
import { useSession, type OrgAccess } from '../../lib/session'
import { supabase } from '../../lib/supabase'
import { ReportRunner, type ReportOut } from '../choir/Reports'

export type Organisation = {
  id: string; name: string; slug: string; description: string; logo_url: string; timezone: string; default_currency: string
  contact_email: string; contact_phone: string; address: string; status: string; status_reason: string; created_at: string
}
type OrgCtx = { access: OrgAccess; org: Organisation; can: (k: string) => boolean }
const Ctx = createContext<OrgCtx | null>(null)
const useOrg = () => useContext(Ctx)!

export function OrgLayout() {
  const { orgId = '' } = useParams()
  const { me } = useSession()
  const access = me?.organisations.find((o) => o.id === orgId)
  const org = useQuery({ queryKey: ['org', orgId], enabled: !!access, queryFn: () => rows<Organisation>(supabase.from('organisations').select('*').eq('id', orgId).single()) })
  if (!me) return null
  if (!access) return <Navigate to="/app" replace />
  const can = (k: string) => access.perms.includes(k)
  const base = `/app/o/${orgId}`
  const items: NavItem[] = [
    { to: base, label: 'Overview', end: true },
    { to: `${base}/choirs`, label: 'Choirs' },
  ]
  if (can('patrons.view')) items.push({ to: `${base}/patrons`, label: 'Patrons' })
  if (can('roles.view')) items.push({ to: `${base}/access`, label: 'Roles and access' })
  if (can('audit.view')) items.push({ to: `${base}/audit`, label: 'Audit log' })
  if (can('dashboard.view')) items.push({ to: `${base}/reports`, label: 'Reports' })

  return (
    <Shell context={{ eyebrow: 'Organisation', title: access.name }} groups={[{ title: 'Organisation', items }, { items: [{ to: '/app', label: 'All my workspaces', end: true }] }]}>
      {org.isLoading ? <Loading /> : org.error ? <ErrorNote error={org.error} /> : <Ctx.Provider value={{ access, org: org.data!, can }}><Outlet /></Ctx.Provider>}
    </Shell>
  )
}

export function OrgOverview() {
  const { org, can } = useOrg()
  const qc = useQueryClient()
  const { refresh } = useSession()
  const timezones = useOptions('timezone')
  const currencies = useOptions('default_currency')
  const [f, setF] = useState(org)
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const editable = can('organisation.edit')
  const set = <K extends keyof Organisation>(k: K, v: Organisation[K]) => {
    setSaved(false)
    setF((x) => ({ ...x, [k]: v }))
  }
  const opts = (list: string[], cur: string) => [...new Set([cur, ...list])].map((v) => ({ value: v, label: v }))

  return (
    <>
      <PageHeader eyebrow="Organisation" title={org.name} />
      {org.status !== 'active' && (
        <div className="mb-6">
          <Notice tone="warn">This organisation is {org.status}{org.status_reason ? `: ${org.status_reason}` : ''}.</Notice>
        </div>
      )}
      <form
        className="grid gap-6"
        onSubmit={async (e) => {
          e.preventDefault()
          setBusy(true)
          setError(null)
          try {
            await rpc('org_update', {
              p_org: org.id,
              p: { name: f.name, description: f.description, timezone: f.timezone, default_currency: f.default_currency, contact_email: f.contact_email, contact_phone: f.contact_phone, address: f.address },
            })
            await qc.invalidateQueries({ queryKey: ['org', org.id] })
            await refresh()
            setSaved(true)
          } catch (err) {
            setError(err)
          } finally {
            setBusy(false)
          }
        }}
      >
        <Card title="Details">
          <fieldset disabled={!editable} className="grid gap-4 sm:grid-cols-2">
            <TextInput label="Name" required minLength={2} maxLength={150} value={f.name} onChange={(e) => set('name', e.target.value)} />
            <TextInput label="Short name" value={f.slug} disabled hint="Only a platform administrator can change this." />
            <TextArea className="sm:col-span-2" label="Description" maxLength={2000} value={f.description} onChange={(e) => set('description', e.target.value)} />
            <Select label="Default timezone" value={f.timezone} onChange={(e) => set('timezone', e.target.value)} options={opts(timezones, f.timezone)} hint="New choirs start with this." />
            <Select label="Default currency" value={f.default_currency} onChange={(e) => set('default_currency', e.target.value)} options={opts(currencies, f.default_currency)} />
            <TextInput label="Contact email" type="email" maxLength={150} value={f.contact_email} onChange={(e) => set('contact_email', e.target.value)} />
            <TextInput label="Contact phone" maxLength={40} value={f.contact_phone} onChange={(e) => set('contact_phone', e.target.value)} />
            <TextArea className="sm:col-span-2" label="Address" maxLength={500} rows={2} value={f.address} onChange={(e) => set('address', e.target.value)} />
          </fieldset>
        </Card>
        <ErrorNote error={error} />
        {saved && <Notice tone="success">Saved.</Notice>}
        {editable && (
          <div>
            <Button type="submit" busy={busy}>
              Save details
            </Button>
          </div>
        )}
      </form>
    </>
  )
}

type ChoirRow = { id: string; name: string; slug: string; status: string; status_reason: string; created_at: string }

export function OrgChoirs() {
  const { org, can } = useOrg()
  const qc = useQueryClient()
  const { refresh, me } = useSession()
  const [creating, setCreating] = useState(false)
  const [changing, setChanging] = useState<{ choir: ChoirRow; status: string } | null>(null)
  const choirs = useQuery({ queryKey: ['org-choirs', org.id], queryFn: () => rows<ChoirRow[]>(supabase.from('choirs').select('id, name, slug, status, status_reason, created_at').eq('organisation_id', org.id).order('name')) })
  const admin = can('choirs.administer')
  const reload = () => {
    qc.invalidateQueries({ queryKey: ['org-choirs', org.id] })
    refresh()
  }

  return (
    <>
      <PageHeader eyebrow="Organisation" title="Choirs" subtitle="Each choir is managed independently by its own officers." actions={admin && <Button onClick={() => setCreating(true)}>New choir</Button>} />
      <Card>
        <ErrorNote error={choirs.error} />
        {choirs.isLoading ? (
          <Loading />
        ) : !choirs.data?.length ? (
          <EmptyState title="No choirs yet" />
        ) : (
          <Table head={['Choir', 'Status', 'Created', '']}>
            {choirs.data.map((c) => (
              <tr key={c.id}>
                <Td>
                  {me?.choirs.some((x) => x.id === c.id) ? (
                    <Link to={`/app/c/${c.id}`} className="font-semibold hover:text-accent">
                      {c.name}
                    </Link>
                  ) : (
                    <span className="font-semibold">{c.name}</span>
                  )}
                  <span className="block text-xs text-night/55">{c.slug}</span>
                </Td>
                <Td>
                  <StatusBadge status={c.status} />
                  {c.status_reason && <span className="block text-xs text-night/60">{c.status_reason}</span>}
                </Td>
                <Td className="text-night/70">{fmtDate(c.created_at)}</Td>
                <Td className="whitespace-nowrap text-right">
                  {admin &&
                    (c.status === 'active' ? (
                      <>
                        <Button size="sm" variant="secondary" onClick={() => setChanging({ choir: c, status: 'suspended' })}>
                          Suspend
                        </Button>{' '}
                        <Button size="sm" variant="ghost" onClick={() => setChanging({ choir: c, status: 'archived' })}>
                          Archive
                        </Button>
                      </>
                    ) : (
                      <Button size="sm" variant="secondary" onClick={() => setChanging({ choir: c, status: 'active' })}>
                        Reactivate
                      </Button>
                    ))}
                </Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={creating} onClose={() => setCreating(false)} title="New choir">
        <NewChoir key={String(creating)} orgId={org.id} onDone={() => { setCreating(false); reload() }} />
      </Modal>
      <ReasonModal
        open={!!changing}
        onClose={() => setChanging(null)}
        title={changing ? `${changing.status === 'active' ? 'Reactivate' : changing.status === 'suspended' ? 'Suspend' : 'Archive'} ${changing.choir.name}` : ''}
        body={changing?.status === 'active' ? 'Its officers and members get their access back at once.' : 'Its officers and members lose access at once. Organisation administrators keep access. Nothing is deleted.'}
        confirmLabel={changing?.status === 'active' ? 'Reactivate' : 'Confirm'}
        danger={changing?.status !== 'active'}
        requireReason={changing?.status !== 'active'}
        onConfirm={async (reason) => {
          await rpc('choir_set_status', { p_choir: changing!.choir.id, p_status: changing!.status, p_reason: reason })
          reload()
        }}
      />
    </>
  )
}

function NewChoir({ orgId, onDone }: { orgId: string; onDone: () => void }) {
  const [name, setName] = useState('')
  const [prefix, setPrefix] = useState('')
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
          await rpc('choir_create', { p_org: orgId, p: { name: name.trim(), member_no_prefix: prefix.trim() } })
          onDone()
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      <TextInput label="Choir name" required minLength={2} maxLength={150} value={name} onChange={(e) => setName(e.target.value)} />
      <TextInput label="Member number prefix (optional)" maxLength={12} value={prefix} onChange={(e) => setPrefix(e.target.value)} placeholder="e.g. SC-" />
      <p className="text-sm text-night/65">The choir starts with Soprano, Alto, Tenor and Bass sections. Next, give someone the Choir Administrator role in it.</p>
      <ErrorNote error={error} />
      <div className="flex justify-end">
        <Button type="submit" busy={busy}>
          Create choir
        </Button>
      </div>
    </form>
  )
}

export function OrgAccess() {
  const { org, access } = useOrg()
  return (
    <>
      <PageHeader eyebrow="Organisation" title="Roles and access" subtitle="Organisation roles reach every choir in the organisation." />
      <AccessPanel level="organisation" scopeId={org.id} perms={access.perms} />
    </>
  )
}

export function OrgAudit() {
  const { org } = useOrg()
  return (
    <>
      <PageHeader eyebrow="Organisation" title="Audit log" subtitle="Changes to the organisation and its choirs." />
      <AuditPanel orgId={org.id} />
    </>
  )
}

export function OrgPatrons() {
  const { org, access } = useOrg()
  const choirs = useQuery({ queryKey: ['org-choirs', org.id], queryFn: () => rows<ChoirRow[]>(supabase.from('choirs').select('id, name, slug, status, status_reason, created_at').eq('organisation_id', org.id).order('name')) })
  if (!access.perms.includes('patrons.view')) return <EmptyState title="No access" />
  return (
    <>
      <PageHeader eyebrow="Organisation" title="Patrons" subtitle="Every patron in the organisation, one record each however many choirs they support." />
      <PatronsPanel level="organisation" scopeId={org.id} perms={access.perms} choirs={(choirs.data ?? []).map((c) => ({ id: c.id, name: c.name }))} />
    </>
  )
}

export function OrgReports() {
  const { org, can } = useOrg()
  return (
    <>
      <PageHeader eyebrow="Organisation" title="Reports" subtitle="Each choir at a glance. Every export is recorded." />
      <ReportRunner title="Choirs overview" canExport={can('reports.export')} filename={`${org.slug}-choirs`}
        run={(p) => rpc<ReportOut>('org_report_run', { p_org: org.id, p })} exportFn={(p) => rpc<ReportOut & { denied?: boolean }>('org_report_export', { p_org: org.id, p })} />
    </>
  )
}

// Platform administration: organisations, user accounts, platform roles, settings, audit.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { Link, Navigate, Outlet } from 'react-router-dom'
import { AccessPanel } from '../../components/AccessPanel'
import { AuditPanel } from '../../components/AuditPanel'
import { LibraryPage, SongPage } from '../../components/Library'
import { Shell, type NavItem } from '../../components/Shell'
import { Button, Card, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc, useOptions, type Setting } from '../../lib/api'
import { fmtDate, fmtDateTime } from '../../lib/format'
import { useSession } from '../../lib/session'
import { supabase } from '../../lib/supabase'
import type { Organisation } from '../org/Org'

const usePlatform = () => {
  const { me } = useSession()
  const perms = me?.platform_perms ?? []
  return { perms, can: (k: string) => perms.includes(k), isSuper: !!me?.is_super_admin }
}

export function AdminLayout() {
  const { me } = useSession()
  const { can, isSuper } = usePlatform()
  if (!me) return null
  if (!isSuper && !me.platform_perms.length) return <Navigate to="/app" replace />
  const items: NavItem[] = [{ to: '/app/admin', label: 'Organisations', end: true }]
  if (can('users.view')) items.push({ to: '/app/admin/users', label: 'User accounts' })
  if (me.platform_perms.some((k) => k.startsWith('songs.'))) items.push({ to: '/app/admin/library', label: 'Song catalogue' })
  if (isSuper) items.push({ to: '/app/admin/access', label: 'Platform roles' })
  if (can('platform.settings')) items.push({ to: '/app/admin/settings', label: 'Settings' })
  if (isSuper) items.push({ to: '/app/admin/audit', label: 'Audit log' })
  if (isSuper) items.push({ to: '/app/admin/system', label: 'System and backups' })
  return (
    <Shell context={{ eyebrow: 'Platform', title: 'Administration' }} groups={[{ title: 'Platform', items }, { items: [{ to: '/app', label: 'All my workspaces', end: true }] }]}>
      <Outlet />
    </Shell>
  )
}

type OrgRow = Organisation & { choirs: { count: number }[] }

export function AdminOrganisations() {
  const { can } = usePlatform()
  const { me, refresh } = useSession()
  const qc = useQueryClient()
  const [creating, setCreating] = useState(false)
  const [changing, setChanging] = useState<{ org: OrgRow; status: string } | null>(null)
  const orgs = useQuery({ queryKey: ['admin-orgs'], queryFn: () => rows<OrgRow[]>(supabase.from('organisations').select('*, choirs(count)').order('name')) })
  const manage = can('organisations.manage')
  const reload = () => {
    qc.invalidateQueries({ queryKey: ['admin-orgs'] })
    refresh()
  }

  return (
    <>
      <PageHeader eyebrow="Platform" title="Organisations" subtitle="Parishes, institutions and other bodies that own choirs." actions={manage && <Button onClick={() => setCreating(true)}>New organisation</Button>} />
      <Card>
        <ErrorNote error={orgs.error} />
        {orgs.isLoading ? (
          <Loading />
        ) : !orgs.data?.length ? (
          <EmptyState title="No organisations yet" />
        ) : (
          <Table head={['Organisation', 'Choirs', 'Status', 'Created', '']}>
            {orgs.data.map((o) => (
              <tr key={o.id}>
                <Td>
                  {me?.organisations.some((x) => x.id === o.id) ? (
                    <Link to={`/app/o/${o.id}`} className="font-semibold hover:text-accent">
                      {o.name}
                    </Link>
                  ) : (
                    <span className="font-semibold">{o.name}</span>
                  )}
                  <span className="block text-xs text-night/55">{o.slug}</span>
                </Td>
                <Td>{o.choirs?.[0]?.count ?? 0}</Td>
                <Td>
                  <StatusBadge status={o.status} />
                  {o.status_reason && <span className="block text-xs text-night/60">{o.status_reason}</span>}
                </Td>
                <Td className="text-night/70">{fmtDate(o.created_at)}</Td>
                <Td className="whitespace-nowrap text-right">
                  {manage &&
                    (o.status === 'active' ? (
                      <>
                        <Button size="sm" variant="secondary" onClick={() => setChanging({ org: o, status: 'suspended' })}>
                          Suspend
                        </Button>{' '}
                        <Button size="sm" variant="ghost" onClick={() => setChanging({ org: o, status: 'archived' })}>
                          Archive
                        </Button>
                      </>
                    ) : (
                      <Button size="sm" variant="secondary" onClick={() => setChanging({ org: o, status: 'active' })}>
                        Reactivate
                      </Button>
                    ))}
                </Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={creating} onClose={() => setCreating(false)} title="New organisation">
        <NewOrganisation key={String(creating)} onDone={() => { setCreating(false); reload() }} />
      </Modal>
      <ReasonModal
        open={!!changing}
        onClose={() => setChanging(null)}
        title={changing ? `${changing.status === 'active' ? 'Reactivate' : changing.status === 'suspended' ? 'Suspend' : 'Archive'} ${changing.org.name}` : ''}
        body={changing?.status === 'active' ? 'Its administrators, officers and members get their access back at once.' : 'Everyone in this organisation and its choirs loses access at once. Nothing is deleted.'}
        confirmLabel={changing?.status === 'active' ? 'Reactivate' : 'Confirm'}
        danger={changing?.status !== 'active'}
        requireReason={changing?.status !== 'active'}
        onConfirm={async (reason) => {
          await rpc('org_set_status', { p_org: changing!.org.id, p_status: changing!.status, p_reason: reason })
          reload()
        }}
      />
    </>
  )
}

function NewOrganisation({ onDone }: { onDone: () => void }) {
  const timezones = useOptions('timezone')
  const currencies = useOptions('default_currency')
  const [f, setF] = useState({ name: '', slug: '', timezone: 'Africa/Accra', default_currency: 'GHS', contact_email: '', contact_phone: '', address: '' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: keyof typeof f, v: string) => setF((x) => ({ ...x, [k]: v }))
  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={async (e) => {
        e.preventDefault()
        setBusy(true)
        setError(null)
        try {
          await rpc('org_create', { p: f })
          onDone()
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      <TextInput label="Name" required minLength={2} maxLength={150} value={f.name} onChange={(e) => set('name', e.target.value)} />
      <TextInput label="Short name (optional)" pattern="[a-z0-9]+(-[a-z0-9]+)*" maxLength={60} value={f.slug} onChange={(e) => set('slug', e.target.value.toLowerCase())} hint="Made from the name if left empty." />
      <div className="grid gap-4 sm:grid-cols-2">
        <Select label="Timezone" value={f.timezone} onChange={(e) => set('timezone', e.target.value)} options={timezones.map((t) => ({ value: t, label: t }))} />
        <Select label="Currency" value={f.default_currency} onChange={(e) => set('default_currency', e.target.value)} options={currencies.map((t) => ({ value: t, label: t }))} />
        <TextInput label="Contact email" type="email" value={f.contact_email} onChange={(e) => set('contact_email', e.target.value)} />
        <TextInput label="Contact phone" value={f.contact_phone} onChange={(e) => set('contact_phone', e.target.value)} />
      </div>
      <TextArea label="Address" rows={2} value={f.address} onChange={(e) => set('address', e.target.value)} />
      <p className="text-sm text-night/65">Next, give someone the Organisation Administrator role in it (Platform roles cannot reach inside organisations, except the Super Administrator).</p>
      <ErrorNote error={error} />
      <div className="flex justify-end">
        <Button type="submit" busy={busy}>
          Create organisation
        </Button>
      </div>
    </form>
  )
}

type UserRow = { id: string; email: string; full_name: string; phone: string; status: string; suspended_reason: string; last_login_at: string | null; created_at: string }

export function AdminUsers() {
  const { can } = usePlatform()
  const { me } = useSession()
  const qc = useQueryClient()
  const [search, setSearch] = useState('')
  const [changing, setChanging] = useState<UserRow | null>(null)
  const users = useQuery({ queryKey: ['admin-users'], enabled: can('users.view'), queryFn: () => rows<UserRow[]>(supabase.from('profiles').select('*').order('created_at', { ascending: false }).limit(1000)) })
  const list = useMemo(() => {
    const q = search.trim().toLowerCase()
    return (users.data ?? []).filter((u) => !q || u.email.includes(q) || u.full_name.toLowerCase().includes(q))
  }, [users.data, search])
  if (!can('users.view')) return <EmptyState title="No access" />

  return (
    <>
      <PageHeader eyebrow="Platform" title="User accounts" subtitle="Everyone who has signed up. Access to choirs comes from roles and membership, not from the account itself." />
      <Card>
        <div className="mb-4 max-w-sm">
          <TextInput label="Search" placeholder="Name or email" value={search} onChange={(e) => setSearch(e.target.value)} />
        </div>
        <ErrorNote error={users.error} />
        {users.isLoading ? (
          <Loading />
        ) : (
          <Table head={['Person', 'Status', 'Signed up', 'Last seen', '']}>
            {list.map((u) => (
              <tr key={u.id}>
                <Td>
                  <span className="font-medium">{u.full_name || '(no name)'}</span>
                  <span className="block text-xs text-night/55">{u.email}</span>
                </Td>
                <Td>
                  <StatusBadge status={u.status} />
                  {u.suspended_reason && <span className="block text-xs text-night/60">{u.suspended_reason}</span>}
                </Td>
                <Td className="text-night/70">{fmtDate(u.created_at)}</Td>
                <Td className="text-night/70">{u.last_login_at ? fmtDateTime(u.last_login_at) : 'Never'}</Td>
                <Td className="text-right">
                  {can('users.suspend') && u.id !== me?.profile.id && (
                    <Button size="sm" variant={u.status === 'active' ? 'secondary' : 'primary'} onClick={() => setChanging(u)}>
                      {u.status === 'active' ? 'Suspend' : 'Reactivate'}
                    </Button>
                  )}
                </Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <ReasonModal
        open={!!changing}
        onClose={() => setChanging(null)}
        title={changing ? `${changing.status === 'active' ? 'Suspend' : 'Reactivate'} ${changing.full_name || changing.email}` : ''}
        body={changing?.status === 'active' ? 'They are locked out of every choir and organisation at once. Their records and roles are kept.' : 'They get back the access their roles and memberships give.'}
        confirmLabel={changing?.status === 'active' ? 'Suspend account' : 'Reactivate'}
        danger={changing?.status === 'active'}
        requireReason={changing?.status === 'active'}
        onConfirm={async (reason) => {
          await rpc('user_set_status', { p_user: changing!.id, p_status: changing!.status === 'active' ? 'suspended' : 'active', p_reason: reason })
          qc.invalidateQueries({ queryKey: ['admin-users'] })
        }}
      />
    </>
  )
}

export function AdminAccess() {
  const { perms } = usePlatform()
  return (
    <>
      <PageHeader eyebrow="Platform" title="Platform roles" subtitle="Platform roles work at platform level only. Only the Super Administrator reaches into organisations and choirs. Built-in choir and organisation roles are edited from any choir's or organisation's Roles page, by a Super Administrator." />
      <AccessPanel level="platform" scopeId={null} perms={perms} />
    </>
  )
}

export function AdminAudit() {
  return (
    <>
      <PageHeader eyebrow="Platform" title="Audit log" subtitle="Every recorded change across the platform." />
      <AuditPanel />
    </>
  )
}

export function AdminSettings() {
  const { can } = usePlatform()
  const settings = useQuery({ queryKey: ['settings'], queryFn: () => rows<Setting[]>(supabase.from('settings').select('*').order('sort')) })
  if (!can('platform.settings')) return <EmptyState title="No access" />
  const groups = new Map<string, Setting[]>()
  for (const s of settings.data ?? []) if (!s.key.startsWith('_')) groups.set(s.grp, [...(groups.get(s.grp) ?? []), s])
  return (
    <>
      <PageHeader eyebrow="Platform" title="Settings" subtitle="Each setting saves on its own." />
      <ErrorNote error={settings.error} />
      {settings.isLoading ? (
        <Loading />
      ) : (
        <div className="grid gap-6">
          {[...groups.entries()].map(([g, list]) => (
            <Card key={g} title={g}>
              <div className="grid gap-5">
                {list.map((s) => (
                  <SettingRow key={s.key} s={s} />
                ))}
              </div>
            </Card>
          ))}
        </div>
      )}
    </>
  )
}

function SettingRow({ s }: { s: Setting }) {
  const qc = useQueryClient()
  const [v, setV] = useState(s.value)
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const dirty = v !== s.value
  const hint = (
    <>
      {s.help} {s.is_public ? '(Shown publicly.)' : ''}
    </>
  )
  return (
    <form
      className="grid gap-2 sm:grid-cols-[1fr_auto] sm:items-end"
      onSubmit={async (e) => {
        e.preventDefault()
        setBusy(true)
        setError(null)
        try {
          await rpc('setting_update', { p_key: s.key, p_value: v })
          await qc.invalidateQueries({ queryKey: ['settings'] })
          setSaved(true)
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      {s.type === 'select' ? (
        <Select label={s.label} hint={hint} value={v} onChange={(e) => { setV(e.target.value); setSaved(false) }} options={s.options.map((o) => ({ value: o, label: o }))} />
      ) : s.type === 'textarea' ? (
        <TextArea label={s.label} hint={hint} value={v} rows={3} onChange={(e) => { setV(e.target.value); setSaved(false) }} />
      ) : (
        <TextInput label={s.label} hint={hint} type={s.type === 'email' ? 'email' : 'text'} value={v} required={s.required} onChange={(e) => { setV(e.target.value); setSaved(false) }} />
      )}
      <div className="flex items-center gap-2 sm:pb-6">
        <Button type="submit" size="sm" variant="secondary" disabled={!dirty} busy={busy}>
          Save
        </Button>
        {saved && !dirty && <span className="text-xs text-green-700">Saved</span>}
      </div>
      {error ? <ErrorNote error={error} className="sm:col-span-2" /> : null}
      {s.key === 'site_url' && !v && <div className="sm:col-span-2"><Notice tone="warn">Set this to the app's web address once it is on Netlify.</Notice></div>}
    </form>
  )
}

export const AdminLibrary = () => <LibraryPage choirId={null} base="/app/admin/library" />
export const AdminSong = () => <SongPage choirId={null} base="/app/admin/library" />

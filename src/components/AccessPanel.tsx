// Roles and who holds them, for one scope: the platform, an organisation, or a choir.
// The database enforces every rule; this screen only hides what the person cannot do.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { rows, rpc, type Level } from '../lib/api'
import { fmtDate } from '../lib/format'
import { useSession } from '../lib/session'
import { supabase } from '../lib/supabase'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, ReasonModal, Select, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from './ui'

type Role = { id: string; code: string; name: string; description: string; scope_level: Level; organisation_id: string | null; choir_id: string | null; is_system: boolean; status: string }
type Perm = { key: string; level: Level; module: string; label: string; description: string; sort: number; explicit_only: boolean }
type Assignment = {
  id: string; user_name: string; user_email: string; user_status: string; role_id: string; role_name: string; role_is_system: boolean
  section_id: string | null; section_name: string | null; valid_from: string | null; valid_until: string | null; reason: string; status: string
  assigned_at: string; assigned_by_name: string | null; revoked_at: string | null; revoked_reason: string
}
type Section = { id: string; name: string; active: boolean }

const LEVELS_FOR: Record<Level, Level[]> = { platform: ['platform', 'organisation', 'choir'], organisation: ['organisation', 'choir'], choir: ['choir'] }

export function AccessPanel({ level, scopeId, perms, sections = [] }: { level: Level; scopeId: string | null; perms: string[]; sections?: Section[] }) {
  const [tab, setTab] = useState<'people' | 'roles'>('people')
  const can = (k: string) => perms.includes(k)
  if (!can('roles.view')) return <EmptyState title="No access">You need permission to view roles here.</EmptyState>
  return (
    <>
      <Tabs value={tab} onChange={setTab} tabs={[{ value: 'people', label: 'People and their roles' }, { value: 'roles', label: 'Roles' }]} />
      {tab === 'people' ? <People level={level} scopeId={scopeId} perms={perms} sections={sections} /> : <Roles level={level} scopeId={scopeId} perms={perms} />}
    </>
  )
}

function useRoles(level: Level, scopeId: string | null) {
  return useQuery({
    queryKey: ['roles', level, scopeId],
    queryFn: async () => {
      let q = supabase.from('roles').select('*').eq('scope_level', level).order('is_system', { ascending: false }).order('name')
      if (level === 'choir') q = q.or(`is_system.eq.true,choir_id.eq.${scopeId}`)
      else if (level === 'organisation') q = q.or(`is_system.eq.true,organisation_id.eq.${scopeId}`)
      return rows<Role[]>(q)
    },
  })
}

function usePermissions() {
  return useQuery({ queryKey: ['permissions'], queryFn: () => rows<Perm[]>(supabase.from('permissions').select('*').order('sort')), staleTime: 10 * 60_000 })
}

// ---------------------------------------------------------------------------------------
function People({ level, scopeId, perms, sections }: { level: Level; scopeId: string | null; perms: string[]; sections: Section[] }) {
  const qc = useQueryClient()
  const { refresh } = useSession()
  const [showRevoked, setShowRevoked] = useState(false)
  const [giving, setGiving] = useState(false)
  const [revoking, setRevoking] = useState<Assignment | null>(null)
  const canAssign = perms.includes('permissions.assign')

  const list = useQuery({
    queryKey: ['assignments', level, scopeId, showRevoked],
    queryFn: () => rpc<Assignment[]>('assignments_list', { p_level: level, p_scope_id: scopeId, p_include_revoked: showRevoked }),
  })
  const reload = () => {
    qc.invalidateQueries({ queryKey: ['assignments', level, scopeId] })
    refresh()
  }

  return (
    <Card
      title="People with a role here"
      actions={
        <div className="flex flex-wrap items-center gap-4">
          <Checkbox label="Show ended roles" checked={showRevoked} onChange={setShowRevoked} />
          {canAssign && <Button onClick={() => setGiving(true)}>Give a role</Button>}
        </div>
      }
    >
      <ErrorNote error={list.error} />
      {list.isLoading ? (
        <Loading />
      ) : !list.data?.length ? (
        <EmptyState title="Nobody holds a role here yet">{canAssign ? 'Use "Give a role" to appoint officers.' : ''}</EmptyState>
      ) : (
        <Table head={['Person', 'Role', 'Period', 'Given by', '']}>
          {list.data.map((a) => (
            <tr key={a.id} className={a.status === 'revoked' ? 'opacity-60' : ''}>
              <Td>
                <span className="font-medium">{a.user_name || a.user_email}</span>
                <span className="block text-xs text-night/55">{a.user_email}</span>
                {a.user_status !== 'active' && <StatusBadge status={a.user_status} />}
              </Td>
              <Td>
                {a.role_name}
                {a.section_name && <span className="block text-xs text-night/60">Section: {a.section_name}</span>}
                {a.status === 'revoked' && (
                  <span className="block text-xs text-night/60">
                    Ended {fmtDate(a.revoked_at)}
                    {a.revoked_reason ? `: ${a.revoked_reason}` : ''}
                  </span>
                )}
              </Td>
              <Td className="text-night/70">
                {a.valid_from || a.valid_until ? `${fmtDate(a.valid_from) || 'Now'} to ${fmtDate(a.valid_until) || 'no end date'}` : 'No end date'}
                {a.valid_until && a.valid_until < new Date().toISOString().slice(0, 10) && a.status === 'active' && <Badge tone="archived">Expired</Badge>}
              </Td>
              <Td className="text-night/70">
                {a.assigned_by_name || '—'}
                <span className="block text-xs">{fmtDate(a.assigned_at)}</span>
              </Td>
              <Td className="text-right">
                {canAssign && a.status === 'active' && (
                  <Button size="sm" variant="secondary" onClick={() => setRevoking(a)}>
                    End role
                  </Button>
                )}
              </Td>
            </tr>
          ))}
        </Table>
      )}

      <Modal open={giving} onClose={() => setGiving(false)} title="Give a role">
        <GiveRole key={String(giving)} level={level} scopeId={scopeId} sections={sections} onDone={() => { setGiving(false); reload() }} onCancel={() => setGiving(false)} />
      </Modal>

      <ReasonModal
        open={!!revoking}
        onClose={() => setRevoking(null)}
        title="End this role"
        body={revoking && <>{revoking.user_name || revoking.user_email} will stop being <strong>{revoking.role_name}</strong> at once. The record stays in the history.</>}
        confirmLabel="End role"
        danger
        requireReason={false}
        onConfirm={async (reason) => {
          await rpc('role_revoke', { p_assignment: revoking!.id, p_reason: reason })
          reload()
        }}
      />
    </Card>
  )
}

function GiveRole({ level, scopeId, sections, onDone, onCancel }: { level: Level; scopeId: string | null; sections: Section[]; onDone: () => void; onCancel: () => void }) {
  const roles = useRoles(level, scopeId)
  const active = (roles.data ?? []).filter((r) => r.status === 'active')
  const [roleId, setRoleId] = useState('')
  const [email, setEmail] = useState('')
  const [section, setSection] = useState('')
  const [from, setFrom] = useState('')
  const [until, setUntil] = useState('')
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const role = active.find((r) => r.id === (roleId || active[0]?.id))

  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={async (e) => {
        e.preventDefault()
        setBusy(true)
        setError(null)
        try {
          await rpc('role_assign', {
            p_role: role?.id, p_level: level, p_scope_id: scopeId, p_email: email.trim(), p_section: section || null,
            p_valid_from: from || null, p_valid_until: until || null, p_reason: reason.trim(),
          })
          onDone()
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      <TextInput label="Person's email" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} hint="They must have signed up to CHOIR360 with this email first." />
      <Select label="Role" value={role?.id ?? ''} onChange={(e) => setRoleId(e.target.value)} options={active.map((r) => ({ value: r.id, label: r.is_system ? r.name : `${r.name} (custom)` }))} />
      {role?.description && <p className="-mt-2 text-xs text-night/60">{role.description}</p>}
      {level === 'choir' && (
        <Select
          label="Limit to one section"
          value={section}
          onChange={(e) => setSection(e.target.value)}
          options={[{ value: '', label: 'Whole choir' }, ...sections.filter((s) => s.active).map((s) => ({ value: s.id, label: s.name }))]}
          hint="A section-limited role works only for that section's members (for example a Section Leader)."
        />
      )}
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="From (optional)" type="date" value={from} onChange={(e) => setFrom(e.target.value)} />
        <TextInput label="Until (optional)" type="date" value={until} onChange={(e) => setUntil(e.target.value)} />
      </div>
      <TextInput label="Reason (optional)" value={reason} maxLength={500} onChange={(e) => setReason(e.target.value)} placeholder="e.g. Elected at the AGM" />
      <ErrorNote error={error} />
      <div className="flex justify-end gap-2">
        <Button variant="secondary" onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" busy={busy} disabled={!role}>
          Give role
        </Button>
      </div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------
function Roles({ level, scopeId, perms }: { level: Level; scopeId: string | null; perms: string[] }) {
  const { me } = useSession()
  const qc = useQueryClient()
  const roles = useRoles(level, scopeId)
  const [editing, setEditing] = useState<Role | 'new' | null>(null)
  const canManage = perms.includes('roles.manage')
  const isSuper = !!me?.is_super_admin

  const toggle = async (r: Role) => {
    if (r.status === 'active') {
      const msg = r.is_system
        ? `Switch off the built-in role "${r.name}" for EVERY choir and organisation? Everyone holding it loses its permissions at once.`
        : `Switch off "${r.name}"? Everyone holding it loses its permissions at once.`
      if (!confirm(msg)) return
    }
    await rpc('role_set_status', { p_id: r.id, p_status: r.status === 'active' ? 'inactive' : 'active' })
    qc.invalidateQueries({ queryKey: ['roles', level, scopeId] })
  }

  return (
    <Card title="Roles" actions={canManage && <Button onClick={() => setEditing('new')}>New custom role</Button>}>
      <p className="mb-4 text-sm text-night/65">
        Built-in roles are shared by every {level === 'platform' ? 'part of the platform' : level}. {level !== 'platform' && 'Custom roles belong to this ' + level + ' only.'} Ordinary members need no role.
      </p>
      <ErrorNote error={roles.error} />
      {roles.isLoading ? (
        <Loading />
      ) : (
        <Table head={['Role', 'Kind', 'Status', '']}>
          {(roles.data ?? []).map((r) => {
            const editable = r.is_system ? isSuper && r.code !== 'super_admin' : canManage
            return (
              <tr key={r.id}>
                <Td>
                  <span className="font-medium">{r.name}</span>
                  <span className="block max-w-md text-xs text-night/60">{r.description}</span>
                </Td>
                <Td>{r.is_system ? 'Built-in' : 'Custom'}</Td>
                <Td>
                  <StatusBadge status={r.status} />
                </Td>
                <Td className="whitespace-nowrap text-right">
                  <Button size="sm" variant="secondary" onClick={() => setEditing(r)}>
                    {editable ? 'View / edit' : 'View'}
                  </Button>{' '}
                  {editable && (
                    <Button size="sm" variant="ghost" onClick={() => toggle(r)}>
                      {r.status === 'active' ? 'Switch off' : 'Switch on'}
                    </Button>
                  )}
                </Td>
              </tr>
            )
          })}
        </Table>
      )}
      <Modal open={!!editing} onClose={() => setEditing(null)} title={editing === 'new' ? 'New custom role' : editing ? editing.name : ''} wide>
        {editing && (
          <RoleEditor
            key={editing === 'new' ? 'new' : editing.id}
            role={editing === 'new' ? null : editing}
            level={level}
            scopeId={scopeId}
            perms={perms}
            isSuper={isSuper}
            readOnly={editing !== 'new' && (editing.is_system ? !isSuper || editing.code === 'super_admin' : !canManage)}
            onDone={() => {
              setEditing(null)
              qc.invalidateQueries({ queryKey: ['roles', level, scopeId] })
              qc.invalidateQueries({ queryKey: ['role-perms'] })
            }}
          />
        )}
      </Modal>
    </Card>
  )
}

function RoleEditor({ role, level, scopeId, perms, isSuper, readOnly, onDone }: { role: Role | null; level: Level; scopeId: string | null; perms: string[]; isSuper: boolean; readOnly: boolean; onDone: () => void }) {
  const catalogue = usePermissions()
  const current = useQuery({
    queryKey: ['role-perms', role?.id],
    enabled: !!role,
    queryFn: () => rows<{ permission_key: string }[]>(supabase.from('role_permissions').select('permission_key').eq('role_id', role!.id)),
  })
  const [name, setName] = useState(role?.name ?? '')
  const [description, setDescription] = useState(role?.description ?? '')
  const [picked, setPicked] = useState<Set<string> | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)

  const original = useMemo(() => new Set((current.data ?? []).map((p) => p.permission_key)), [current.data])
  const selected = picked ?? original
  const isSuperRole = role?.code === 'super_admin'
  const allowed = LEVELS_FOR[role?.scope_level ?? level]
  const groups = useMemo(() => {
    const m = new Map<string, Perm[]>()
    for (const p of catalogue.data ?? []) if (allowed.includes(p.level)) m.set(p.module, [...(m.get(p.module) ?? []), p])
    return [...m.entries()]
  }, [catalogue.data, allowed])

  if (catalogue.isLoading || (role && current.isLoading)) return <Loading />

  const lockedFor = (p: Perm) => {
    if (readOnly) return true
    if (isSuper) return false
    if (p.explicit_only) return 'Only a Super Administrator can give this'
    if (!perms.includes(p.key)) return 'You do not hold this permission yourself'
    return false
  }

  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={async (e) => {
        e.preventDefault()
        setBusy(true)
        setError(null)
        try {
          // Built-in roles are edited from the platform level (Super Administrator only).
          await rpc('role_save', { p_level: role?.is_system ? 'platform' : (role?.scope_level ?? level), p_scope_id: role?.is_system ? null : scopeId, p_id: role?.id ?? null, p_name: name.trim(), p_description: description.trim(), p_permissions: [...selected] })
          onDone()
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      {role?.is_system && !readOnly && !isSuperRole && (
        <Notice tone="warn">This is a built-in role. Changes here apply to everyone who holds it, in every choir and organisation.</Notice>
      )}
      {isSuperRole ? (
        <p className="text-sm">The Platform Super Administrator always holds every permission.</p>
      ) : (
        <>
          <div className="grid gap-4 sm:grid-cols-2">
            <TextInput label="Name" required minLength={2} maxLength={80} value={name} disabled={readOnly} onChange={(e) => setName(e.target.value)} />
            <TextArea label="Description" maxLength={500} rows={2} value={description} disabled={readOnly} onChange={(e) => setDescription(e.target.value)} />
          </div>
          <p className="text-sm text-night/65">{selected.size} permissions selected.</p>
          <div className="max-h-[50vh] space-y-5 overflow-y-auto rounded-lg border border-night/10 bg-white p-4">
            {groups.map(([mod, list]) => (
              <fieldset key={mod}>
                <legend className="mb-2 text-xs font-semibold uppercase tracking-wide text-accent">{mod}</legend>
                <div className="grid gap-2 sm:grid-cols-2">
                  {list.map((p) => {
                    const locked = lockedFor(p)
                    return (
                      <Checkbox
                        key={p.key}
                        checked={selected.has(p.key)}
                        disabled={!!locked}
                        onChange={(v) => {
                          const next = new Set(selected)
                          if (v) next.add(p.key)
                          else next.delete(p.key)
                          setPicked(next)
                        }}
                        label={p.label}
                        hint={typeof locked === 'string' && !readOnly ? locked : p.description}
                      />
                    )
                  })}
                </div>
              </fieldset>
            ))}
          </div>
        </>
      )}
      <ErrorNote error={error} />
      <div className="flex justify-end gap-2">
        <Button variant="secondary" onClick={onDone}>
          {readOnly || isSuperRole ? 'Close' : 'Cancel'}
        </Button>
        {!readOnly && !isSuperRole && (
          <Button type="submit" busy={busy}>
            {role ? 'Save role' : 'Create role'}
          </Button>
        )}
      </div>
    </form>
  )
}

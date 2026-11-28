// /app: where can I go? Platform admin, organisations, choirs. One choir only: straight in.
import { useState } from 'react'
import { Link, Navigate } from 'react-router-dom'
import { Shell } from '../components/Shell'
import { Button, Card, EmptyState, ErrorNote, Notice, PageHeader, StatusBadge, TextInput } from '../components/ui'
import { rpc } from '../lib/api'
import { useSession } from '../lib/session'
import { supabase } from '../lib/supabase'

export function Home() {
  const { me } = useSession()
  if (!me) return null
  const platform = me.is_super_admin || me.platform_perms.length > 0
  if (!platform && !me.organisations.length && me.choirs.length === 1) return <Navigate to={`/app/c/${me.choirs[0].id}`} replace />

  return (
    <Shell groups={[{ items: [{ to: '/app', label: 'My workspaces', end: true }, { to: '/app/join', label: 'Join a choir' }, { to: '/app/account', label: 'My account' }] }]}>
      <PageHeader eyebrow="Welcome" title={me.profile.full_name ? `Hello, ${me.profile.full_name.split(' ')[0]}` : 'Hello'} subtitle="Choose where you want to work." />
      <div className="grid gap-6">
        {platform && (
          <Card title="Platform administration">
            <p className="mb-4 text-sm text-night/70">Organisations, user accounts, platform roles and settings.</p>
            <Link to="/app/admin" className="font-semibold text-accent">
              Open platform administration →
            </Link>
          </Card>
        )}
        {me.organisations.length > 0 && (
          <Card title="Organisations you administer">
            <ul className="divide-y divide-night/5">
              {me.organisations.map((o) => (
                <li key={o.id} className="flex flex-wrap items-center justify-between gap-2 py-3">
                  <Link to={`/app/o/${o.id}`} className="font-semibold hover:text-accent">
                    {o.name}
                  </Link>
                  {o.status !== 'active' && <StatusBadge status={o.status} />}
                </li>
              ))}
            </ul>
          </Card>
        )}
        {me.choirs.length > 0 ? (
          <Card title="Choirs">
            <ul className="grid gap-3 sm:grid-cols-2">
              {me.choirs.map((c) => (
                <li key={c.id}>
                  <Link to={`/app/c/${c.id}`} className="block rounded-lg border border-night/10 p-4 transition hover:border-accent/50 hover:shadow-sm">
                    <span className="font-display text-lg font-semibold">{c.name}</span>
                    <span className="block text-sm text-night/60">{c.organisation_name}</span>
                    <span className="mt-2 flex flex-wrap gap-1 text-xs text-night/60">{[...(c.membership_id ? ['Member'] : []), ...c.roles].join(', ')}</span>
                    {c.status !== 'active' && <StatusBadge status={c.status} />}
                  </Link>
                </li>
              ))}
            </ul>
          </Card>
        ) : (
          !platform &&
          !me.organisations.length && (
            <EmptyState title="Your account is ready">
              You do not have access to a choir yet. <Link to="/app/join" className="font-semibold text-accent">Find a choir and apply to join</Link>, or ask your choir's secretary to add you using your email, <strong>{me.profile.email}</strong>.
            </EmptyState>
          )
        )}
      </div>
    </Shell>
  )
}

export function Account() {
  const { me, refresh } = useSession()
  const [name, setName] = useState(me?.profile.full_name ?? '')
  const [phone, setPhone] = useState(me?.profile.phone ?? '')
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [pw, setPw] = useState('')
  const [pwBusy, setPwBusy] = useState(false)
  const [pwDone, setPwDone] = useState(false)
  const [pwError, setPwError] = useState<unknown>(null)

  return (
    <Shell groups={[{ items: [{ to: '/app', label: 'My workspaces', end: true }, { to: '/app/account', label: 'My account' }] }]}>
      <PageHeader title="My account" subtitle={me?.profile.email} />
      <div className="grid gap-6 lg:grid-cols-2">
        <Card title="Your details">
          <form
            className="flex flex-col gap-4"
            onSubmit={async (e) => {
              e.preventDefault()
              setBusy(true)
              setError(null)
              setSaved(false)
              try {
                await rpc('profile_update', { p_full_name: name, p_phone: phone })
                await refresh()
                setSaved(true)
              } catch (err) {
                setError(err)
              } finally {
                setBusy(false)
              }
            }}
          >
            <TextInput label="Full name" required minLength={2} maxLength={120} value={name} onChange={(e) => setName(e.target.value)} />
            <TextInput label="Phone" maxLength={40} value={phone} onChange={(e) => setPhone(e.target.value)} />
            <ErrorNote error={error} />
            {saved && <Notice tone="success">Saved.</Notice>}
            <div>
              <Button type="submit" busy={busy}>
                Save
              </Button>
            </div>
          </form>
        </Card>
        <Card title="Change password">
          <form
            className="flex flex-col gap-4"
            onSubmit={async (e) => {
              e.preventDefault()
              setPwBusy(true)
              setPwError(null)
              setPwDone(false)
              const { error } = await supabase.auth.updateUser({ password: pw })
              setPwBusy(false)
              if (error) setPwError(error.message)
              else {
                setPwDone(true)
                setPw('')
              }
            }}
          >
            <TextInput label="New password" type="password" required minLength={8} autoComplete="new-password" value={pw} onChange={(e) => setPw(e.target.value)} />
            <ErrorNote error={pwError} />
            {pwDone && <Notice tone="success">Password changed.</Notice>}
            <div>
              <Button type="submit" busy={pwBusy}>
                Change password
              </Button>
            </div>
          </form>
        </Card>
      </div>
    </Shell>
  )
}

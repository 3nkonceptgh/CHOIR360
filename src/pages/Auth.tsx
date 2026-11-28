// Sign in, sign up, forgotten password and password reset (Supabase Auth, email + password).
import { useEffect, useState, type ReactNode } from 'react'
import { Link, Navigate, useLocation, useNavigate } from 'react-router-dom'
import { Brand } from '../components/Shell'
import { Button, ErrorNote, Notice, TextInput } from '../components/ui'
import { useSetting } from '../lib/api'
import { useSession } from '../lib/session'
import { supabase } from '../lib/supabase'

function AuthFrame({ title, children, footer }: { title: string; children: ReactNode; footer?: ReactNode }) {
  const tagline = useSetting('tagline', 'Every voice, every rehearsal, every record: in one place.')
  return (
    <div className="grid min-h-screen lg:grid-cols-[1fr_1.1fr]">
      <div className="relative hidden flex-col justify-between overflow-hidden bg-night p-12 text-paper lg:flex">
        <Brand light />
        <div className="relative">
          <div className="mb-6 space-y-2" aria-hidden>
            {[0, 1, 2, 3, 4].map((i) => (
              <div key={i} className="h-px bg-brass/40" />
            ))}
          </div>
          <p className="font-display text-3xl leading-snug">{tagline}</p>
        </div>
        <p className="text-sm text-paper/50">Choir management for parishes and institutions.</p>
      </div>
      <div className="flex flex-col justify-center px-4 py-12 sm:px-12">
        <div className="mx-auto w-full max-w-sm">
          <div className="mb-8 lg:hidden">
            <Brand />
          </div>
          <h1 className="font-display text-3xl font-bold">{title}</h1>
          <div className="mt-2 mb-8 h-px w-16 bg-brass" />
          {children}
          {footer && <div className="mt-8 text-sm text-night/70">{footer}</div>}
        </div>
      </div>
    </div>
  )
}

const authMessage = (msg: string) => {
  if (/Invalid login credentials/i.test(msg)) return 'That email and password do not match. Check them and try again.'
  if (/Email not confirmed/i.test(msg)) return 'Please confirm your email first: open the link we sent you, then sign in.'
  if (/already registered/i.test(msg)) return 'An account already uses this email. Sign in instead, or reset your password.'
  if (/rate limit|too many/i.test(msg)) return 'Too many attempts. Please wait a few minutes and try again.'
  if (/Password should be/i.test(msg)) return 'Please choose a longer password (at least 8 characters).'
  return msg
}

export function Login() {
  const { session, ready } = useSession()
  const nav = useNavigate()
  const loc = useLocation() as { state?: { from?: string } }
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  if (ready && session) return <Navigate to={loc.state?.from ?? '/app'} replace />

  return (
    <AuthFrame
      title="Sign in"
      footer={
        <>
          New here? <Link className="font-semibold text-accent" to="/signup">Create an account</Link>
        </>
      }
    >
      <form
        className="flex flex-col gap-4"
        onSubmit={async (e) => {
          e.preventDefault()
          setBusy(true)
          setError(null)
          const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
          setBusy(false)
          if (error) setError(authMessage(error.message))
          else nav(loc.state?.from ?? '/app', { replace: true })
        }}
      >
        <TextInput label="Email" type="email" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
        <TextInput label="Password" type="password" autoComplete="current-password" required value={password} onChange={(e) => setPassword(e.target.value)} />
        <ErrorNote error={error} />
        <Button type="submit" busy={busy}>
          Sign in
        </Button>
        <Link to="/forgot" className="text-sm text-night/70 hover:text-night">
          Forgotten your password?
        </Link>
      </form>
    </AuthFrame>
  )
}

export function Signup() {
  const { session, ready } = useSession()
  const [name, setName] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [sent, setSent] = useState(false)
  if (ready && session) return <Navigate to="/app" replace />

  return (
    <AuthFrame
      title="Create your account"
      footer={
        <>
          Already have an account? <Link className="font-semibold text-accent" to="/login">Sign in</Link>
        </>
      }
    >
      {sent ? (
        <Notice tone="success">
          Almost done. We sent a confirmation link to <strong>{email}</strong>. Open it to activate your account, then sign in. Check your spam folder if it does not arrive within a few minutes.
        </Notice>
      ) : (
        <form
          className="flex flex-col gap-4"
          onSubmit={async (e) => {
            e.preventDefault()
            setBusy(true)
            setError(null)
            const { data, error } = await supabase.auth.signUp({
              email: email.trim(),
              password,
              options: { data: { full_name: name.trim() }, emailRedirectTo: `${location.origin}/login` },
            })
            setBusy(false)
            if (error) setError(authMessage(error.message))
            else if (data.user && data.user.identities?.length === 0) setError(authMessage('already registered'))
            else if (!data.session) setSent(true)
          }}
        >
          <TextInput label="Full name" required minLength={2} maxLength={120} autoComplete="name" value={name} onChange={(e) => setName(e.target.value)} />
          <TextInput label="Email" type="email" required autoComplete="email" value={email} onChange={(e) => setEmail(e.target.value)} />
          <TextInput label="Password" type="password" required minLength={8} autoComplete="new-password" value={password} onChange={(e) => setPassword(e.target.value)} hint="At least 8 characters." />
          <ErrorNote error={error} />
          <Button type="submit" busy={busy}>
            Create account
          </Button>
          <p className="text-xs text-night/60">An account on its own gives no access to any choir. Your choir's officers give you access, or you can apply to join a choir.</p>
        </form>
      )}
    </AuthFrame>
  )
}

export function Forgot() {
  const [email, setEmail] = useState('')
  const [busy, setBusy] = useState(false)
  const [sent, setSent] = useState(false)
  const [error, setError] = useState<string | null>(null)
  return (
    <AuthFrame title="Reset your password" footer={<Link className="font-semibold text-accent" to="/login">Back to sign in</Link>}>
      {sent ? (
        <Notice tone="success">If an account uses {email}, a reset link is on its way. Open it on this device to choose a new password.</Notice>
      ) : (
        <form
          className="flex flex-col gap-4"
          onSubmit={async (e) => {
            e.preventDefault()
            setBusy(true)
            setError(null)
            const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: `${location.origin}/reset` })
            setBusy(false)
            if (error) setError(authMessage(error.message))
            else setSent(true)
          }}
        >
          <TextInput label="Email" type="email" required value={email} onChange={(e) => setEmail(e.target.value)} />
          <ErrorNote error={error} />
          <Button type="submit" busy={busy}>
            Send reset link
          </Button>
        </form>
      )}
    </AuthFrame>
  )
}

export function ResetPassword() {
  const { session, ready } = useSession()
  const nav = useNavigate()
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [waited, setWaited] = useState(false)
  useEffect(() => {
    const t = setTimeout(() => setWaited(true), 2500) // give the link's session time to load
    return () => clearTimeout(t)
  }, [])

  return (
    <AuthFrame title="Choose a new password">
      {!session && ready && waited ? (
        <Notice tone="warn">
          This reset link has expired or was already used. <Link className="font-semibold underline" to="/forgot">Ask for a new one</Link>.
        </Notice>
      ) : (
        <form
          className="flex flex-col gap-4"
          onSubmit={async (e) => {
            e.preventDefault()
            setBusy(true)
            setError(null)
            const { error } = await supabase.auth.updateUser({ password })
            setBusy(false)
            if (error) setError(authMessage(error.message))
            else nav('/app', { replace: true })
          }}
        >
          <TextInput label="New password" type="password" required minLength={8} autoComplete="new-password" value={password} onChange={(e) => setPassword(e.target.value)} />
          <ErrorNote error={error} />
          <Button type="submit" busy={busy} disabled={!session}>
            Save new password
          </Button>
        </form>
      )}
    </AuthFrame>
  )
}

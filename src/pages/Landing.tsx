import { Link, Navigate } from 'react-router-dom'
import { Brand } from '../components/Shell'
import { useSetting } from '../lib/api'
import { useSession } from '../lib/session'

export default function Landing() {
  const { session, ready } = useSession()
  const tagline = useSetting('tagline', 'Every voice, every rehearsal, every record: in one place.')
  const intro = useSetting('intro', '')
  const email = useSetting('support_email')
  const phone = useSetting('support_phone')
  if (ready && session) return <Navigate to="/app" replace />

  return (
    <div className="flex min-h-screen flex-col">
      <header className="mx-auto flex w-full max-w-5xl items-center justify-between px-4 py-6">
        <Brand />
        <nav className="flex items-center gap-3 text-sm font-semibold">
          <Link to="/login" className="rounded-lg px-3 py-2 hover:bg-night/5">
            Sign in
          </Link>
          <Link to="/signup" className="rounded-lg bg-night px-4 py-2 text-paper hover:bg-night/90">
            Create account
          </Link>
        </nav>
      </header>
      <main className="mx-auto flex w-full max-w-5xl flex-1 flex-col justify-center px-4 py-16">
        <p className="text-sm font-semibold uppercase tracking-widest text-accent">Choir management</p>
        <h1 className="mt-3 max-w-3xl font-display text-4xl leading-tight font-bold sm:text-6xl">{tagline}</h1>
        <div className="mt-8 max-w-xl space-y-2" aria-hidden>
          {[0, 1, 2, 3, 4].map((i) => (
            <div key={i} className="h-px bg-brass/50" />
          ))}
        </div>
        {intro && <p className="mt-8 max-w-2xl text-lg leading-relaxed text-night/75">{intro}</p>}
      </main>
      {(email || phone) && (
        <footer className="mx-auto w-full max-w-5xl px-4 py-8 text-sm text-night/60">
          Support: {[email, phone].filter(Boolean).join(' · ')}
        </footer>
      )}
    </div>
  )
}

// The signed-in layout: a night-indigo sidebar (collapses to a top bar on phones) and the page.
import { useState, type ReactNode } from 'react'
import { Link, NavLink, useLocation } from 'react-router-dom'
import { useSetting } from '../lib/api'
import { useSession } from '../lib/session'
import { Bell } from './Bell'

export type NavItem = { to: string; label: string; end?: boolean }
export type NavGroup = { title?: string; items: NavItem[] }

export function Brand({ light }: { light?: boolean }) {
  const name = useSetting('app_name', 'CHOIR360')
  return (
    <Link to="/app" className={`font-display text-xl font-bold tracking-tight ${light ? 'text-paper' : 'text-night'}`}>
      {name}
      <span className="text-accent">.</span>
    </Link>
  )
}

export function Shell({ context, groups, children }: { context?: { eyebrow: string; title: string }; groups: NavGroup[]; children: ReactNode }) {
  const { me, signOut } = useSession()
  const [open, setOpen] = useState(false)
  const loc = useLocation()
  const [lastPath, setLastPath] = useState(loc.pathname)
  if (lastPath !== loc.pathname) {
    setLastPath(loc.pathname)
    setOpen(false) // close the phone menu after navigating
  }

  const nav = (
    <nav aria-label="Main" className="flex flex-1 flex-col gap-6 overflow-y-auto px-3 py-4">
      {groups.map((g, i) => (
        <div key={i}>
          {g.title && <p className="mb-2 px-3 text-[11px] font-semibold uppercase tracking-widest text-paper/45">{g.title}</p>}
          <ul className="flex flex-col gap-0.5">
            {g.items.map((it) => (
              <li key={it.to}>
                <NavLink
                  to={it.to}
                  end={it.end}
                  className={({ isActive }) =>
                    `block rounded-lg border-l-2 px-3 py-2 text-sm font-medium transition ${
                      isActive ? 'border-accent bg-paper/10 text-paper' : 'border-transparent text-paper/70 hover:bg-paper/5 hover:text-paper'
                    }`
                  }
                >
                  {it.label}
                </NavLink>
              </li>
            ))}
          </ul>
        </div>
      ))}
    </nav>
  )

  const footer = (
    <div className="border-t border-paper/10 px-4 py-4 text-sm">
      <div className="-mx-3 mb-2"><Bell /></div>
      <p className="truncate font-semibold text-paper">{me?.profile.full_name || me?.profile.email}</p>
      <p className="truncate text-xs text-paper/50">{me?.profile.email}</p>
      <div className="mt-3 flex gap-3 text-xs">
        <Link to="/app/account" className="text-paper/70 hover:text-paper">
          My account
        </Link>
        <button type="button" onClick={signOut} className="text-paper/70 hover:text-paper">
          Sign out
        </button>
      </div>
    </div>
  )

  const where = context && (
    <div className="border-l-2 border-brass pl-3">
      <p className="text-[11px] font-semibold uppercase tracking-widest text-paper/45">{context.eyebrow}</p>
      <p className="font-display text-base leading-tight font-semibold text-paper">{context.title}</p>
    </div>
  )

  return (
    <div className="min-h-screen lg:flex">
      {/* Desktop sidebar */}
      <aside className="sticky top-0 hidden h-screen w-64 shrink-0 flex-col bg-night lg:flex">
        <div className="flex flex-col gap-5 px-6 pt-6 pb-2">
          <Brand light />
          {where}
        </div>
        {nav}
        {footer}
      </aside>

      {/* Phone top bar + drawer */}
      <div className="sticky top-0 z-30 flex h-14 items-center justify-between bg-night px-4 lg:hidden">
        <Brand light />
        <button type="button" onClick={() => setOpen((v) => !v)} aria-expanded={open} aria-label="Menu" className="rounded-lg px-3 py-1.5 text-sm font-semibold text-paper ring-1 ring-paper/30">
          {open ? 'Close' : 'Menu'}
        </button>
      </div>
      {open && (
        <div className="fixed inset-0 top-14 z-20 flex flex-col bg-night lg:hidden">
          {where && <div className="px-6 pt-5 pb-1">{where}</div>}
          {nav}
          {footer}
        </div>
      )}

      <main className="min-w-0 flex-1 px-4 py-6 sm:px-8 lg:py-10">
        <div className="mx-auto max-w-6xl">{children}</div>
      </main>
    </div>
  )
}

import type { Session } from '@supabase/supabase-js'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import { rpc } from './api'
import { supabase } from './supabase'

export type Profile = { id: string; email: string; full_name: string; phone: string; status: string; last_login_at: string | null; created_at: string }
export type OrgAccess = { id: string; name: string; slug: string; status: string; perms: string[] }
export type ChoirAccess = {
  id: string; name: string; slug: string; status: string; logo_url: string
  organisation_id: string; organisation_name: string
  perms: string[]; section_perms: Record<string, string[]>; roles: string[]
  membership_id: string | null
}
export type Me = {
  profile: Profile; is_super_admin: boolean; platform_perms: string[]
  organisations: OrgAccess[]; choirs: ChoirAccess[]
}

type Ctx = {
  session: Session | null
  ready: boolean // the stored session has been read
  me: Me | undefined
  meLoading: boolean
  meError: Error | null
  refresh: () => Promise<unknown>
  signOut: () => Promise<void>
}

const SessionContext = createContext<Ctx | null>(null)

export function SessionProvider({ children }: { children: ReactNode }) {
  const qc = useQueryClient()
  const [session, setSession] = useState<Session | null>(null)
  const [ready, setReady] = useState(false)

  useEffect(() => {
    supabase.auth.getSession().then(({ data }) => {
      setSession(data.session)
      setReady(true)
    })
    const { data } = supabase.auth.onAuthStateChange((event, s) => {
      setSession(s)
      if (event === 'SIGNED_OUT') qc.clear()
    })
    return () => data.subscription.unsubscribe()
  }, [qc])

  const uid = session?.user.id
  const meQuery = useQuery({
    queryKey: ['me', uid],
    queryFn: () => rpc<Me>('session_me'),
    enabled: !!uid,
    staleTime: 60_000,
    retry: 1,
  })

  const value: Ctx = {
    session,
    ready,
    me: meQuery.data,
    meLoading: !!uid && meQuery.isLoading,
    meError: meQuery.error as Error | null,
    refresh: () => qc.invalidateQueries({ queryKey: ['me'] }),
    signOut: async () => {
      await supabase.auth.signOut()
      qc.clear()
    },
  }
  return <SessionContext.Provider value={value}>{children}</SessionContext.Provider>
}

export function useSession() {
  const ctx = useContext(SessionContext)
  if (!ctx) throw new Error('useSession outside SessionProvider')
  return ctx
}

/** Permission check helper over a permission list (+ optional section-limited permissions). */
export function makeCan(perms: string[] = [], sectionPerms: Record<string, string[]> = {}) {
  const set = new Set(perms)
  return (key: string, sectionId?: string) => set.has(key) || (!!sectionId && !!sectionPerms[sectionId]?.includes(key))
}

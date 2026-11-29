import { useQuery } from '@tanstack/react-query'
import { Link } from 'react-router-dom'
import { rpc } from '../lib/api'
import { useSession } from '../lib/session'

/** The bell: unread count, checked every 2 minutes and when the page regains focus. */
export function Bell() {
  const { session } = useSession()
  const count = useQuery({
    queryKey: ['unread'],
    enabled: !!session,
    queryFn: () => rpc<number>('notifications_unread'),
    refetchInterval: 120_000,
    refetchOnWindowFocus: true,
  })
  const n = count.data ?? 0
  return (
    <Link to="/app/notifications" className="relative inline-flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium text-paper/80 hover:bg-paper/5 hover:text-paper" aria-label={`Notifications${n ? `, ${n} unread` : ''}`}>
      <svg aria-hidden width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9" /><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" /></svg>
      Notifications
      {n > 0 && <span className="ml-auto rounded-full bg-accent px-2 py-0.5 text-xs font-bold text-white">{n > 99 ? '99+' : n}</span>}
    </Link>
  )
}


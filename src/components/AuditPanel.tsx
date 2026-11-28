// The audit trail for one scope: a choir, an organisation (its own entries and its choirs'),
// or the whole platform. Read-only, newest first, 50 at a time.
import { useQuery } from '@tanstack/react-query'
import { useState } from 'react'
import { rows } from '../lib/api'
import { fmtDateTime } from '../lib/format'
import { supabase } from '../lib/supabase'
import { Badge, Button, Card, EmptyState, ErrorNote, Loading, Select, Table, Td, TextInput } from './ui'

type Entry = {
  id: number; at: string; actor_name: string; actor_email: string; action: string; module: string; outcome: string
  record_label: string; summary: string; reason: string
}
const PAGE = 50

export function AuditPanel({ choirId, orgId }: { choirId?: string; orgId?: string }) {
  const [page, setPage] = useState(0)
  const [module, setModule] = useState('')
  const [search, setSearch] = useState('')
  const [q, setQ] = useState('')

  const { data, isLoading, error } = useQuery({
    queryKey: ['audit', choirId, orgId, page, module, q],
    queryFn: () => {
      let query = supabase.from('audit_log').select('id, at, actor_name, actor_email, action, module, outcome, record_label, summary, reason').order('at', { ascending: false })
      if (choirId) query = query.eq('choir_id', choirId)
      else if (orgId) query = query.eq('organisation_id', orgId)
      if (module) query = query.eq('module', module)
      if (q) query = query.or(`summary.ilike.%${q.replace(/[,()%]/g, ' ')}%,record_label.ilike.%${q.replace(/[,()%]/g, ' ')}%,actor_name.ilike.%${q.replace(/[,()%]/g, ' ')}%`)
      return rows<Entry[]>(query.range(page * PAGE, page * PAGE + PAGE))
    },
  })

  const items = data?.slice(0, PAGE) ?? []
  const more = (data?.length ?? 0) > PAGE

  return (
    <Card>
      <form
        className="mb-4 grid gap-3 sm:grid-cols-[1fr_200px_auto]"
        onSubmit={(e) => {
          e.preventDefault()
          setPage(0)
          setQ(search.trim())
        }}
      >
        <TextInput label="Search" placeholder="Person, record or summary" value={search} onChange={(e) => setSearch(e.target.value)} />
        <Select
          label="Area"
          value={module}
          onChange={(e) => {
            setPage(0)
            setModule(e.target.value)
          }}
          options={[
            { value: '', label: 'All areas' },
            ...['account', 'choirs', 'organisations', 'permissions', 'platform', 'roles', 'sections', 'users'].map((m) => ({ value: m, label: m[0].toUpperCase() + m.slice(1) })),
          ]}
        />
        <div className="flex items-end">
          <Button type="submit" variant="secondary">
            Search
          </Button>
        </div>
      </form>
      <ErrorNote error={error} />
      {isLoading ? (
        <Loading />
      ) : !items.length ? (
        <EmptyState title="Nothing recorded yet">Every change made here will be listed, with who made it and when.</EmptyState>
      ) : (
        <Table head={['When', 'Who', 'What', 'Details']}>
          {items.map((e) => (
            <tr key={e.id}>
              <Td className="whitespace-nowrap text-night/70">{fmtDateTime(e.at)}</Td>
              <Td>
                <span className="font-medium">{e.actor_name || e.actor_email || 'System'}</span>
              </Td>
              <Td>
                <div className="flex flex-wrap items-center gap-2">
                  <span>{e.summary || e.action}</span>
                  {e.outcome === 'denied' && <Badge tone="denied">Refused</Badge>}
                </div>
                <span className="text-xs text-night/50">{e.module}</span>
              </Td>
              <Td className="text-night/70">
                {e.record_label}
                {e.reason && <span className="block text-xs italic">Reason: {e.reason}</span>}
              </Td>
            </tr>
          ))}
        </Table>
      )}
      {(page > 0 || more) && (
        <div className="mt-4 flex justify-between">
          <Button variant="secondary" size="sm" disabled={page === 0} onClick={() => setPage((p) => p - 1)}>
            Newer
          </Button>
          <Button variant="secondary" size="sm" disabled={!more} onClick={() => setPage((p) => p + 1)}>
            Older
          </Button>
        </div>
      )}
    </Card>
  )
}

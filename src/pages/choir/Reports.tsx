// Role dashboard, reports (choir and organisation) and the private calendar link.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Link } from 'react-router-dom'
import { Badge, Button, Card, EmptyState, ErrorNote, Loading, Notice, PageHeader, Select, Table, Td, TextInput } from '../../components/ui'
import { rpc } from '../../lib/api'
import { download, toCsv } from '../../lib/csv'
import { fmtDate, fmtDateTime, statusLabel } from '../../lib/format'
import { fmtMoney } from '../../lib/money'
import { dayLabel, inTz } from '../../lib/time'
import { useChoir } from './Choir'

type Task = { key: string; label: string; count: number; link: string; tone?: string }
type Dash = {
  tasks: Task[]
  figures: {
    next_events: { id: string; title: string; category: string; starts_at: string; timezone: string; venue: string }[]
    members?: { active: number; on_register: number; joined_this_year: number }
    finance?: { currency: string; income_minor: number; expense_minor: number }
    my_attendance?: { came: number; missed: number; excused: number }
    library: number
  }
}

export function DashboardPage() {
  const { choir, access } = useChoir()
  const d = useQuery({ queryKey: ['dashboard', choir.id], queryFn: () => rpc<Dash>('choir_dashboard', { p_choir: choir.id }) })
  return (
    <>
      <PageHeader eyebrow="Dashboard" title={choir.name} subtitle={[access.membership_id ? 'Member' : '', ...access.roles].filter(Boolean).join(' · ') || undefined} />
      {d.isLoading ? <Loading /> : d.error ? <ErrorNote error={d.error} /> : <DashboardBody d={d.data!} />}
    </>
  )
}

function DashboardBody({ d }: { d: Dash }) {
  const { choir } = useChoir()
  const f = d.figures
  const att = f.my_attendance
  const attPct = att && att.came + att.missed ? Math.round((att.came / (att.came + att.missed)) * 100) : null
  const stats: [string, string, string?][] = []
  if (f.members) stats.push(['Active members', String(f.members.active), `${f.members.on_register} on the register · ${f.members.joined_this_year} joined this year`])
  if (f.finance) stats.push(['Income this year', fmtMoney(f.finance.income_minor, f.finance.currency), `Spending ${fmtMoney(f.finance.expense_minor, f.finance.currency)}`])
  if (att) stats.push(['Your attendance', attPct == null ? '—' : `${attPct}%`, `Last 6 months: ${att.came} attended, ${att.missed} missed, ${att.excused} excused`])
  stats.push(['Songs in the library', String(f.library)])
  return (
    <div className="grid gap-6">
      <Card title="Waiting for you">
        {!d.tasks.length ? <p className="text-sm text-night/60">Nothing is waiting for you. You're up to date.</p> : (
          <ul className="divide-y divide-night/5">
            {d.tasks.map((t) => (
              <li key={t.key}>
                <Link to={t.link} className="flex items-center justify-between gap-3 py-2.5 text-sm hover:text-accent">
                  <span className="font-semibold">{t.label}</span>
                  <Badge tone={t.tone === 'warn' ? 'warn' : 'pending_approval'}>{t.count}</Badge>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </Card>
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {stats.map(([l, v, sub]) => (
          <div key={l} className="rounded-xl border border-night/10 bg-white p-4">
            <div className="text-xs font-semibold uppercase tracking-wide text-night/55">{l}</div>
            <div className="mt-1 font-display text-2xl font-bold">{v}</div>
            {sub && <div className="mt-1 text-xs text-night/55">{sub}</div>}
          </div>
        ))}
      </div>
      <Card title="Coming up" actions={<Link to={`/app/c/${choir.id}/calendar`} className="text-sm font-semibold text-accent">Calendar</Link>}>
        {!f.next_events.length ? <p className="text-sm text-night/60">No events scheduled.</p> : (
          <ul className="divide-y divide-night/5">
            {f.next_events.map((e) => {
              const at = inTz(e.starts_at, e.timezone)
              return (
                <li key={e.id} className="py-2.5 text-sm">
                  <Link to={`/app/c/${choir.id}/calendar/${e.id}`} className="font-semibold hover:text-accent">{e.title}</Link>
                  <span className="block text-xs text-night/55">{dayLabel(at.date)} {at.time} · {e.category}{e.venue ? ` · ${e.venue}` : ''}</span>
                </li>
              )
            })}
          </ul>
        )}
      </Card>
    </div>
  )
}

// ---------------------------------------------------------------------------------------- reports

type Col = { key: string; label: string; number?: boolean }
export type ReportOut = { title: string; columns: Col[]; rows: Record<string, unknown>[]; summary: { label: string; value: string | number }[] }
type Catalog = { reports: { key: string; title: string; description: string }[]; elsewhere: { title: string; link: string }[]; can_export: boolean }

const MODULES = ['members', 'leadership', 'patrons', 'songs', 'events', 'programmes', 'attendance', 'announcements', 'meetings', 'documents', 'finance', 'welfare', 'assets', 'training', 'roles', 'reports', 'choirs']

export function ReportsPage() {
  const { choir, sections } = useChoir()
  const cat = useQuery({ queryKey: ['report-catalog', choir.id], queryFn: () => rpc<Catalog>('report_catalog', { p_choir: choir.id }) })
  const [report, setReport] = useState('')
  if (cat.isLoading) return <Loading />
  if (cat.error) return <ErrorNote error={cat.error} />
  const c = cat.data!
  const chosen = c.reports.find((r) => r.key === report)
  return (
    <>
      <PageHeader eyebrow="Choir" title="Reports" subtitle="Reports show only what your roles let you see. Every export is recorded." />
      {!c.reports.length && !c.elsewhere.length && <EmptyState title="No reports for your roles" />}
      {!chosen ? (
        <div className="grid gap-6">
          {!!c.reports.length && (
            <div className="grid gap-4 sm:grid-cols-2">
              {c.reports.map((r) => (
                <button key={r.key} type="button" onClick={() => setReport(r.key)} className="rounded-xl border border-night/10 bg-white p-5 text-left transition hover:border-accent">
                  <h2 className="font-display text-lg font-bold">{r.title}</h2>
                  <p className="mt-1 text-sm text-night/70">{r.description}</p>
                </button>
              ))}
            </div>
          )}
          {!!c.elsewhere.length && (
            <Card title="Reports in other areas">
              <ul className="space-y-1 text-sm">{c.elsewhere.map((e) => <li key={e.link}><Link to={e.link} className="font-semibold text-accent hover:underline">{e.title}</Link></li>)}</ul>
            </Card>
          )}
        </div>
      ) : (
        <>
          <button type="button" onClick={() => setReport('')} className="mb-3 text-sm font-semibold text-night/60 hover:text-night">← All reports</button>
          <ReportRunner key={chosen.key} title={chosen.title} canExport={c.can_export} filename={`${choir.slug}-${chosen.key}`}
            extraFilters={chosen.key === 'membership' ? [
              { key: 'status', label: 'Status', options: [['', 'Any'], ...['active', 'on_leave', 'inactive', 'pending', 'alumni', 'exited'].map((s) => [s, statusLabel(s)] as [string, string])] },
              { key: 'section_id', label: 'Section', options: [['', 'Any'], ...sections.map((s) => [s.id, s.name] as [string, string])] },
              { key: 'joined_in_period', label: 'Members', options: [['', 'Everyone'], ['true', 'Joined in the period']] },
            ] : chosen.key === 'audit' ? [
              { key: 'module', label: 'Area', options: [['', 'Any'], ...MODULES.map((m) => [m, statusLabel(m)] as [string, string])] },
              { key: 'outcome', label: 'Outcome', options: [['', 'Any'], ['success', 'Done'], ['denied', 'Refused']] },
              { key: 'who', label: 'Person', text: true },
            ] : []}
            run={(p) => rpc<ReportOut>('report_run', { p_choir: choir.id, p_report: chosen.key, p })}
            exportFn={(p) => rpc<ReportOut & { denied?: boolean }>('report_export', { p_choir: choir.id, p_report: chosen.key, p })}
            usesPeriod={chosen.key !== 'sections'} />
        </>
      )}
    </>
  )
}

type Filter = { key: string; label: string; options?: [string, string][]; text?: boolean }

export function ReportRunner({ title, canExport, filename, extraFilters = [], run, exportFn, usesPeriod = true }: {
  title: string; canExport: boolean; filename: string; extraFilters?: Filter[]; usesPeriod?: boolean
  run: (p: Record<string, unknown>) => Promise<ReportOut>; exportFn: (p: Record<string, unknown>) => Promise<ReportOut & { denied?: boolean }>
}) {
  const [p, setP] = useState<Record<string, string>>({ from: `${new Date().getFullYear()}-01-01`, to: new Date().toISOString().slice(0, 10) })
  const [applied, setApplied] = useState(p)
  const [error, setError] = useState<unknown>(null)
  const [busy, setBusy] = useState(false)
  const args = () => Object.fromEntries(Object.entries(applied).filter(([, v]) => v !== ''))
  const q = useQuery({ queryKey: ['report', filename, applied], queryFn: () => run(args()) })
  const doExport = async () => {
    setBusy(true); setError(null)
    try {
      const r = await exportFn(args())
      if (r.denied) throw new Error('Exporting reports needs the "Export reports" permission.')
      download(`${filename}-${new Date().toISOString().slice(0, 10)}.csv`, toCsv(r.rows, r.columns.map((c) => ({ key: c.key, label: c.label }))))
    } catch (e) { setError(e) } finally { setBusy(false) }
  }
  const show = (v: unknown, c: Col) => (v == null || v === '' ? '—' : /_on$|^last$|^date$/.test(c.key) && typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? fmtDate(v) : String(v))
  return (
    <div className="grid gap-5">
      <Card title={title}>
        <form className="flex flex-wrap items-end gap-3" onSubmit={(e) => { e.preventDefault(); setApplied(p) }}>
          {usesPeriod && <>
            <TextInput label="From" type="date" value={p.from} onChange={(e) => setP({ ...p, from: e.target.value })} />
            <TextInput label="To" type="date" value={p.to} onChange={(e) => setP({ ...p, to: e.target.value })} />
          </>}
          {extraFilters.map((f) => f.text
            ? <TextInput key={f.key} label={f.label} value={p[f.key] ?? ''} onChange={(e) => setP({ ...p, [f.key]: e.target.value })} />
            : <Select key={f.key} label={f.label} value={p[f.key] ?? ''} onChange={(e) => setP({ ...p, [f.key]: e.target.value })} options={(f.options ?? []).map(([value, label]) => ({ value, label }))} />)}
          <Button type="submit" variant="secondary">Show</Button>
          {canExport && <Button busy={busy} onClick={doExport}>Export CSV</Button>}
        </form>
        <ErrorNote error={error} className="mt-3" />
      </Card>
      {q.isLoading ? <Loading /> : q.error ? <ErrorNote error={q.error} /> : (
        <>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            {q.data!.summary.map((s) => <div key={s.label} className="rounded-xl border border-night/10 bg-white p-4"><div className="text-xs font-semibold uppercase tracking-wide text-night/55">{s.label}</div><div className="mt-1 font-display text-xl font-bold">{s.value}</div></div>)}
          </div>
          <Card>
            {!q.data!.rows.length ? <p className="text-sm text-night/60">Nothing for this period or filter.</p> : (
              <>
                <Table head={q.data!.columns.map((c) => c.label)}>
                  {q.data!.rows.slice(0, 500).map((r, i) => <tr key={i}>{q.data!.columns.map((c) => <Td key={c.key} className={c.number ? 'text-right tabular-nums' : ''}>{show(r[c.key], c)}</Td>)}</tr>)}
                </Table>
                {q.data!.rows.length > 500 && <p className="mt-3 text-xs text-night/55">Showing the first 500 of {q.data!.rows.length} rows. Export to see them all.</p>}
              </>
            )}
          </Card>
        </>
      )}
    </div>
  )
}

// ---------------------------------------------------------------------------------------- calendar link

export function CalendarLinkCard() {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const mine = useQuery({ queryKey: ['calendar-feed', choir.id], queryFn: () => rpc<{ feed: { id: string; hint: string; created_at: string; last_used_at: string | null } | null }>('calendar_feed_mine', { p_choir: choir.id }) })
  const [link, setLink] = useState('')
  const [copied, setCopied] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const act = async (fn: 'calendar_feed_create' | 'calendar_feed_revoke') => {
    setBusy(true); setError(null); setCopied(false)
    try {
      const r = await rpc<{ token?: string }>(fn, { p_choir: choir.id })
      setLink(r?.token ? `${window.location.origin}/calendar/${r.token}` : '')
      qc.invalidateQueries({ queryKey: ['calendar-feed', choir.id] })
    } catch (e) { setError(e) } finally { setBusy(false) }
  }
  const feed = mine.data?.feed
  return (
    <Card title="Add to your own calendar">
      <p className="text-sm text-night/70">A private link that Google Calendar, Outlook or your phone can follow, so the choir's events appear there and stay up to date. Anyone with the link can see the events, so keep it to yourself.</p>
      {link ? (
        <div className="mt-3 grid gap-2">
          <Notice tone="success">Your new link is below. Copy it now: for your safety it is shown only once.</Notice>
          <input readOnly value={link} onFocus={(e) => e.target.select()} className="w-full rounded-lg border border-night/15 bg-white px-3 py-2 font-mono text-xs" />
          <div className="flex flex-wrap gap-2">
            <Button size="sm" onClick={async () => { try { await navigator.clipboard.writeText(link); setCopied(true) } catch { setCopied(false) } }}>{copied ? 'Copied' : 'Copy link'}</Button>
            <a className="inline-flex items-center rounded-lg px-3 py-1.5 text-sm font-semibold text-accent hover:underline" href={link.replace(/^https?:/, 'webcal:')}>Open in calendar app</a>
          </div>
          <p className="text-xs text-night/55">Google Calendar: Other calendars → + → From URL, and paste the link. Calendars refresh every few hours.</p>
        </div>
      ) : feed ? (
        <p className="mt-3 text-sm">You have a link ending <strong className="font-mono">…{feed.hint}</strong>, made {fmtDate(feed.created_at)}{feed.last_used_at ? `, last read by your calendar ${fmtDateTime(feed.last_used_at)}` : ', not used yet'}.</p>
      ) : null}
      <ErrorNote error={error} className="mt-3" />
      <div className="mt-3 flex flex-wrap gap-2">
        <Button size="sm" variant={feed ? 'secondary' : 'primary'} busy={busy} onClick={() => act('calendar_feed_create')}>{feed ? 'Make a new link (stops the old one)' : 'Make my link'}</Button>
        {feed && <Button size="sm" variant="secondary" busy={busy} onClick={() => act('calendar_feed_revoke')}>Stop my link</Button>}
      </div>
    </Card>
  )
}

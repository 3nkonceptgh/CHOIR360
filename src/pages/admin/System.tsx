// Platform system page (Super Administrator): health checks, full backup, and checking a backup file.
import { useState } from 'react'
import { Badge, Button, Card, ErrorNote, Notice, PageHeader, Table, Td, TextArea } from '../../components/ui'
import { rpc } from '../../lib/api'
import { download } from '../../lib/csv'
import { fmtDateTime } from '../../lib/format'

type Health = { checked_at: string; errors: number; warnings: number; checks: { check: string; label: string; severity: 'error' | 'warning'; count: number; examples: string[] }[] }
type Backup = { format: string; created_at: string; reason: string; total_records: number; tables: Record<string, unknown[]>; files: unknown[]; checksums?: Record<string, string> }

async function sha256(text: string) {
  const buf = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, '0')).join('')
}

export function AdminSystem() {
  return (
    <>
      <PageHeader eyebrow="Platform" title="System" subtitle="Health checks and backups. Everything here is recorded in the audit log." />
      <div className="grid gap-6">
        <HealthCard />
        <BackupCard />
        <VerifyCard />
      </div>
    </>
  )
}

function HealthCard() {
  const [h, setH] = useState<Health | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <Card title="Health checks" actions={<Button size="sm" busy={busy} onClick={async () => { setBusy(true); setError(null); try { setH(await rpc<Health>('system_health')) } catch (e) { setError(e) } finally { setBusy(false) } }}>Run checks</Button>}>
      <p className="text-sm text-night/70">Looks for records that do not fit together: duplicate member numbers, roles pointing at the wrong place, finance entries approved by their recorder, welfare cases nobody can run, and more.</p>
      <ErrorNote error={error} className="mt-3" />
      {h && (
        <div className="mt-4">
          <Notice tone={h.errors ? 'warn' : h.warnings ? 'info' : 'success'}>
            {h.errors || h.warnings ? `${h.errors} check(s) found errors and ${h.warnings} found warnings.` : 'All checks passed.'} Checked {fmtDateTime(h.checked_at)}.
          </Notice>
          <div className="mt-3">
            <Table head={['Check', 'Result', 'Examples']}>
              {h.checks.map((c) => (
                <tr key={c.check}>
                  <Td>{c.label}</Td>
                  <Td>{c.count ? <Badge tone={c.severity === 'error' ? 'rejected' : 'warn'}>{c.count} {c.severity}</Badge> : <Badge tone="active">OK</Badge>}</Td>
                  <Td className="text-xs text-night/65">{c.examples.join(', ')}</Td>
                </tr>
              ))}
            </Table>
          </div>
        </div>
      )}
    </Card>
  )
}

function BackupCard() {
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [done, setDone] = useState('')
  const [error, setError] = useState<unknown>(null)
  return (
    <Card title="Download a full backup">
      <p className="text-sm text-night/70">Every record in the database as one JSON file, with a list of stored files (scores, documents, receipts). The files themselves stay in storage. See docs/BACKUP-RESTORE.md for keeping and restoring backups.</p>
      <div className="mt-3"><Notice tone="warn">The backup holds confidential records: welfare cases, finance and members' private details. Keep it somewhere safe and encrypted.</Notice></div>
      <form className="mt-4 flex flex-col gap-3" onSubmit={async (e) => {
        e.preventDefault(); setBusy(true); setError(null); setDone('')
        try {
          const b = await rpc<Backup & { denied?: boolean }>('system_backup', { p_reason: reason })
          if (b.denied) throw new Error('Only the Super Administrator can take a backup.')
          const checksums: Record<string, string> = {}
          for (const [t, list] of Object.entries(b.tables)) checksums[t] = await sha256(JSON.stringify(list))
          const text = JSON.stringify({ ...b, checksums })
          download(`choir360-backup-${new Date().toISOString().slice(0, 19).replace(/[:T]/g, '-')}.json`, text, 'application/json')
          setDone(`Backup downloaded: ${Object.keys(b.tables).length} tables, ${b.total_records} records, ${b.files.length} stored files listed.`)
          setReason('')
        } catch (err) { setError(err) } finally { setBusy(false) }
      }}>
        <TextArea label="Why are you taking this backup?" required minLength={10} maxLength={500} rows={2} value={reason} onChange={(e) => setReason(e.target.value)} />
        <ErrorNote error={error} />
        {done && <Notice tone="success">{done}</Notice>}
        <div><Button type="submit" busy={busy}>Download backup</Button></div>
      </form>
    </Card>
  )
}

function VerifyCard() {
  const [result, setResult] = useState<{ table: string; inFile: number; live: number; ok: boolean }[] | null>(null)
  const [summary, setSummary] = useState('')
  const [error, setError] = useState<unknown>(null)
  const check = async (file: File) => {
    setError(null); setResult(null); setSummary('')
    try {
      if (file.size > 200 * 1024 * 1024) throw new Error('That file is too large to be a CHOIR360 backup.')
      let b: Backup
      try { b = JSON.parse(await file.text()) } catch { throw new Error('This is not a CHOIR360 backup file (it is not valid JSON).') }
      if (b.format !== 'choir360-backup/1' || !b.tables) throw new Error('This is not a CHOIR360 backup file.')
      const bad: string[] = []
      for (const [t, list] of Object.entries(b.tables)) if (b.checksums?.[t] && (await sha256(JSON.stringify(list))) !== b.checksums[t]) bad.push(t)
      const live = await rpc<Record<string, number>>('system_backup_counts')
      const names = [...new Set([...Object.keys(b.tables), ...Object.keys(live)])].sort()
      setResult(names.map((t) => ({ table: t, inFile: b.tables[t]?.length ?? 0, live: live[t] ?? 0, ok: (b.tables[t]?.length ?? 0) === (live[t] ?? 0) })))
      setSummary(`${b.checksums ? (bad.length ? `Damaged tables: ${bad.join(', ')}.` : 'The file is intact (every checksum matches).') : 'The file has no checksums, so it could not be checked for damage.'} Taken ${fmtDateTime(b.created_at)}. Counts below compare it with the live data; differences are normal for anything added since.`)
    } catch (e) { setError(e) }
  }
  return (
    <Card title="Check a backup file">
      <p className="text-sm text-night/70">Choose a backup you downloaded earlier. It is read in your browser only, checked for damage, and its record counts are compared with the live data. Nothing is uploaded or changed.</p>
      <label className="mt-3 inline-block cursor-pointer text-sm font-semibold text-accent">Choose backup file…
        <input type="file" accept="application/json,.json" className="hidden" onChange={(e) => { const f = e.target.files?.[0]; e.target.value = ''; if (f) check(f) }} />
      </label>
      <ErrorNote error={error} className="mt-3" />
      {summary && <div className="mt-3"><Notice>{summary}</Notice></div>}
      {result && (
        <div className="mt-3">
          <Table head={['Table', 'In the file', 'Live now', '']}>
            {result.map((r) => <tr key={r.table}><Td className="font-mono text-xs">{r.table}</Td><Td className="tabular-nums">{r.inFile}</Td><Td className="tabular-nums">{r.live}</Td><Td>{r.ok ? '' : <Badge tone="warn">Differs</Badge>}</Td></tr>)}
          </Table>
        </div>
      )}
    </Card>
  )
}

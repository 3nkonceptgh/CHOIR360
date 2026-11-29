// Finance: entries with second-person approval, accounts, contribution types, budgets,
// patron support, and each member's own statement.
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useState } from 'react'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, PageHeader, ReasonModal, Select, StatusBadge, Table, Tabs, Td, TextArea, TextInput } from '../../components/ui'
import { rows, rpc } from '../../lib/api'
import { download, toCsv } from '../../lib/csv'
import { fmtDate, fmtDateTime, statusLabel } from '../../lib/format'
import { fmtMoney, toMajor, toMinor } from '../../lib/money'
import { useSession } from '../../lib/session'
import { supabase } from '../../lib/supabase'
import { useChoir } from './Choir'

export type Entry = {
  id: string; number: string; entry: string; transaction_type: 'income' | 'expense'; category: string; contribution_type_id: string | null; membership_id: string | null
  payer_name: string; patron_id: string | null; patron_support_id: string | null; account_id: string | null; amount_minor: number; currency: string; transaction_date: string
  payment_method: string; reference: string; description: string; status: string; reversed: boolean; reversal_of_id: string | null; reversal_reason: string; source: string
  source_ref: string; created_by: string | null; created_by_name: string; submitted_at: string | null; approved_by_name: string; approved_at: string | null; auto_approved: boolean; review_note: string
}
type Account = { id: string; name: string; account_type: string; account_ref: string; opening_balance_minor: number; opening_date: string; status: string }
type CType = { id: string; name: string; kind: string; amount_expected_minor: number; frequency: string; applies_from: string; description: string; active: boolean }
type Budget = { id: string; name: string; period_start: string; period_end: string; lines: BudgetLine[]; status: string; prepared_by: string | null; prepared_by_name: string; approved_by_name: string }
type BudgetLine = { transaction_type: string; category: string; amount_minor: number; note?: string; actual_minor?: number }
type Support = { id: string; patron_id: string; support_type: string; description: string; commitment_minor: number; support_date: string; status: string; notes: string; finance_transaction_id: string | null; created_by_name: string }
type Summary = { currency: string; accounts: { id: string; name: string; account_type: string; status: string; balance_minor: number }[]; this_year: { income_minor: number; expense_minor: number }; waiting: number }
type Statement = { member: string; currency: string; lines: { contribution_type_id: string; name: string; frequency: string; amount_minor: number; periods: number; expected_minor: number; paid_minor: number }[] }

const INCOME = ['Dues', 'Levies', 'Donations', 'Patron support', 'Offertory share', 'Event income', 'Booking fees', 'Sales', 'Grants', 'Other income']
const EXPENSE = ['Music and scores', 'Robes and uniforms', 'Instruments and equipment', 'Maintenance and repairs', 'Transport', 'Refreshments', 'Events', 'Welfare support', 'Honoraria', 'Administration', 'Bank charges', 'Other expenses']
const ACCOUNT_TYPES = [{ value: 'cash', label: 'Cash' }, { value: 'bank', label: 'Bank' }, { value: 'mobile_money', label: 'Mobile Money' }, { value: 'other', label: 'Other' }]
const FREQ = ['monthly', 'quarterly', 'annual', 'one_off', 'none']
type Tab = 'entries' | 'accounts' | 'contributions' | 'budgets' | 'support' | 'statement'

export function FinancePage() {
  const { choir, can, access } = useChoir()
  const books = can('finance.view') || can('finance.approve')
  const tabs: { value: Tab; label: string }[] = []
  if (books || can('finance.record')) tabs.push({ value: 'entries', label: 'Entries' })
  if (books || can('finance.manage_budgets')) tabs.push({ value: 'accounts', label: 'Accounts' })
  if (books || can('finance.manage_budgets')) tabs.push({ value: 'contributions', label: 'Contributions' })
  if (can('finance.view') || can('finance.manage_budgets')) tabs.push({ value: 'budgets', label: 'Budgets' })
  if (can('patrons.view_support_records') || can('finance.view')) tabs.push({ value: 'support', label: 'Patron support' })
  if (access.membership_id || can('finance.view')) tabs.push({ value: 'statement', label: access.membership_id ? 'My statement' : 'Statements' })
  const [tab, setTab] = useState<Tab>(tabs[0]?.value ?? 'statement')
  if (!tabs.length) return <EmptyState title="Nothing to show">Finance is open to the choir's finance officers and to members for their own statement.</EmptyState>
  return (
    <>
      <PageHeader eyebrow="Choir" title="Finance" subtitle={`Amounts in ${choir.currency}`} />
      {books && <FinanceSummary />}
      {tabs.length > 1 && <div className="mb-5"><Tabs value={tab} onChange={setTab} tabs={tabs} /></div>}
      {tab === 'entries' && <Entries />}
      {tab === 'accounts' && <Accounts />}
      {tab === 'contributions' && <Contributions />}
      {tab === 'budgets' && <Budgets />}
      {tab === 'support' && <PatronSupport />}
      {tab === 'statement' && <StatementTab />}
    </>
  )
}

function FinanceSummary() {
  const { choir } = useChoir()
  const s = useQuery({ queryKey: ['fin-summary', choir.id], queryFn: () => rpc<Summary>('finance_summary', { p_choir: choir.id }) })
  if (!s.data) return null
  const d = s.data
  return (
    <div className="mb-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
      <Stat label="Income this year" value={fmtMoney(d.this_year.income_minor, d.currency)} />
      <Stat label="Spending this year" value={fmtMoney(d.this_year.expense_minor, d.currency)} />
      <Stat label="Waiting for approval" value={String(d.waiting)} />
      <Stat label="All accounts" value={fmtMoney(d.accounts.filter((a) => a.status === 'active').reduce((n, a) => n + Number(a.balance_minor), 0), d.currency)} />
    </div>
  )
}
const Stat = ({ label, value }: { label: string; value: string }) => (
  <div className="rounded-xl border border-night/10 bg-white p-4"><div className="text-xs font-semibold uppercase tracking-wide text-night/55">{label}</div><div className="mt-1 font-display text-xl font-bold">{value}</div></div>
)

// ---------------------------------------------------------------------------------------- entries

function useFinanceLists() {
  const { choir } = useChoir()
  const accounts = useQuery({ queryKey: ['fin-accounts', choir.id], queryFn: () => rows<Account[]>(supabase.from('finance_accounts').select('*').eq('choir_id', choir.id).order('name')) })
  const ctypes = useQuery({ queryKey: ['fin-ctypes', choir.id], queryFn: () => rows<CType[]>(supabase.from('contribution_types').select('*').eq('choir_id', choir.id).order('name')) })
  return { accounts: accounts.data ?? [], ctypes: ctypes.data ?? [] }
}

function Entries() {
  const { choir, can } = useChoir()
  const { me } = useSession()
  const [filter, setFilter] = useState('all')
  const [open, setOpen] = useState<Entry | null>(null)
  const [adding, setAdding] = useState(false)
  const [exportError, setExportError] = useState<unknown>(null)
  const { accounts } = useFinanceLists()
  const data = useQuery({ queryKey: ['fin-entries', choir.id], queryFn: () => rows<Entry[]>(supabase.from('finance_transactions').select('*').eq('choir_id', choir.id).order('transaction_date', { ascending: false }).order('created_at', { ascending: false }).limit(1000)) })
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const all = data.data!
  const list = all.filter((e) => filter === 'all' || (filter === 'waiting' ? e.status === 'pending_approval' : filter === 'mine' ? e.created_by === me?.profile.id && ['draft', 'returned'].includes(e.status) : e.transaction_type === filter))
  const acc = (id: string | null) => accounts.find((a) => a.id === id)?.name ?? '—'
  const exportCsv = async () => {
    setExportError(null)
    try {
      const r = await rpc<{ denied?: boolean; rows?: Record<string, unknown>[] }>('finance_export', { p_choir: choir.id })
      if (r.denied || !r.rows) throw new Error('You do not have permission to export financial records.')
      const cols = ['number', 'date', 'type', 'category', 'amount', 'currency', 'account', 'method', 'reference', 'payer', 'member', 'description', 'status', 'recorded_by', 'approved_by']
      download(`${choir.slug}-finance-${new Date().toISOString().slice(0, 10)}.csv`, toCsv(r.rows, cols.map((k) => ({ key: k, label: statusLabel(k) }))))
    } catch (e) { setExportError(e) }
  }
  return (
    <>
      <div className="mb-4 flex flex-wrap items-end justify-between gap-3">
        <Select label="Show" value={filter} onChange={(e) => setFilter(e.target.value)} options={[{ value: 'all', label: 'All entries' }, { value: 'waiting', label: 'Waiting for approval' }, { value: 'mine', label: 'My drafts and returned' }, { value: 'income', label: 'Income' }, { value: 'expense', label: 'Expenses' }]} />
        <div className="flex gap-2">
          {can('finance.export') && <Button variant="secondary" onClick={exportCsv}>Export CSV</Button>}
          {can('finance.record') && <Button onClick={() => setAdding(true)}>Record entry</Button>}
        </div>
      </div>
      <ErrorNote error={exportError} className="mb-4" />
      {!list.length ? <EmptyState title="No entries">Entries recorded here need a second officer's approval before they count.</EmptyState> : (
        <Card>
          <Table head={['Entry', 'Date', 'Amount', 'Account', 'Status']}>
            {list.map((e) => (
              <tr key={e.id} className="cursor-pointer hover:bg-paper" onClick={() => setOpen(e)}>
                <Td><span className="font-semibold">{e.number || 'Draft'}</span> {e.entry === 'reversal' && <Badge tone="warn">Reversal</Badge>}<span className="block text-xs text-night/55">{statusLabel(e.transaction_type)} · {e.category}{e.payer_name ? ` · ${e.payer_name}` : ''}</span></Td>
                <Td className="whitespace-nowrap">{fmtDate(e.transaction_date)}</Td>
                <Td className={`whitespace-nowrap font-semibold ${e.transaction_type === 'expense' ? 'text-accent' : ''}`}>{e.transaction_type === 'expense' ? '−' : ''}{fmtMoney(e.amount_minor, e.currency)}</Td>
                <Td>{acc(e.account_id)}</Td>
                <Td>{e.reversed ? <Badge>Reversed</Badge> : <StatusBadge status={e.status} />}</Td>
              </tr>
            ))}
          </Table>
        </Card>
      )}
      <Modal open={adding} onClose={() => setAdding(false)} title="Record entry" wide>{adding && <EntryForm onDone={() => setAdding(false)} />}</Modal>
      <Modal open={!!open} onClose={() => setOpen(null)} title={open?.number || 'Draft entry'} wide>{open && <EntryDetail id={open.id} onClose={() => setOpen(null)} />}</Modal>
    </>
  )
}

function EntryForm({ entry, onDone }: { entry?: Entry; onDone: () => void }) {
  const { choir } = useChoir()
  const qc = useQueryClient()
  const { accounts, ctypes } = useFinanceLists()
  const methods = useQuery({ queryKey: ['fin-methods', choir.id], queryFn: () => rows<{ fin_methods: string[] }>(supabase.from('choirs').select('fin_methods').eq('id', choir.id).single()) })
  const members = useQuery({ queryKey: ['fin-members', choir.id], queryFn: () => rows<{ id: string; full_name: string }[]>(supabase.from('memberships').select('id, full_name').eq('choir_id', choir.id).eq('archived', false).order('full_name')) })
  const patrons = useQuery({ queryKey: ['fin-patrons', choir.id], queryFn: () => rows<{ id: string; display_name: string }[]>(supabase.from('patrons').select('id, display_name').neq('status', 'archived').order('display_name')).catch(() => []) })
  const pledges = useQuery({ queryKey: ['fin-pledges', choir.id], queryFn: () => rows<Support[]>(supabase.from('patron_support').select('*').eq('choir_id', choir.id).eq('status', 'pledged')).catch(() => []) })
  const [f, setF] = useState<Record<string, string>>({
    transaction_type: entry?.transaction_type ?? 'income', category: entry?.category ?? 'Dues', amount: toMajor(entry?.amount_minor), transaction_date: entry?.transaction_date ?? new Date().toISOString().slice(0, 10),
    account_id: entry?.account_id ?? '', payment_method: entry?.payment_method ?? '', reference: entry?.reference ?? '', payer_name: entry?.payer_name ?? '', description: entry?.description ?? '',
    membership_id: entry?.membership_id ?? '', contribution_type_id: entry?.contribution_type_id ?? '', patron_id: entry?.patron_id ?? '', patron_support_id: entry?.patron_support_id ?? '',
  })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))
  const cats = f.transaction_type === 'income' ? INCOME : EXPENSE
  const opt = (list: { id: string; label: string }[], none = 'None') => [{ value: '', label: none }, ...list.map((x) => ({ value: x.id, label: x.label }))]
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const amount = toMinor(f.amount)
      if (!amount) { setError('Enter the amount, for example 150 or 150.50.'); return }
      setBusy(true)
      try {
        const { amount: _a, ...rest } = f
        void _a
        await rpc('finance_entry_save', { p_choir: choir.id, p_id: entry?.id ?? null, p: { ...rest, amount_minor: amount } })
        qc.invalidateQueries({ queryKey: ['fin-entries', choir.id] }); qc.invalidateQueries({ queryKey: ['fin-entry'] })
        onDone()
      } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <Select label="Type" value={f.transaction_type} onChange={(e) => setF((x) => ({ ...x, transaction_type: e.target.value, category: e.target.value === 'income' ? 'Dues' : 'Refreshments', contribution_type_id: '' }))} options={[{ value: 'income', label: 'Income (money in)' }, { value: 'expense', label: 'Expense (money out)' }]} />
        <Select label="Category" value={f.category} onChange={(e) => set('category', e.target.value)} options={cats.map((c) => ({ value: c, label: c }))} />
        <TextInput label={`Amount (${choir.currency})`} inputMode="decimal" required value={f.amount} onChange={(e) => set('amount', e.target.value)} placeholder="0.00" />
        <TextInput label="Date" type="date" required max={new Date().toISOString().slice(0, 10)} value={f.transaction_date} onChange={(e) => set('transaction_date', e.target.value)} />
        <Select label="Account" hint="Can be chosen by the approver if you are not sure." value={f.account_id} onChange={(e) => set('account_id', e.target.value)} options={opt(accounts.filter((a) => a.status === 'active').map((a) => ({ id: a.id, label: a.name })), 'Not chosen yet')} />
        <Select label="Payment method" value={f.payment_method} onChange={(e) => set('payment_method', e.target.value)} options={[{ value: '', label: 'Not stated' }, ...(methods.data?.fin_methods ?? []).map((m) => ({ value: m, label: m }))]} />
        <TextInput label="Reference" hint="Receipt, cheque or transaction number." maxLength={120} value={f.reference} onChange={(e) => set('reference', e.target.value)} />
        <TextInput label={f.transaction_type === 'income' ? 'Received from' : 'Paid to'} maxLength={150} value={f.payer_name} onChange={(e) => set('payer_name', e.target.value)} />
        {f.transaction_type === 'income' && <>
          <Select label="Member (for dues and levies)" value={f.membership_id} onChange={(e) => set('membership_id', e.target.value)} options={opt((members.data ?? []).map((m) => ({ id: m.id, label: m.full_name })))} />
          <Select label="Contribution type" value={f.contribution_type_id} onChange={(e) => set('contribution_type_id', e.target.value)} options={opt(ctypes.filter((c) => c.active).map((c) => ({ id: c.id, label: c.name })))} />
          {!!patrons.data?.length && <Select label="Patron" value={f.patron_id} onChange={(e) => setF((x) => ({ ...x, patron_id: e.target.value, patron_support_id: '' }))} options={opt(patrons.data.map((p) => ({ id: p.id, label: p.display_name })))} />}
          {f.patron_id && !!pledges.data?.filter((s) => s.patron_id === f.patron_id).length && <Select label="Pays this pledge" value={f.patron_support_id} onChange={(e) => set('patron_support_id', e.target.value)} options={opt(pledges.data.filter((s) => s.patron_id === f.patron_id).map((s) => ({ id: s.id, label: `${statusLabel(s.support_type)} ${fmtMoney(s.commitment_minor, choir.currency)} (${fmtDate(s.support_date)})` })))} />}
        </>}
        <TextArea className="sm:col-span-2" label="Description" rows={3} maxLength={1000} value={f.description} onChange={(e) => set('description', e.target.value)} />
      </div>
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save draft</Button></div>
    </form>
  )
}

type Evidence = { id: string; file_name: string; size_bytes: number; uploaded_by_name: string; created_at: string }

function EntryDetail({ id, onClose }: { id: string; onClose: () => void }) {
  const { choir, can } = useChoir()
  const { me } = useSession()
  const qc = useQueryClient()
  const { accounts, ctypes } = useFinanceLists()
  const q = useQuery({ queryKey: ['fin-entry', id], queryFn: () => rows<Entry>(supabase.from('finance_transactions').select('*').eq('id', id).single()) })
  const ev = useQuery({ queryKey: ['fin-evidence', id], queryFn: () => rows<Evidence[]>(supabase.from('finance_evidence').select('*').eq('transaction_id', id).order('created_at')) })
  const [editing, setEditing] = useState(false)
  const [modal, setModal] = useState<'return' | 'reject' | 'reverse' | null>(null)
  const [approveAcc, setApproveAcc] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  if (q.isLoading) return <Loading />
  if (q.error) return <ErrorNote error={q.error} />
  const e = q.data!
  const mine = e.created_by === me?.profile.id
  const reload = () => { qc.invalidateQueries({ queryKey: ['fin-entries', choir.id] }); qc.invalidateQueries({ queryKey: ['fin-entry', id] }); qc.invalidateQueries({ queryKey: ['fin-summary', choir.id] }) }
  const decide = async (action: string, note = '', account: string | null = null) => {
    setBusy(true); setError(null)
    try { await rpc('finance_entry_decide', { p_choir: choir.id, p_id: e.id, p_action: action, p_note: note, p_account: account }); reload() } catch (err) { setError(err); throw err } finally { setBusy(false) }
  }
  const upload = async (file: File) => {
    setError(null); setBusy(true)
    try {
      const path = `fin/${choir.id}/${e.id}/${crypto.randomUUID()}-${file.name.replace(/[^\w.-]+/g, '_').slice(-80)}`
      const { error: up } = await supabase.storage.from('finance-evidence').upload(path, file, { contentType: file.type || undefined, upsert: false })
      if (up) throw new Error(/mime|type/i.test(up.message) ? 'Only PDF and image files (PNG, JPEG, WebP) up to 10 MB.' : up.message)
      await rpc('finance_evidence_add', { p_choir: choir.id, p_id: e.id, p_path: path, p_file_name: file.name })
      qc.invalidateQueries({ queryKey: ['fin-evidence', id] })
    } catch (err) { setError(err) } finally { setBusy(false) }
  }
  const openFile = async (x: Evidence) => {
    setError(null)
    try {
      const r = await rpc<{ bucket: string; path: string; file_name: string }>('finance_evidence_open', { p_choir: choir.id, p_evidence: x.id })
      const { data, error: err } = await supabase.storage.from(r.bucket).createSignedUrl(r.path, 300)
      if (err) throw err
      window.open(data.signedUrl, '_blank', 'noopener')
    } catch (err) { setError(err) }
  }
  if (editing) return <EntryForm entry={e} onDone={() => setEditing(false)} />
  const row = (label: string, value: React.ReactNode) => value ? <div className="grid grid-cols-3 gap-2 py-1.5 text-sm"><dt className="text-night/55">{label}</dt><dd className="col-span-2">{value}</dd></div> : null
  return (
    <div className="flex flex-col gap-4">
      <div className="flex flex-wrap items-center gap-2">
        <span className={`font-display text-2xl font-bold ${e.transaction_type === 'expense' ? 'text-accent' : ''}`}>{e.transaction_type === 'expense' ? '−' : ''}{fmtMoney(e.amount_minor, e.currency)}</span>
        {e.reversed ? <Badge>Reversed</Badge> : <StatusBadge status={e.status} />}
        {e.entry === 'reversal' && <Badge tone="warn">Reversal of {e.reference}</Badge>}
        {e.auto_approved && <Badge>Approved automatically</Badge>}
      </div>
      {e.status === 'returned' && e.review_note && <Notice tone="warn">Returned: {e.review_note}</Notice>}
      {e.status === 'rejected' && e.review_note && <Notice tone="warn">Rejected: {e.review_note}</Notice>}
      <dl className="divide-y divide-night/5">
        {row('Type', `${statusLabel(e.transaction_type)} · ${e.category}`)}
        {row('Date', fmtDate(e.transaction_date))}
        {row('Account', accounts.find((a) => a.id === e.account_id)?.name ?? 'Not chosen yet')}
        {row('Method', e.payment_method)}
        {row('Reference', e.reference)}
        {row(e.transaction_type === 'income' ? 'Received from' : 'Paid to', e.payer_name)}
        {row('Contribution', ctypes.find((c) => c.id === e.contribution_type_id)?.name)}
        {row('Description', e.description)}
        {row('Reversal reason', e.reversal_reason)}
        {row('Source', e.source !== 'finance' ? `${statusLabel(e.source)} ${e.source_ref}` : '')}
        {row('Recorded by', `${e.created_by_name}${e.submitted_at ? ` · submitted ${fmtDateTime(e.submitted_at)}` : ''}`)}
        {row('Decided by', e.approved_at ? `${e.approved_by_name} · ${fmtDateTime(e.approved_at)}` : '')}
      </dl>
      <div>
        <h3 className="mb-2 text-xs font-semibold uppercase tracking-wide text-accent">Evidence</h3>
        {!ev.data?.length ? <p className="text-sm text-night/60">No receipts attached.</p> : (
          <ul className="space-y-1 text-sm">{ev.data.map((x) => <li key={x.id}><button type="button" className="font-semibold text-accent hover:underline" onClick={() => openFile(x)}>{x.file_name}</button> <span className="text-night/55">· {x.uploaded_by_name} · {fmtDate(x.created_at)}</span></li>)}</ul>
        )}
        {can('finance.record') && ['draft', 'returned', 'pending_approval'].includes(e.status) && (
          <label className="mt-2 inline-block cursor-pointer text-sm font-semibold text-accent">+ Attach receipt (PDF or image)
            <input type="file" className="hidden" accept="application/pdf,image/png,image/jpeg,image/webp" onChange={(x) => { const file = x.target.files?.[0]; x.target.value = ''; if (file) upload(file) }} />
          </label>
        )}
      </div>
      <ErrorNote error={error} />
      <div className="flex flex-wrap justify-end gap-2">
        {mine && ['draft', 'returned'].includes(e.status) && e.entry === 'normal' && <Button variant="secondary" onClick={() => setEditing(true)}>Edit</Button>}
        {mine && e.status === 'draft' && !e.number && <Button variant="secondary" busy={busy} onClick={async () => { setError(null); try { await rpc('finance_entry_discard', { p_choir: choir.id, p_id: e.id }); reload(); onClose() } catch (err) { setError(err) } }}>Discard draft</Button>}
        {mine && can('finance.submit') && ['draft', 'returned'].includes(e.status) && <Button busy={busy} onClick={() => decide('submit').catch(() => undefined)}>Submit for approval</Button>}
        {can('finance.approve') && e.status === 'pending_approval' && !mine && <>
          <Button variant="secondary" onClick={() => setModal('return')}>Return</Button>
          <Button variant="danger" onClick={() => setModal('reject')}>Reject</Button>
          {!e.account_id && <Select label="Account" value={approveAcc} onChange={(x) => setApproveAcc(x.target.value)} options={[{ value: '', label: 'Choose account' }, ...accounts.filter((a) => a.status === 'active').map((a) => ({ value: a.id, label: a.name }))]} />}
          <Button busy={busy} disabled={!e.account_id && !approveAcc} onClick={() => decide('approve', '', approveAcc || null).catch(() => undefined)}>Approve</Button>
        </>}
        {can('finance.approve') && e.status === 'pending_approval' && mine && <p className="text-sm text-night/60">You recorded this entry, so another officer must approve it.</p>}
        {can('finance.reverse') && e.status === 'approved' && e.entry === 'normal' && !e.reversed && <Button variant="secondary" onClick={() => setModal('reverse')}>Reverse</Button>}
      </div>
      <ReasonModal open={modal === 'return' || modal === 'reject'} onClose={() => setModal(null)} title={modal === 'return' ? 'Return to the recorder' : 'Reject entry'} confirmLabel={modal === 'return' ? 'Return' : 'Reject'} danger={modal === 'reject'}
        body={modal === 'return' ? 'The recorder can correct it and submit again.' : 'A rejected entry stays on record and never counts.'} onConfirm={(r) => decide(modal!, r)} />
      <ReasonModal open={modal === 'reverse'} onClose={() => setModal(null)} title="Reverse this entry" confirmLabel="Raise reversal" danger
        body="Approved entries are never edited. A linked reversal cancels its effect once another officer approves it." onConfirm={async (r) => { await rpc('finance_entry_reverse', { p_choir: choir.id, p_id: e.id, p_reason: r }); reload() }} />
    </div>
  )
}

// ---------------------------------------------------------------------------------------- accounts

function Accounts() {
  const { choir, can } = useChoir()
  const qc = useQueryClient()
  const data = useQuery({ queryKey: ['fin-accounts', choir.id], queryFn: () => rows<Account[]>(supabase.from('finance_accounts').select('*').eq('choir_id', choir.id).order('name')) })
  const summary = useQuery({ queryKey: ['fin-summary', choir.id], enabled: can('finance.view') || can('finance.approve'), queryFn: () => rpc<Summary>('finance_summary', { p_choir: choir.id }) })
  const settings = useQuery({ queryKey: ['fin-methods', choir.id], queryFn: () => rows<{ fin_methods: string[]; fin_threshold_minor: number }>(supabase.from('choirs').select('fin_methods, fin_threshold_minor').eq('id', choir.id).single()) })
  const [edit, setEdit] = useState<Account | 'new' | null>(null)
  const [setting, setSetting] = useState(false)
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const bal = (id: string) => summary.data?.accounts.find((a) => a.id === id)?.balance_minor
  return (
    <div className="grid gap-6">
      <Card title="Accounts" actions={can('finance.manage_budgets') && <Button size="sm" onClick={() => setEdit('new')}>Add account</Button>}>
        {!data.data!.length ? <p className="text-sm text-night/60">Add the cash box, bank and Mobile Money accounts the choir uses.</p> : (
          <Table head={['Account', 'Type', 'Opening', 'Balance', '']}>
            {data.data!.map((a) => (
              <tr key={a.id}>
                <Td><span className="font-semibold">{a.name}</span>{a.account_ref && <span className="block text-xs text-night/55">{a.account_ref}</span>}</Td>
                <Td>{ACCOUNT_TYPES.find((t) => t.value === a.account_type)?.label} {a.status === 'closed' && <Badge>Closed</Badge>}</Td>
                <Td className="whitespace-nowrap">{fmtMoney(a.opening_balance_minor, choir.currency)}<span className="block text-xs text-night/55">{fmtDate(a.opening_date)}</span></Td>
                <Td className="whitespace-nowrap font-semibold">{bal(a.id) != null ? fmtMoney(bal(a.id)!, choir.currency) : '—'}</Td>
                <Td>{can('finance.manage_budgets') && <Button size="sm" variant="secondary" onClick={() => setEdit(a)}>Edit</Button>}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Card title="Approval rules" actions={can('choirs.manage') && <Button size="sm" variant="secondary" onClick={() => setSetting(true)}>Change</Button>}>
        <p className="text-sm">{!settings.data?.fin_threshold_minor ? 'Every entry needs a second officer to approve it.' : `Entries below ${fmtMoney(settings.data.fin_threshold_minor, choir.currency)} with an account chosen are approved on submission; larger ones need a second officer.`}</p>
        <p className="mt-2 text-sm text-night/65">Payment methods: {settings.data?.fin_methods.join(', ')}</p>
      </Card>
      <Modal open={!!edit} onClose={() => setEdit(null)} title={edit === 'new' ? 'Add account' : 'Edit account'}>{edit && <AccountForm account={edit === 'new' ? undefined : edit} onDone={() => { setEdit(null); qc.invalidateQueries({ queryKey: ['fin-accounts', choir.id] }); qc.invalidateQueries({ queryKey: ['fin-summary', choir.id] }) }} />}</Modal>
      <Modal open={setting} onClose={() => setSetting(false)} title="Approval rules">{setting && settings.data && <SettingsForm current={settings.data} onDone={() => { setSetting(false); qc.invalidateQueries({ queryKey: ['fin-methods', choir.id] }) }} />}</Modal>
    </div>
  )
}

function AccountForm({ account, onDone }: { account?: Account; onDone: () => void }) {
  const { choir } = useChoir()
  const [f, setF] = useState({ name: account?.name ?? '', account_type: account?.account_type ?? 'cash', account_ref: account?.account_ref ?? '', opening: toMajor(account?.opening_balance_minor ?? 0), opening_date: account?.opening_date ?? new Date().toISOString().slice(0, 10), status: account?.status ?? 'active' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const opening = toMinor(f.opening || '0')
      if (opening == null) { setError('Enter the opening balance, for example 0 or 250.00.'); return }
      setBusy(true)
      try { await rpc('finance_account_save', { p_choir: choir.id, p_id: account?.id ?? null, p: { name: f.name, account_type: f.account_type, account_ref: f.account_ref, opening_balance_minor: opening, opening_date: f.opening_date, status: f.status } }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label="Name" required minLength={2} maxLength={100} value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} />
      <Select label="Type" value={f.account_type} onChange={(e) => setF({ ...f, account_type: e.target.value })} options={ACCOUNT_TYPES} />
      <TextInput label="Account number or wallet (optional)" maxLength={100} value={f.account_ref} onChange={(e) => setF({ ...f, account_ref: e.target.value })} />
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label={`Opening balance (${choir.currency})`} inputMode="decimal" value={f.opening} onChange={(e) => setF({ ...f, opening: e.target.value })} />
        <TextInput label="As at" type="date" disabled={!!account} value={f.opening_date} onChange={(e) => setF({ ...f, opening_date: e.target.value })} />
      </div>
      {account && <Select label="Status" value={f.status} onChange={(e) => setF({ ...f, status: e.target.value })} options={[{ value: 'active', label: 'Open' }, { value: 'closed', label: 'Closed' }]} />}
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

function SettingsForm({ current, onDone }: { current: { fin_methods: string[]; fin_threshold_minor: number }; onDone: () => void }) {
  const { choir } = useChoir()
  const [limit, setLimit] = useState(toMajor(current.fin_threshold_minor))
  const [methods, setMethods] = useState(current.fin_methods.join('\n'))
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const n = toMinor(limit || '0')
      if (n == null) { setError('Enter the limit as an amount, or 0.'); return }
      setBusy(true)
      try { await rpc('finance_settings_save', { p_choir: choir.id, p_threshold_minor: n, p_methods: methods.split('\n') }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label={`Approve automatically below (${choir.currency})`} hint="0 means every entry needs a second officer." inputMode="decimal" value={limit} onChange={(e) => setLimit(e.target.value)} />
      <TextArea label="Payment methods (one per line)" rows={5} value={methods} onChange={(e) => setMethods(e.target.value)} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------- contribution types

function Contributions() {
  const { choir, can } = useChoir()
  const qc = useQueryClient()
  const data = useQuery({ queryKey: ['fin-ctypes', choir.id], queryFn: () => rows<CType[]>(supabase.from('contribution_types').select('*').eq('choir_id', choir.id).order('name')) })
  const [edit, setEdit] = useState<CType | 'new' | null>(null)
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  return (
    <Card title="Contribution types" actions={can('finance.manage_budgets') && <Button size="sm" onClick={() => setEdit('new')}>Add</Button>}>
      <p className="mb-3 text-sm text-night/65">Dues and levies members are expected to pay. Members' statements are worked out from these, from the start of the year (or when they joined).</p>
      {!data.data!.length ? <p className="text-sm text-night/60">None yet.</p> : (
        <Table head={['Name', 'Amount', 'How often', 'From', '']}>
          {data.data!.map((c) => (
            <tr key={c.id}>
              <Td><span className="font-semibold">{c.name}</span> {!c.active && <Badge>Off</Badge>}<span className="block text-xs text-night/55">{statusLabel(c.kind)}</span></Td>
              <Td className="whitespace-nowrap">{fmtMoney(c.amount_expected_minor, choir.currency)}</Td>
              <Td>{statusLabel(c.frequency)}</Td>
              <Td className="whitespace-nowrap">{fmtDate(c.applies_from)}</Td>
              <Td>{can('finance.manage_budgets') && <Button size="sm" variant="secondary" onClick={() => setEdit(c)}>Edit</Button>}</Td>
            </tr>
          ))}
        </Table>
      )}
      <Modal open={!!edit} onClose={() => setEdit(null)} title={edit === 'new' ? 'Add contribution type' : 'Edit contribution type'}>{edit && <CTypeForm ctype={edit === 'new' ? undefined : edit} onDone={() => { setEdit(null); qc.invalidateQueries({ queryKey: ['fin-ctypes', choir.id] }) }} />}</Modal>
    </Card>
  )
}

function CTypeForm({ ctype, onDone }: { ctype?: CType; onDone: () => void }) {
  const { choir } = useChoir()
  const [f, setF] = useState({ name: ctype?.name ?? '', kind: ctype?.kind ?? 'dues', amount: toMajor(ctype?.amount_expected_minor ?? 0), frequency: ctype?.frequency ?? 'monthly', applies_from: ctype?.applies_from ?? `${new Date().getFullYear()}-01-01`, description: ctype?.description ?? '', active: ctype?.active ?? true })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const n = toMinor(f.amount || '0')
      if (n == null) { setError('Enter the amount, for example 20 or 20.50.'); return }
      setBusy(true)
      try { await rpc('contribution_type_save', { p_choir: choir.id, p_id: ctype?.id ?? null, p: { ...f, amount_expected_minor: n } }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <TextInput label="Name" required minLength={2} maxLength={100} value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} />
      <div className="grid gap-4 sm:grid-cols-2">
        <Select label="Kind" value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })} options={['dues', 'levy', 'donation', 'other'].map((k) => ({ value: k, label: statusLabel(k) }))} />
        <Select label="How often" value={f.frequency} onChange={(e) => setF({ ...f, frequency: e.target.value })} options={FREQ.map((k) => ({ value: k, label: k === 'none' ? 'No fixed amount' : statusLabel(k) }))} />
        <TextInput label={`Amount expected (${choir.currency})`} inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} />
        <TextInput label="Applies from" type="date" value={f.applies_from} onChange={(e) => setF({ ...f, applies_from: e.target.value })} />
      </div>
      <TextArea label="Description" rows={2} maxLength={500} value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} />
      <Checkbox label="In use" checked={f.active} onChange={(v) => setF({ ...f, active: v })} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------- budgets

function Budgets() {
  const { choir, can } = useChoir()
  const { me } = useSession()
  const qc = useQueryClient()
  const data = useQuery({ queryKey: ['fin-budgets', choir.id], queryFn: () => rows<Budget[]>(supabase.from('budgets').select('*').eq('choir_id', choir.id).order('period_start', { ascending: false })) })
  const [edit, setEdit] = useState<Budget | 'new' | null>(null)
  const [view, setView] = useState<string | null>(null)
  const report = useQuery({ queryKey: ['fin-budget', view], enabled: !!view, queryFn: () => rpc<Budget>('budget_report', { p_choir: choir.id, p_id: view }) })
  const [error, setError] = useState<unknown>(null)
  const act = async (id: string, action: string) => { setError(null); try { await rpc('budget_set_status', { p_choir: choir.id, p_id: id, p_action: action }); qc.invalidateQueries({ queryKey: ['fin-budgets', choir.id] }); qc.invalidateQueries({ queryKey: ['fin-budget', id] }) } catch (e) { setError(e) } }
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  return (
    <Card title="Budgets" actions={can('finance.manage_budgets') && <Button size="sm" onClick={() => setEdit('new')}>New budget</Button>}>
      <ErrorNote error={error} className="mb-3" />
      {!data.data!.length ? <p className="text-sm text-night/60">No budgets yet.</p> : (
        <Table head={['Budget', 'Period', 'Status', '']}>
          {data.data!.map((b) => (
            <tr key={b.id}>
              <Td><button type="button" className="font-semibold hover:text-accent" onClick={() => setView(b.id)}>{b.name}</button><span className="block text-xs text-night/55">Prepared by {b.prepared_by_name}{b.approved_by_name ? ` · approved by ${b.approved_by_name}` : ''}</span></Td>
              <Td className="whitespace-nowrap">{fmtDate(b.period_start)} – {fmtDate(b.period_end)}</Td>
              <Td><StatusBadge status={b.status} /></Td>
              <Td className="whitespace-nowrap">
                {b.status === 'draft' && can('finance.manage_budgets') && <Button size="sm" variant="secondary" onClick={() => setEdit(b)}>Edit</Button>}{' '}
                {b.status === 'draft' && can('finance.approve') && b.prepared_by !== me?.profile.id && <Button size="sm" onClick={() => act(b.id, 'approve')}>Approve</Button>}{' '}
                {b.status !== 'archived' && can('finance.manage_budgets') && <Button size="sm" variant="secondary" onClick={() => act(b.id, 'archive')}>Archive</Button>}
              </Td>
            </tr>
          ))}
        </Table>
      )}
      <Modal open={!!edit} onClose={() => setEdit(null)} title={edit === 'new' ? 'New budget' : 'Edit budget'} wide>{edit && <BudgetForm budget={edit === 'new' ? undefined : edit} onDone={() => { setEdit(null); qc.invalidateQueries({ queryKey: ['fin-budgets', choir.id] }) }} />}</Modal>
      <Modal open={!!view} onClose={() => setView(null)} title={report.data?.name ?? 'Budget'} wide>
        {report.isLoading ? <Loading /> : report.error ? <ErrorNote error={report.error} /> : report.data && (
          <Table head={['Line', 'Budget', 'Actual', 'Used']}>
            {report.data.lines.map((l, i) => (
              <tr key={i}>
                <Td>{l.category}<span className="block text-xs text-night/55">{statusLabel(l.transaction_type)}{l.note ? ` · ${l.note}` : ''}</span></Td>
                <Td className="whitespace-nowrap">{fmtMoney(l.amount_minor, choir.currency)}</Td>
                <Td className="whitespace-nowrap">{fmtMoney(l.actual_minor ?? 0, choir.currency)}</Td>
                <Td>{l.amount_minor ? `${Math.round(((l.actual_minor ?? 0) / l.amount_minor) * 100)}%` : '—'}</Td>
              </tr>
            ))}
          </Table>
        )}
      </Modal>
    </Card>
  )
}

function BudgetForm({ budget, onDone }: { budget?: Budget; onDone: () => void }) {
  const { choir } = useChoir()
  const y = new Date().getFullYear()
  const [f, setF] = useState({ name: budget?.name ?? `Budget ${y}`, period_start: budget?.period_start ?? `${y}-01-01`, period_end: budget?.period_end ?? `${y}-12-31` })
  const [lines, setLines] = useState<{ transaction_type: string; category: string; amount: string; note: string }[]>(
    budget?.lines.map((l) => ({ transaction_type: l.transaction_type, category: l.category, amount: toMajor(l.amount_minor), note: l.note ?? '' })) ?? [{ transaction_type: 'expense', category: 'Music and scores', amount: '', note: '' }])
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const setLine = (i: number, k: string, v: string) => setLines((ls) => ls.map((l, j) => (j === i ? { ...l, [k]: v, ...(k === 'transaction_type' ? { category: v === 'income' ? INCOME[0] : EXPENSE[0] } : {}) } : l)))
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const out = lines.map((l) => ({ transaction_type: l.transaction_type, category: l.category, amount_minor: toMinor(l.amount || '0'), note: l.note }))
      if (out.some((l) => l.amount_minor == null)) { setError('Check the amounts: numbers only, for example 500 or 500.00.'); return }
      setBusy(true)
      try { await rpc('budget_save', { p_choir: choir.id, p_id: budget?.id ?? null, p: { ...f, lines: out } }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <div className="grid gap-4 sm:grid-cols-3">
        <TextInput label="Name" required minLength={2} maxLength={100} value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} />
        <TextInput label="From" type="date" required value={f.period_start} onChange={(e) => setF({ ...f, period_start: e.target.value })} />
        <TextInput label="To" type="date" required value={f.period_end} onChange={(e) => setF({ ...f, period_end: e.target.value })} />
      </div>
      <div className="flex flex-col gap-3">
        {lines.map((l, i) => (
          <div key={i} className="grid items-end gap-2 rounded-lg border border-night/10 p-3 sm:grid-cols-[8rem_1fr_8rem_1fr_auto]">
            <Select label="Type" value={l.transaction_type} onChange={(e) => setLine(i, 'transaction_type', e.target.value)} options={[{ value: 'income', label: 'Income' }, { value: 'expense', label: 'Expense' }]} />
            <Select label="Category" value={l.category} onChange={(e) => setLine(i, 'category', e.target.value)} options={(l.transaction_type === 'income' ? INCOME : EXPENSE).map((c) => ({ value: c, label: c }))} />
            <TextInput label="Amount" inputMode="decimal" value={l.amount} onChange={(e) => setLine(i, 'amount', e.target.value)} />
            <TextInput label="Note" maxLength={200} value={l.note} onChange={(e) => setLine(i, 'note', e.target.value)} />
            <Button size="sm" variant="secondary" onClick={() => setLines((ls) => ls.filter((_, j) => j !== i))}>Remove</Button>
          </div>
        ))}
        <div><Button size="sm" variant="secondary" onClick={() => setLines((ls) => [...ls, { transaction_type: 'expense', category: EXPENSE[0], amount: '', note: '' }])}>Add line</Button></div>
      </div>
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save draft</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------- patron support

function PatronSupport() {
  const { choir, can } = useChoir()
  const qc = useQueryClient()
  const data = useQuery({ queryKey: ['fin-support', choir.id], queryFn: () => rows<Support[]>(supabase.from('patron_support').select('*').eq('choir_id', choir.id).order('support_date', { ascending: false })) })
  const patrons = useQuery({ queryKey: ['fin-patrons', choir.id], queryFn: () => rows<{ id: string; display_name: string }[]>(supabase.from('patrons').select('id, display_name').neq('status', 'archived').order('display_name')).catch(() => []) })
  const [edit, setEdit] = useState<Support | 'new' | null>(null)
  if (data.isLoading) return <Loading />
  if (data.error) return <ErrorNote error={data.error} />
  const name = (id: string) => patrons.data?.find((p) => p.id === id)?.display_name ?? 'Patron'
  return (
    <Card title="Patron support" actions={can('patrons.view_support_records') && <Button size="sm" onClick={() => setEdit('new')}>Record support</Button>}>
      <p className="mb-3 text-sm text-night/65">Pledges and gifts from patrons. A pledge becomes "received" when finance approves the entry that pays it.</p>
      {!data.data!.length ? <p className="text-sm text-night/60">None recorded.</p> : (
        <Table head={['Patron', 'Support', 'Amount', 'Status', '']}>
          {data.data!.map((s) => (
            <tr key={s.id}>
              <Td><span className="font-semibold">{name(s.patron_id)}</span><span className="block text-xs text-night/55">{fmtDate(s.support_date)}</span></Td>
              <Td>{statusLabel(s.support_type)}{s.description && <span className="block text-xs text-night/55">{s.description}</span>}</Td>
              <Td className="whitespace-nowrap">{s.commitment_minor ? fmtMoney(s.commitment_minor, choir.currency) : '—'}</Td>
              <Td><StatusBadge status={s.status} /></Td>
              <Td>{can('patrons.view_support_records') && !s.finance_transaction_id && <Button size="sm" variant="secondary" onClick={() => setEdit(s)}>Edit</Button>}</Td>
            </tr>
          ))}
        </Table>
      )}
      <Modal open={!!edit} onClose={() => setEdit(null)} title={edit === 'new' ? 'Record support' : 'Edit support'}>
        {edit && <SupportForm support={edit === 'new' ? undefined : edit} patrons={patrons.data ?? []} onDone={() => { setEdit(null); qc.invalidateQueries({ queryKey: ['fin-support', choir.id] }) }} />}
      </Modal>
    </Card>
  )
}

function SupportForm({ support, patrons, onDone }: { support?: Support; patrons: { id: string; display_name: string }[]; onDone: () => void }) {
  const { choir } = useChoir()
  const [f, setF] = useState({ patron_id: support?.patron_id ?? '', support_type: support?.support_type ?? 'pledge', description: support?.description ?? '', amount: toMajor(support?.commitment_minor ?? 0), support_date: support?.support_date ?? new Date().toISOString().slice(0, 10), status: support?.status ?? 'pledged', notes: support?.notes ?? '' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setError(null)
      const n = toMinor(f.amount || '0')
      if (n == null) { setError('Enter the amount, or 0 for a gift in kind.'); return }
      setBusy(true)
      try { await rpc('patron_support_save', { p_choir: choir.id, p_id: support?.id ?? null, p: { ...f, commitment_minor: n } }); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <Select label="Patron" required value={f.patron_id} onChange={(e) => setF({ ...f, patron_id: e.target.value })} options={[{ value: '', label: 'Choose' }, ...patrons.map((p) => ({ value: p.id, label: p.display_name }))]} />
      <div className="grid gap-4 sm:grid-cols-2">
        <Select label="Kind" value={f.support_type} onChange={(e) => setF({ ...f, support_type: e.target.value })} options={['pledge', 'donation', 'sponsorship', 'in_kind', 'other'].map((k) => ({ value: k, label: k === 'in_kind' ? 'Gift in kind' : statusLabel(k) }))} />
        <TextInput label={`Amount (${choir.currency})`} inputMode="decimal" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} />
        <TextInput label="Date" type="date" value={f.support_date} onChange={(e) => setF({ ...f, support_date: e.target.value })} />
        <Select label="Status" value={f.status} onChange={(e) => setF({ ...f, status: e.target.value })} options={[{ value: 'pledged', label: 'Pledged' }, { value: 'received', label: 'Received' }, { value: 'cancelled', label: 'Cancelled' }]} />
      </div>
      <TextInput label="What it is" maxLength={500} value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} />
      <TextArea label="Notes" rows={2} maxLength={1000} value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}

// ---------------------------------------------------------------------------------------- statements

function StatementTab() {
  const { choir, can, access } = useChoir()
  const [member, setMember] = useState<string>(access.membership_id ?? '')
  const members = useQuery({ queryKey: ['fin-members', choir.id], enabled: can('finance.view'), queryFn: () => rows<{ id: string; full_name: string }[]>(supabase.from('memberships').select('id, full_name').eq('choir_id', choir.id).eq('archived', false).order('full_name')) })
  return (
    <div className="grid gap-4">
      {can('finance.view') && <Select label="Member" value={member} onChange={(e) => setMember(e.target.value)} options={[{ value: '', label: 'Choose a member' }, ...(members.data ?? []).map((m) => ({ value: m.id, label: m.full_name }))]} />}
      {member ? <StatementCard membershipId={member} /> : <p className="text-sm text-night/60">Choose a member to see what they have paid against what is expected.</p>}
    </div>
  )
}

export function StatementCard({ membershipId }: { membershipId?: string | null }) {
  const { choir } = useChoir()
  const s = useQuery({ queryKey: ['fin-statement', choir.id, membershipId ?? 'me'], queryFn: () => rpc<Statement>('finance_statement', { p_choir: choir.id, p_membership: membershipId ?? null }) })
  if (s.isLoading) return <Loading />
  if (s.error) return <ErrorNote error={s.error} />
  const d = s.data!
  const owing = d.lines.reduce((n, l) => n + Math.max(0, l.expected_minor - l.paid_minor), 0)
  return (
    <Card title={`Statement: ${d.member}`}>
      {!d.lines.length ? <p className="text-sm text-night/60">The choir has no dues or levies set up.</p> : (
        <>
          <Table head={['Contribution', 'Expected so far', 'Paid', 'Balance']}>
            {d.lines.map((l) => (
              <tr key={l.contribution_type_id}>
                <Td>{l.name}<span className="block text-xs text-night/55">{fmtMoney(l.amount_minor, d.currency)} {statusLabel(l.frequency).toLowerCase()} · {l.periods} period{l.periods === 1 ? '' : 's'}</span></Td>
                <Td className="whitespace-nowrap">{fmtMoney(l.expected_minor, d.currency)}</Td>
                <Td className="whitespace-nowrap">{fmtMoney(l.paid_minor, d.currency)}</Td>
                <Td className={`whitespace-nowrap font-semibold ${l.paid_minor < l.expected_minor ? 'text-accent' : ''}`}>{l.paid_minor >= l.expected_minor ? (l.paid_minor > l.expected_minor ? `${fmtMoney(l.paid_minor - l.expected_minor, d.currency)} ahead` : 'Up to date') : `${fmtMoney(l.expected_minor - l.paid_minor, d.currency)} owing`}</Td>
              </tr>
            ))}
          </Table>
          <p className="mt-3 text-sm">{owing ? <>Total owing: <strong>{fmtMoney(owing, d.currency)}</strong></> : 'All contributions are up to date.'} <span className="text-night/55">Only approved payments count.</span></p>
        </>
      )}
    </Card>
  )
}

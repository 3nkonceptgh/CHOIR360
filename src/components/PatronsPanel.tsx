// Patrons directory for a choir (patrons affiliated with it) or an organisation (all of them).
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { rows, rpc } from '../lib/api'
import { download, toCsv } from '../lib/csv'
import { fmtDate, statusLabel } from '../lib/format'
import { supabase } from '../lib/supabase'
import { Badge, Button, Card, Checkbox, EmptyState, ErrorNote, Loading, Modal, Notice, ReasonModal, Select, Table, Td, TextArea, TextInput } from './ui'

type Patron = {
  id: string; organisation_id: string; patron_type: string; display_name: string; email: string; contact_person: string; address_text: string
  preferred_contact_method: string; consent_status: string; consent_source: string; consent_recorded_at: string | null; do_not_contact: boolean
  status: string; archived_reason: string; notes: string; created_at: string
}
type Phone = { patron_id: string; primary_phone: string; alternative_phone: string }
type Affiliation = { id: string; patron_id: string; choir_id: string | null; relationship_category: string; relationship_start: string | null; status: string }
type Match = { id: string; display_name: string; status: string; linked_here: boolean }

const TYPES = ['individual', 'family', 'business', 'institution', 'foundation', 'other']
const CATEGORIES = ['Founding patron', 'Honorary patron', 'Benefactor', 'Sponsor', 'Institutional partner', 'Friend of the choir', 'Other']
const CONSENT = ['not_recorded', 'given', 'other_basis', 'withdrawn']
const METHODS = ['unspecified', 'phone', 'sms', 'whatsapp', 'email', 'none']
const METHOD_LABEL: Record<string, string> = { unspecified: 'Not stated', phone: 'Phone call', sms: 'SMS', whatsapp: 'WhatsApp', email: 'Email', none: 'None' }

export function PatronsPanel({ level, scopeId, perms, choirs = [] }: { level: 'choir' | 'organisation'; scopeId: string; perms: string[]; choirs?: { id: string; name: string }[] }) {
  const can = (k: string) => perms.includes(k)
  const qc = useQueryClient()
  const [q, setQ] = useState('')
  const [showArchived, setShowArchived] = useState(false)
  const [editing, setEditing] = useState<Patron | 'new' | null>(null)
  const [open, setOpen] = useState<Patron | null>(null)
  const [exportError, setExportError] = useState<unknown>(null)
  const key = ['patrons', level, scopeId]
  const data = useQuery({
    queryKey: key,
    queryFn: async () => {
      let affQ = supabase.from('patron_affiliations').select('*').eq('status', 'active')
      affQ = level === 'choir' ? affQ.eq('choir_id', scopeId) : affQ.eq('organisation_id', scopeId)
      const affs = await rows<Affiliation[]>(affQ)
      let pq = supabase.from('patrons').select('*').order('display_name')
      pq = level === 'choir' ? pq.in('id', [...new Set(affs.map((a) => a.patron_id))].concat(['00000000-0000-0000-0000-000000000000'])) : pq.eq('organisation_id', scopeId)
      const patrons = await rows<Patron[]>(pq)
      const phones = can('patrons.view_phone') && patrons.length ? await rows<Phone[]>(supabase.from('patron_phones').select('*').in('patron_id', patrons.map((p) => p.id))) : []
      return { patrons, phones, affs }
    },
  })
  const reload = () => qc.invalidateQueries({ queryKey: key })
  const list = useMemo(() => {
    const t = q.trim().toLowerCase()
    return (data.data?.patrons ?? []).filter((p) => (p.status === 'archived') === showArchived && (!t || [p.display_name, p.contact_person, p.email].some((v) => v.toLowerCase().includes(t))))
  }, [data.data, q, showArchived])
  const phoneOf = (id: string) => data.data?.phones.find((p) => p.patron_id === id)

  const doExport = async (purpose: 'directory' | 'outreach') => {
    setExportError(null)
    try {
      const r = await rpc<{ denied?: boolean; rows: Record<string, unknown>[]; phones: boolean }>('patron_export', { p_level: level, p_scope: scopeId, p_purpose: purpose })
      if (r.denied) throw new Error('Exporting patrons needs its own permission, given deliberately by a Super Administrator.')
      download(`patrons-${purpose}-${new Date().toISOString().slice(0, 10)}.csv`, toCsv(r.rows, [
        { key: 'display_name', label: 'Name' }, { key: 'patron_type', label: 'Type' }, { key: 'contact_person', label: 'Contact person' }, { key: 'email', label: 'Email' },
        ...(r.phones ? [{ key: 'primary_phone', label: 'Phone' }, { key: 'alternative_phone', label: 'Alternative phone' }] : []),
        { key: 'preferred_contact_method', label: 'Preferred contact' }, { key: 'consent_status', label: 'Consent' }, { key: 'do_not_contact', label: 'Do not contact' }, { key: 'address', label: 'Address' },
      ]))
    } catch (e) { setExportError(e) }
  }

  return (
    <>
      <div className="mb-4 flex flex-wrap justify-end gap-2">
        {can('patrons.export') && <><Button variant="secondary" onClick={() => doExport('directory')}>Export directory</Button><Button variant="secondary" onClick={() => doExport('outreach')}>Export contact list</Button></>}
        {can('patrons.create') && <Button onClick={() => setEditing('new')}>Add patron</Button>}
      </div>
      <ErrorNote error={exportError} className="mb-4" />
      <Card>
        <div className="mb-4 grid gap-3 sm:grid-cols-[1fr_auto]">
          <TextInput label="Search" placeholder="Name, contact person or email" value={q} onChange={(e) => setQ(e.target.value)} />
          {can('patrons.archive') && <div className="flex items-end pb-2"><Checkbox label="Show archived" checked={showArchived} onChange={setShowArchived} /></div>}
        </div>
        <ErrorNote error={data.error} />
        {data.isLoading ? <Loading /> : !list.length ? <EmptyState title={data.data?.patrons.length ? (showArchived ? 'No archived patrons match' : 'No patrons match') : 'No patrons yet'}>Patrons are supporters of the choir: people, families, businesses or institutions. They are not members and need no login.</EmptyState> : (
          <Table head={['Patron', 'Type', can('patrons.view_phone') ? 'Phone' : 'Contact', 'Consent', '']}>
            {list.map((p) => (
              <tr key={p.id}>
                <Td><span className="font-semibold">{p.display_name}</span>{p.contact_person && <span className="block text-xs text-night/55">Contact: {p.contact_person}</span>}</Td>
                <Td>{statusLabel(p.patron_type)}</Td>
                <Td className="text-night/70">{can('patrons.view_phone') ? phoneOf(p.id)?.primary_phone || '—' : p.email || '—'}</Td>
                <Td>{statusLabel(p.consent_status)} {p.do_not_contact && <Badge tone="denied">Do not contact</Badge>}</Td>
                <Td className="text-right"><Button size="sm" variant="secondary" onClick={() => setOpen(p)}>Open</Button></Td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Modal open={editing === 'new'} onClose={() => setEditing(null)} title="Add patron" wide>
        {editing === 'new' && <PatronForm level={level} scopeId={scopeId} can={can} onDone={() => { setEditing(null); reload() }} />}
      </Modal>
      <Modal open={!!open} onClose={() => setOpen(null)} title={open?.display_name ?? ''} wide>
        {open && <PatronDetail key={open.id} patron={open} phone={phoneOf(open.id)} affs={(data.data?.affs ?? []).filter((a) => a.patron_id === open.id)}
          level={level} scopeId={scopeId} can={can} choirs={choirs} onChanged={() => { reload(); setOpen(null) }} />}
      </Modal>
    </>
  )
}

function PatronForm({ level, scopeId, can, patron, phone, onDone }: { level: string; scopeId: string; can: (k: string) => boolean; patron?: Patron; phone?: Phone; onDone: () => void }) {
  const [f, setF] = useState<Record<string, string>>({
    display_name: patron?.display_name ?? '', patron_type: patron?.patron_type ?? 'individual', contact_person: patron?.contact_person ?? '', email: patron?.email ?? '',
    primary_phone: phone?.primary_phone ?? '', alternative_phone: phone?.alternative_phone ?? '', address_text: patron?.address_text ?? '', notes: patron?.notes ?? '',
    relationship_category: '', relationship_start: '',
  })
  const [matches, setMatches] = useState<Match[] | null>(null)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const set = (k: string, v: string) => setF((x) => ({ ...x, [k]: v }))
  const phones = can('patrons.view_phone')
  const save = async (confirm = false) => {
    setBusy(true); setError(null)
    try {
      const p: Record<string, string> = { ...f }
      if (!phones) { delete p.primary_phone; delete p.alternative_phone }
      if (patron) { delete p.relationship_category; delete p.relationship_start }
      const r = await rpc<{ created: boolean; matches?: Match[] }>('patron_save', { p_level: level, p_scope: scopeId, p_id: patron?.id ?? null, p, p_confirm_duplicate: confirm })
      if (r.matches) return setMatches(r.matches)
      onDone()
    } catch (e) { setError(e) } finally { setBusy(false) }
  }
  return (
    <form className="flex flex-col gap-4" onSubmit={(e) => { e.preventDefault(); save(false) }}>
      <div className="grid gap-4 sm:grid-cols-2">
        <TextInput label="Name" required minLength={2} maxLength={150} value={f.display_name} onChange={(e) => set('display_name', e.target.value)} />
        <Select label="Type" value={f.patron_type} onChange={(e) => set('patron_type', e.target.value)} options={TYPES.map((t) => ({ value: t, label: statusLabel(t) }))} />
        <TextInput label="Contact person" maxLength={120} value={f.contact_person} onChange={(e) => set('contact_person', e.target.value)} hint="For a business or institution." />
        <TextInput label="Email" type="email" maxLength={150} value={f.email} onChange={(e) => set('email', e.target.value)} />
        {phones && <><TextInput label="Phone" maxLength={40} value={f.primary_phone} onChange={(e) => set('primary_phone', e.target.value)} /><TextInput label="Alternative phone" maxLength={40} value={f.alternative_phone} onChange={(e) => set('alternative_phone', e.target.value)} /></>}
        <TextArea className="sm:col-span-2" label="Address" rows={2} maxLength={500} value={f.address_text} onChange={(e) => set('address_text', e.target.value)} />
        {!patron && <>
          <Select label="Relationship" value={f.relationship_category} onChange={(e) => set('relationship_category', e.target.value)} options={[{ value: '', label: 'Not stated' }, ...CATEGORIES.map((c) => ({ value: c, label: c }))]} />
          <TextInput label="Supporting since (optional)" type="date" value={f.relationship_start} onChange={(e) => set('relationship_start', e.target.value)} />
        </>}
        <TextArea className="sm:col-span-2" label="Notes (administrative only)" maxLength={2000} value={f.notes} onChange={(e) => set('notes', e.target.value)} hint="No sensitive personal information here." />
      </div>
      {matches && (
        <Notice tone="warn">
          The organisation may already have this patron:
          <ul className="mt-2 space-y-2">
            {matches.map((m) => (
              <li key={m.id} className="flex flex-wrap items-center gap-2">
                <strong>{m.display_name}</strong>
                {m.linked_here ? <span className="text-xs">(already in this directory)</span> : level === 'choir' && can('patrons.manage_affiliations') && (
                  <Button size="sm" variant="secondary" busy={busy} onClick={async () => {
                    setBusy(true); setError(null)
                    try { await rpc('patron_link', { p_choir: scopeId, p_patron: m.id, p_name: f.display_name, p_phone: f.primary_phone, p_category: f.relationship_category }); onDone() }
                    catch (e) { setError(e) } finally { setBusy(false) }
                  }}>Link this one</Button>
                )}
              </li>
            ))}
          </ul>
          <div className="mt-3 flex gap-2"><Button size="sm" variant="secondary" onClick={() => setMatches(null)}>Go back</Button><Button size="sm" busy={busy} onClick={() => save(true)}>Add as a new patron</Button></div>
        </Notice>
      )}
      <ErrorNote error={error} />
      {!matches && <div className="flex justify-end"><Button type="submit" busy={busy}>{patron ? 'Save' : 'Add patron'}</Button></div>}
    </form>
  )
}

function PatronDetail({ patron, phone, affs, level, scopeId, can, choirs, onChanged }: {
  patron: Patron; phone?: Phone; affs: Affiliation[]; level: 'choir' | 'organisation'; scopeId: string; can: (k: string) => boolean; choirs: { id: string; name: string }[]; onChanged: () => void
}) {
  const [mode, setMode] = useState<'view' | 'edit' | 'consent'>('view')
  const [archiving, setArchiving] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [target, setTarget] = useState('')
  const [category, setCategory] = useState('')
  const choirName = (id: string | null) => (id ? choirs.find((c) => c.id === id)?.name ?? 'A choir' : 'The organisation')
  if (mode === 'edit') return <PatronForm level={level} scopeId={scopeId} can={can} patron={patron} phone={phone} onDone={onChanged} />
  if (mode === 'consent') return <ConsentForm patron={patron} level={level} scopeId={scopeId} onDone={onChanged} />
  return (
    <div className="flex flex-col gap-5">
      {patron.status === 'archived' && <Notice tone="warn">Archived{patron.archived_reason ? `: ${patron.archived_reason}` : ''}.</Notice>}
      <dl className="grid grid-cols-[auto_1fr] gap-x-6 gap-y-2 text-sm">
        <dt className="text-night/60">Type</dt><dd>{statusLabel(patron.patron_type)}</dd>
        <dt className="text-night/60">Contact person</dt><dd>{patron.contact_person || '—'}</dd>
        <dt className="text-night/60">Email</dt><dd>{patron.email || '—'}</dd>
        {can('patrons.view_phone') && <><dt className="text-night/60">Phone</dt><dd>{[phone?.primary_phone, phone?.alternative_phone].filter(Boolean).join(' · ') || '—'}</dd></>}
        <dt className="text-night/60">Address</dt><dd className="whitespace-pre-line">{patron.address_text || '—'}</dd>
        <dt className="text-night/60">Preferred contact</dt><dd>{METHOD_LABEL[patron.preferred_contact_method]}</dd>
        <dt className="text-night/60">Consent</dt><dd>{statusLabel(patron.consent_status)}{patron.consent_source ? ` (${patron.consent_source})` : ''}{patron.consent_recorded_at ? `, recorded ${fmtDate(patron.consent_recorded_at)}` : ''} {patron.do_not_contact && <Badge tone="denied">Do not contact</Badge>}</dd>
        <dt className="text-night/60">Notes</dt><dd className="whitespace-pre-line">{patron.notes || '—'}</dd>
        <dt className="text-night/60">Supports</dt>
        <dd>
          <ul className="space-y-1">
            {affs.map((a) => (
              <li key={a.id} className="flex flex-wrap items-center gap-2">
                {choirName(a.choir_id)}{a.relationship_category && ` · ${a.relationship_category}`}{a.relationship_start && ` · since ${fmtDate(a.relationship_start)}`}
                {can('patrons.manage_affiliations') && (level === 'organisation' || a.choir_id === scopeId) && (
                  <button type="button" className="text-xs text-accent underline" onClick={async () => {
                    if (!confirm('End this relationship? It stays in the history.')) return
                    try { await rpc('patron_unaffiliate', { p_level: level, p_scope: scopeId, p_affiliation: a.id, p_end: null }); onChanged() } catch (e) { setError(e) }
                  }}>End</button>
                )}
              </li>
            ))}
          </ul>
        </dd>
      </dl>
      {level === 'organisation' && can('patrons.manage_affiliations') && patron.status !== 'archived' && (
        <div className="grid gap-2 rounded-lg border border-night/10 p-3 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
          <Select label="Link to" value={target} onChange={(e) => setTarget(e.target.value)} options={[{ value: '', label: 'The organisation itself' }, ...choirs.map((c) => ({ value: c.id, label: c.name }))]} />
          <Select label="Relationship" value={category} onChange={(e) => setCategory(e.target.value)} options={[{ value: '', label: 'Not stated' }, ...CATEGORIES.map((c) => ({ value: c, label: c }))]} />
          <Button variant="secondary" onClick={async () => { try { await rpc('patron_affiliate', { p_level: level, p_scope: scopeId, p_patron: patron.id, p_target_choir: target || null, p_category: category, p_start: null }); onChanged() } catch (e) { setError(e) } }}>Link</Button>
        </div>
      )}
      <ErrorNote error={error} />
      <div className="flex flex-wrap justify-end gap-2">
        {can('patrons.archive') && <Button variant="ghost" onClick={() => setArchiving(true)}>{patron.status === 'archived' ? 'Restore' : 'Archive'}</Button>}
        {can('patrons.manage_consent') && patron.status !== 'archived' && <Button variant="secondary" onClick={() => setMode('consent')}>Consent and contact</Button>}
        {can('patrons.edit') && patron.status !== 'archived' && <Button onClick={() => setMode('edit')}>Edit</Button>}
      </div>
      <ReasonModal open={archiving} onClose={() => setArchiving(false)} title={patron.status === 'archived' ? 'Restore patron' : 'Archive patron'} confirmLabel={patron.status === 'archived' ? 'Restore' : 'Archive'}
        danger={patron.status !== 'archived'} requireReason={patron.status !== 'archived'}
        onConfirm={async (reason) => { await rpc('patron_archive', { p_level: level, p_scope: scopeId, p_patron: patron.id, p_archived: patron.status !== 'archived', p_reason: reason }); onChanged() }} />
    </div>
  )
}

function ConsentForm({ patron, level, scopeId, onDone }: { patron: Patron; level: string; scopeId: string; onDone: () => void }) {
  const [status, setStatus] = useState(patron.consent_status)
  const [source, setSource] = useState(patron.consent_source)
  const [method, setMethod] = useState(patron.preferred_contact_method)
  const [dnc, setDnc] = useState(patron.do_not_contact)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form className="flex flex-col gap-4" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await rpc('patron_set_consent', { p_level: level, p_scope: scopeId, p_patron: patron.id, p: { consent_status: status, consent_source: source, preferred_contact_method: method, do_not_contact: dnc } }); onDone() }
      catch (err) { setError(err) } finally { setBusy(false) }
    }}>
      <Select label="Consent to be contacted" value={status} onChange={(e) => setStatus(e.target.value)} options={CONSENT.map((c) => ({ value: c, label: statusLabel(c) }))} />
      <TextInput label="How consent was given" maxLength={300} value={source} onChange={(e) => setSource(e.target.value)} placeholder='e.g. "Signed form, March 2026"' />
      <Select label="Preferred way to contact" value={method} onChange={(e) => setMethod(e.target.value)} options={METHODS.map((c) => ({ value: c, label: METHOD_LABEL[c] }))} />
      <Checkbox label="Do not contact" hint="Left out of every contact list. Withdrawn consent always sets this." checked={dnc || status === 'withdrawn'} onChange={setDnc} />
      <ErrorNote error={error} />
      <div className="flex justify-end"><Button type="submit" busy={busy}>Save</Button></div>
    </form>
  )
}


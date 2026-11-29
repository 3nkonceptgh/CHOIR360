// Small UI kit in the "Rubric" style: paper background, night-indigo ink, rubric-red accent,
// brass rules. Every control is keyboard reachable and labelled.
import { useEffect, useId, useRef, useState, type ButtonHTMLAttributes, type InputHTMLAttributes, type ReactNode, type SelectHTMLAttributes, type TextareaHTMLAttributes } from 'react'
import { statusLabel } from '../lib/format'

const cx = (...c: (string | false | null | undefined)[]) => c.filter(Boolean).join(' ')

type BtnProps = ButtonHTMLAttributes<HTMLButtonElement> & { variant?: 'primary' | 'secondary' | 'ghost' | 'danger'; busy?: boolean; size?: 'sm' | 'md' }
export function Button({ variant = 'primary', busy, size = 'md', className, children, disabled, ...rest }: BtnProps) {
  const styles = {
    primary: 'bg-night text-paper hover:bg-night/90',
    secondary: 'border border-night/20 bg-white text-night hover:border-night/40',
    ghost: 'text-night hover:bg-night/5',
    danger: 'bg-accent text-white hover:bg-accent/90',
  }[variant]
  return (
    <button
      type="button"
      {...rest}
      disabled={disabled || busy}
      className={cx(
        'inline-flex items-center justify-center gap-2 rounded-lg font-semibold transition focus:outline-none focus-visible:ring-2 focus-visible:ring-accent/50 disabled:cursor-not-allowed disabled:opacity-50',
        size === 'sm' ? 'px-3 py-1.5 text-sm' : 'px-4 py-2 text-sm',
        styles,
        className,
      )}
    >
      {busy && <Spinner small />}
      {children}
    </button>
  )
}

export function Spinner({ small }: { small?: boolean }) {
  return <span aria-hidden className={cx('inline-block animate-spin rounded-full border-2 border-current border-t-transparent', small ? 'h-3.5 w-3.5' : 'h-6 w-6')} />
}

export function Loading({ label = 'Loading' }: { label?: string }) {
  return (
    <div className="flex items-center gap-3 py-10 text-night/60" role="status">
      <Spinner /> <span>{label}…</span>
    </div>
  )
}

export function ErrorNote({ error, className }: { error: unknown; className?: string }) {
  if (!error) return null
  const msg = error instanceof Error ? error.message : String(error)
  return (
    <div role="alert" className={cx('rounded-lg border border-accent/30 bg-accent/5 px-3 py-2 text-sm text-accent', className)}>
      {msg}
    </div>
  )
}

export function Notice({ children, tone = 'info' }: { children: ReactNode; tone?: 'info' | 'success' | 'warn' }) {
  const t = { info: 'border-night/15 bg-white', success: 'border-green-300 bg-green-50 text-green-900', warn: 'border-amber-300 bg-amber-50 text-amber-900' }[tone]
  return <div className={cx('rounded-lg border px-4 py-3 text-sm', t)}>{children}</div>
}

type FieldProps = { label: string; hint?: ReactNode; children: (id: string) => ReactNode; className?: string }
export function Field({ label, hint, children, className }: FieldProps) {
  const id = useId()
  return (
    <div className={cx('flex flex-col gap-1', className)}>
      <label htmlFor={id} className="text-sm font-semibold text-night">
        {label}
      </label>
      {children(id)}
      {hint && <p className="text-xs text-night/60">{hint}</p>}
    </div>
  )
}

const inputCls =
  'w-full rounded-lg border border-night/20 bg-white px-3 py-2 text-sm text-night placeholder:text-night/40 focus:border-night/50 focus:outline-none focus:ring-2 focus:ring-accent/20 disabled:bg-night/5'

export function TextInput({ label, hint, className, ...rest }: InputHTMLAttributes<HTMLInputElement> & { label: string; hint?: ReactNode }) {
  return <Field label={label} hint={hint} className={className}>{(id) => <input id={id} className={inputCls} {...rest} />}</Field>
}

export function TextArea({ label, hint, className, ...rest }: TextareaHTMLAttributes<HTMLTextAreaElement> & { label: string; hint?: ReactNode }) {
  return <Field label={label} hint={hint} className={className}>{(id) => <textarea id={id} rows={3} className={inputCls} {...rest} />}</Field>
}

export function Select({ label, hint, className, options, ...rest }: SelectHTMLAttributes<HTMLSelectElement> & { label: string; hint?: ReactNode; options: { value: string; label: string }[] }) {
  return (
    <Field label={label} hint={hint} className={className}>
      {(id) => (
        <select id={id} className={inputCls} {...rest}>
          {options.map((o) => (
            <option key={o.value} value={o.value}>
              {o.label}
            </option>
          ))}
        </select>
      )}
    </Field>
  )
}

export function Checkbox({ label, hint, checked, onChange, disabled }: { label: ReactNode; hint?: ReactNode; checked: boolean; onChange: (v: boolean) => void; disabled?: boolean }) {
  const id = useId()
  return (
    <div className="flex items-start gap-2">
      <input id={id} type="checkbox" className="mt-0.5 h-4 w-4 accent-night" checked={checked} disabled={disabled} onChange={(e) => onChange(e.target.checked)} />
      <label htmlFor={id} className={cx('text-sm', disabled && 'text-night/50')}>
        {label}
        {hint && <span className="block text-xs text-night/55">{hint}</span>}
      </label>
    </div>
  )
}

export function Card({ children, className, title, actions }: { children: ReactNode; className?: string; title?: ReactNode; actions?: ReactNode }) {
  return (
    <section className={cx('rounded-xl border border-night/10 bg-white p-5 shadow-sm', className)}>
      {(title || actions) && (
        <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
          {title && <h2 className="font-display text-lg font-semibold">{title}</h2>}
          {actions}
        </div>
      )}
      {children}
    </section>
  )
}

export function PageHeader({ title, subtitle, actions, eyebrow }: { title: ReactNode; subtitle?: ReactNode; actions?: ReactNode; eyebrow?: ReactNode }) {
  return (
    <header className="mb-6 flex flex-wrap items-end justify-between gap-4">
      <div>
        {eyebrow && <p className="text-xs font-semibold uppercase tracking-widest text-accent">{eyebrow}</p>}
        <h1 className="font-display text-3xl font-bold text-night">{title}</h1>
        <div className="mt-2 h-px w-16 bg-brass" />
        {subtitle && <p className="mt-3 max-w-2xl text-night/70">{subtitle}</p>}
      </div>
      {actions && <div className="flex flex-wrap gap-2">{actions}</div>}
    </header>
  )
}

const STATUS_TONES: Record<string, string> = {
  active: 'bg-green-100 text-green-800',
  suspended: 'bg-amber-100 text-amber-900',
  archived: 'bg-night/10 text-night/70',
  inactive: 'bg-night/10 text-night/70',
  revoked: 'bg-night/10 text-night/60',
  denied: 'bg-accent/10 text-accent',
  success: 'bg-green-100 text-green-800',
}
export function Badge({ children, tone }: { children: ReactNode; tone?: string }) {
  const t = tone && STATUS_TONES[tone] ? STATUS_TONES[tone] : 'bg-night/5 text-night/80'
  return <span className={cx('inline-flex items-center rounded-full px-2.5 py-0.5 text-xs font-semibold', t)}>{children}</span>
}
export const StatusBadge = ({ status }: { status: string }) => <Badge tone={status}>{statusLabel(status)}</Badge>

export function EmptyState({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="rounded-xl border border-dashed border-night/20 px-6 py-10 text-center">
      <p className="font-display text-lg font-semibold">{title}</p>
      {children && <div className="mx-auto mt-2 max-w-md text-sm text-night/65">{children}</div>}
    </div>
  )
}

export function Modal({ open, onClose, title, children, wide }: { open: boolean; onClose: () => void; title: string; children: ReactNode; wide?: boolean }) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const d = ref.current
    if (!d) return
    if (open && !d.open) d.showModal()
    if (!open && d.open) d.close()
  }, [open])
  return (
    <dialog
      ref={ref}
      // A dialog opened from inside this one closes too; its events bubble through React,
      // so only react to events from this dialog itself.
      onClose={(e) => {
        if (e.target === e.currentTarget) onClose()
      }}
      onCancel={(e) => {
        if (e.target !== e.currentTarget) return
        e.preventDefault()
        onClose()
      }}
      className={cx('m-auto w-[calc(100%-2rem)] rounded-xl bg-paper p-0 text-night shadow-2xl backdrop:bg-night/50', wide ? 'max-w-3xl' : 'max-w-lg')}
    >
      {open && (
        <div className="p-6">
          <div className="mb-4 flex items-start justify-between gap-4">
            <h2 className="font-display text-xl font-semibold">{title}</h2>
            <button type="button" onClick={onClose} className="rounded p-1 text-night/60 hover:bg-night/5" aria-label="Close">
              ✕
            </button>
          </div>
          {children}
        </div>
      )}
    </dialog>
  )
}

/** Table on wide screens; on phones each row stacks, with its column names as labels. */
export function Table({ head, children }: { head: ReactNode[]; children: ReactNode }) {
  const id = `t${useId().replace(/[^a-zA-Z0-9]/g, '')}`
  const labels = head
    .map((h, i) => (i > 0 && typeof h === 'string' && h ? `#${id} td:nth-child(${i + 1}):not(:empty)::before{content:${JSON.stringify(`${h}: `)}}` : ''))
    .join('')
  return (
    <div className="-mx-5 overflow-x-auto px-5">
      <style>{`@media (max-width:639px){#${id},#${id} tbody,#${id} tr,#${id} td{display:block}#${id} tr{padding:.75rem 0}#${id} td{padding:.15rem 0;text-align:left;white-space:normal}#${id} td:last-child{margin-top:.35rem}#${id} td::before{font-size:.7rem;font-weight:600;text-transform:uppercase;letter-spacing:.04em;opacity:.55}${labels}}`}</style>
      <table id={id} className="w-full text-left text-sm sm:min-w-[560px]">
        <thead className="max-sm:hidden">
          <tr className="border-b border-night/10 text-xs uppercase tracking-wide text-night/55">
            {head.map((h, i) => (
              <th key={i} className="py-2 pr-4 font-semibold">
                {h}
              </th>
            ))}
          </tr>
        </thead>
        <tbody className="divide-y divide-night/5">{children}</tbody>
      </table>
    </div>
  )
}
export const Td = ({ children, className }: { children?: ReactNode; className?: string }) => <td className={cx('py-2.5 pr-4 align-top', className)}>{children}</td>

export function Tabs<T extends string>({ value, onChange, tabs }: { value: T; onChange: (v: T) => void; tabs: { value: T; label: string }[] }) {
  return (
    <div role="tablist" className="mb-5 flex max-w-full gap-1 overflow-x-auto overflow-y-hidden border-b border-night/10">
      {tabs.map((t) => (
        <button
          key={t.value}
          type="button"
          role="tab"
          aria-selected={value === t.value}
          onClick={() => onChange(t.value)}
          className={cx('-mb-px shrink-0 whitespace-nowrap border-b-2 px-4 py-2 text-sm font-semibold', value === t.value ? 'border-accent text-night' : 'border-transparent text-night/55 hover:text-night')}
        >
          {t.label}
        </button>
      ))}
    </div>
  )
}

/** A modal asking for a reason before a consequential action. */
export function ReasonModal({
  open, onClose, title, body, confirmLabel, danger, requireReason = true, onConfirm,
}: {
  open: boolean; onClose: () => void; title: string; body?: ReactNode; confirmLabel: string; danger?: boolean; requireReason?: boolean
  onConfirm: (reason: string) => Promise<unknown>
}) {
  return (
    <Modal open={open} onClose={onClose} title={title}>
      <ReasonForm key={String(open)} body={body} confirmLabel={confirmLabel} danger={danger} requireReason={requireReason} onConfirm={onConfirm} onClose={onClose} />
    </Modal>
  )
}
function ReasonForm({ body, confirmLabel, danger, requireReason, onConfirm, onClose }: { body?: ReactNode; confirmLabel: string; danger?: boolean; requireReason: boolean; onConfirm: (r: string) => Promise<unknown>; onClose: () => void }) {
  const [reason, setReason] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<unknown>(null)
  return (
    <form
      className="flex flex-col gap-4"
      onSubmit={async (e) => {
        e.preventDefault()
        setBusy(true)
        setError(null)
        try {
          await onConfirm(reason.trim())
          onClose()
        } catch (err) {
          setError(err)
        } finally {
          setBusy(false)
        }
      }}
    >
      {body && <div className="text-sm text-night/75">{body}</div>}
      <TextArea label={requireReason ? 'Reason' : 'Reason (optional)'} value={reason} onChange={(e) => setReason(e.target.value)} required={requireReason} minLength={requireReason ? 3 : 0} maxLength={500} />
      <ErrorNote error={error} />
      <div className="flex justify-end gap-2">
        <Button variant="secondary" onClick={onClose}>
          Cancel
        </Button>
        <Button type="submit" variant={danger ? 'danger' : 'primary'} busy={busy}>
          {confirmLabel}
        </Button>
      </div>
    </form>
  )
}


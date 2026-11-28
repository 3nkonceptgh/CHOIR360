// CSV in and out. Files open directly in Excel (UTF-8 with a byte-order mark).

const cell = (v: unknown) => {
  const s = v === null || v === undefined ? '' : String(v)
  // Guard against spreadsheet formula injection.
  const safe = /^[=+\-@\t\r]/.test(s) ? `'${s}` : s
  return /[",\n\r]/.test(safe) ? `"${safe.replace(/"/g, '""')}"` : safe
}

export function toCsv(rows: Record<string, unknown>[], columns: { key: string; label: string }[]) {
  const lines = [columns.map((c) => cell(c.label)).join(',')]
  for (const r of rows) lines.push(columns.map((c) => cell(r[c.key])).join(','))
  return '﻿' + lines.join('\r\n')
}

export function download(filename: string, text: string, type = 'text/csv;charset=utf-8') {
  const url = URL.createObjectURL(new Blob([text], { type }))
  const a = document.createElement('a')
  a.href = url
  a.download = filename
  document.body.append(a)
  a.click()
  a.remove()
  setTimeout(() => URL.revokeObjectURL(url), 1000)
}

/** Parses CSV text (quoted fields, commas or semicolons, CRLF or LF) into rows of strings. */
export function parseCsv(text: string): string[][] {
  const src = text.replace(/^﻿/, '')
  const firstLine = src.split(/\r?\n/, 1)[0] ?? ''
  const sep = (firstLine.match(/;/g)?.length ?? 0) > (firstLine.match(/,/g)?.length ?? 0) ? ';' : ','
  const rows: string[][] = []
  let row: string[] = []
  let field = ''
  let quoted = false
  for (let i = 0; i < src.length; i++) {
    const ch = src[i]
    if (quoted) {
      if (ch === '"' && src[i + 1] === '"') {
        field += '"'
        i++
      } else if (ch === '"') quoted = false
      else field += ch
    } else if (ch === '"') quoted = true
    else if (ch === sep) {
      row.push(field)
      field = ''
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && src[i + 1] === '\n') i++
      row.push(field)
      if (row.some((f) => f.trim() !== '')) rows.push(row)
      row = []
      field = ''
    } else field += ch
  }
  row.push(field)
  if (row.some((f) => f.trim() !== '')) rows.push(row)
  return rows
}

const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']

/** "" when empty, YYYY-MM-DD when understood (day first: 3/4/2024 is 3 April), else null. */
export function normDate(raw: string): string | null {
  const s = raw.trim()
  if (!s) return ''
  let y = 0, m = 0, d = 0
  let t = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/)
  if (t) [y, m, d] = [+t[1], +t[2], +t[3]]
  else if ((t = s.match(/^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2,4})$/))) [d, m, y] = [+t[1], +t[2], +t[3]]
  else if ((t = s.match(/^(\d{1,2})[ -]([A-Za-z]{3,})[ -,]*(\d{4})$/))) [d, m, y] = [+t[1], MONTHS.indexOf(t[2].slice(0, 3).toLowerCase()) + 1, +t[3]]
  else return null
  if (y < 100) y += y > 30 ? 1900 : 2000
  const dt = new Date(Date.UTC(y, m - 1, d))
  if (!m || dt.getUTCMonth() !== m - 1 || dt.getUTCDate() !== d) return null
  return `${y}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`
}

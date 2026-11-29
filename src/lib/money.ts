// Money is stored in whole minor units (pesewas, cents). These convert for display and entry.

/** "GHS 1,250.00" from 125000. */
export function fmtMoney(minor: number | string | null | undefined, currency = 'GHS') {
  const n = Number(minor ?? 0) / 100
  return `${currency} ${n.toLocaleString('en-GB', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
}

/** 125000 from "1,250" or "1250.00"; null when not a valid amount. */
export function toMinor(v: string): number | null {
  const s = v.replace(/,/g, '').trim()
  if (!/^\d+(\.\d{1,2})?$/.test(s)) return null
  return Math.round(parseFloat(s) * 100)
}

/** "1250.00" from 125000, for an input box. */
export const toMajor = (minor: number | null | undefined) => (minor == null ? '' : (Number(minor) / 100).toFixed(2))

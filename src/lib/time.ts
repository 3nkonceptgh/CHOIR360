// Showing stored UTC times in a choir's own timezone (the browser's own timezone never matters).

const parts = (iso: string, tz: string) => {
  const p = new Intl.DateTimeFormat('en-GB', { timeZone: tz, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hourCycle: 'h23', weekday: 'short' })
    .formatToParts(new Date(iso))
  const get = (t: string) => p.find((x) => x.type === t)?.value ?? ''
  return { y: get('year'), m: get('month'), d: get('day'), hh: get('hour'), mm: get('minute'), wd: get('weekday') }
}

/** {date: 'YYYY-MM-DD', time: 'HH:MM'} of a moment, in that timezone. */
export function inTz(iso: string, tz: string) {
  const x = parts(iso, tz)
  return { date: `${x.y}-${x.m}-${x.d}`, time: `${x.hh}:${x.mm}`, weekday: x.wd }
}

const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec']
const LONG = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December']

/** "Thu 4 Dec 2026" from 'YYYY-MM-DD'. */
export function dayLabel(date: string) {
  const d = new Date(`${date}T12:00:00Z`)
  return `${['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][d.getUTCDay()]} ${d.getUTCDate()} ${MONTHS[d.getUTCMonth()]} ${d.getUTCFullYear()}`
}

export const monthLabel = (ym: string) => `${LONG[Number(ym.slice(5, 7)) - 1]} ${ym.slice(0, 4)}`

export function addMonths(ym: string, n: number) {
  const d = new Date(Date.UTC(Number(ym.slice(0, 4)), Number(ym.slice(5, 7)) - 1 + n, 1))
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}`
}

/** "Thu 4 Dec 2026, 18:00–20:00" in the event's timezone. */
export function whenLabel(starts: string, ends: string, tz: string) {
  const a = inTz(starts, tz), b = inTz(ends, tz)
  return a.date === b.date ? `${dayLabel(a.date)}, ${a.time}–${b.time}` : `${dayLabel(a.date)} ${a.time} – ${dayLabel(b.date)} ${b.time}`
}

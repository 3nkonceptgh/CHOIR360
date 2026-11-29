// Private calendar link: GET /calendar/<token> -> iCalendar (.ics) for Google Calendar,
// Outlook or a phone. The calendar app cannot sign in, so the database function
// calendar_feed_events checks the token (hashed), and that its owner is still active and still
// in the choir, and returns only what they see in the app's calendar.
type Config = { path: string }

const esc = (v: unknown) => String(v ?? '').replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,').replace(/\r?\n/g, '\\n')
const stamp = (iso: string) => new Date(iso).toISOString().replace(/[-:]/g, '').replace(/\.\d+/, '')
const enc = new TextEncoder()

/** Lines longer than 75 octets are folded, as the iCalendar standard requires. */
function fold(line: string) {
  const out: string[] = []
  let rest = line
  while (enc.encode(rest).length > 74) {
    let n = 74
    while (enc.encode(rest.slice(0, n)).length > 74) n--
    out.push(rest.slice(0, n))
    rest = ' ' + rest.slice(n)
  }
  out.push(rest)
  return out.join('\r\n')
}

const gone = () =>
  new Response('This calendar link is no longer active. Make a new one in CHOIR360 on the choir\'s Calendar page.', {
    status: 404,
    headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' },
  })

type Feed = { name: string; timezone: string; events: { id: string; title: string; category: string; venue: string; description: string; starts_at: string; ends_at: string; status: string; updated_at: string }[] }

export default async (_req: Request, context: { params: Record<string, string> }) => {
  const token = (context.params.token ?? '').replace(/\.ics$/, '')
  if (!/^[0-9a-f]{64}$/.test(token)) return gone()
  const url = process.env.VITE_SUPABASE_URL
  const key = process.env.VITE_SUPABASE_ANON_KEY
  if (!url || !key) return new Response('Calendar links are not set up on this site.', { status: 503 })
  const r = await fetch(`${url}/rest/v1/rpc/calendar_feed_events`, {
    method: 'POST',
    headers: { apikey: key, authorization: `Bearer ${key}`, 'content-type': 'application/json' },
    body: JSON.stringify({ p_token: token }),
  })
  if (!r.ok) return new Response('The calendar could not be loaded. Try again later.', { status: 502 })
  const feed = (await r.json()) as Feed | null
  if (!feed) return gone()
  const lines = [
    'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//CHOIR360//Choir calendar//EN', 'CALSCALE:GREGORIAN', 'METHOD:PUBLISH',
    `X-WR-CALNAME:${esc(feed.name)}`, `X-WR-TIMEZONE:${esc(feed.timezone)}`, 'REFRESH-INTERVAL;VALUE=DURATION:PT6H', 'X-PUBLISHED-TTL:PT6H',
  ]
  for (const e of feed.events) {
    lines.push('BEGIN:VEVENT', `UID:${e.id}@choir360`, `DTSTAMP:${stamp(e.updated_at)}`, `DTSTART:${stamp(e.starts_at)}`, `DTEND:${stamp(e.ends_at)}`,
      `SUMMARY:${esc((e.status === 'cancelled' ? 'CANCELLED: ' : '') + e.title)}`)
    if (e.venue) lines.push(`LOCATION:${esc(e.venue)}`)
    if (e.description) lines.push(`DESCRIPTION:${esc(e.description)}`)
    if (e.category) lines.push(`CATEGORIES:${esc(e.category)}`)
    lines.push(`STATUS:${e.status === 'cancelled' ? 'CANCELLED' : 'CONFIRMED'}`, 'END:VEVENT')
  }
  lines.push('END:VCALENDAR')
  return new Response(lines.map(fold).join('\r\n') + '\r\n', {
    headers: {
      'content-type': 'text/calendar; charset=utf-8',
      'content-disposition': 'inline; filename="choir360.ics"',
      'cache-control': 'private, max-age=900',
      'x-content-type-options': 'nosniff',
      'referrer-policy': 'no-referrer',
    },
  })
}

export const config: Config = { path: '/calendar/:token' }

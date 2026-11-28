// Runs database test files against the linked Supabase project and prints the result.
//   node scripts/run-db-tests.mjs tests/phase1.sql [...]
// A test file always ends by raising "TEST RESULT: ...", which rolls everything back.
import { spawnSync } from 'node:child_process'

const files = process.argv.slice(2)
if (!files.length) {
  console.error('usage: node scripts/run-db-tests.mjs tests/phase1.sql [...]')
  process.exit(2)
}
let failed = 0
for (const file of files) {
  const r = spawnSync('npx', ['supabase', 'db', 'query', '--remote', '--yes', '--output-format', 'json', '-f', file], {
    encoding: 'utf8',
    shell: true,
    maxBuffer: 64 * 1024 * 1024,
  })
  const text = `${r.stdout}\n${r.stderr}`
  let message = ''
  try {
    message = JSON.parse(r.stdout.slice(r.stdout.indexOf('{"target"'))).error?.message ?? ''
  } catch {
    /* fall through */
  }
  // The hosted API wraps the database error: "unexpected status 400: {"message":"..."}".
  const inner = message.indexOf('{')
  if (inner >= 0) {
    try {
      message = JSON.parse(message.slice(inner)).message ?? message
    } catch {
      /* keep as is */
    }
  }
  const m = message.match(/TEST RESULT: (\d+) passed, (\d+) failed([\s\S]*)/)
  if (!m) {
    console.log(`${file}: could not run\n${(message || text).slice(-3000)}`)
    failed++
    continue
  }
  const details = m[3].replace(/\s*\(SQLSTATE[\s\S]*$/, '').trim()
  console.log(`${file}: ${m[1]} passed, ${m[2]} failed`)
  if (details) console.log(details)
  if (Number(m[2]) > 0) failed++
}
process.exit(failed ? 1 : 0)

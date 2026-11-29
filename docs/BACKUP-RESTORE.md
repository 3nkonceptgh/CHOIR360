# Backups and restoring

## What exists

1. **The app's full backup** (Administration → System and backups → Download a full backup).
   Super Administrator only, needs a written reason, and is recorded in the audit log. It is
   one JSON file with every database table (except short-lived file-opening grants), a list
   of every stored file (bucket, path, size), and a SHA-256 checksum per table worked out in
   the browser when the file is saved.
2. **Checking a backup** (same page → Check a backup file). The file is read in the browser
   only: the checksums show whether it is damaged, and its record counts are compared with
   the live data.
3. **Supabase's own backups.** Paid Supabase plans take daily backups that can be restored
   from the dashboard (Database → Backups). The free plan does not give downloadable daily
   backups, so take the app backup regularly.
4. **The code** is on GitHub (`3nkonceptgh/CHOIR360`); the database structure is the SQL in
   `supabase/migrations/`, applied in order.

## What a backup contains

Confidential records: welfare cases, finance, members' private details, the audit log.
Store backups encrypted (for example in a password-protected archive, or an encrypted drive)
and never email them.

Stored files themselves (scores, documents, receipts) are not inside the JSON. To keep
copies, download them from Supabase → Storage, bucket by bucket (`song-files`,
`choir-documents`, `finance-evidence`).

## How often

- Weekly while the choir is settling in, then at least monthly.
- Always before a big change (importing members, a new phase, removing data).
- Keep the last few, and one from each quarter.

## Restoring

There is no restore button: putting old data back over live data must be a deliberate,
supervised step.

**From a Supabase backup (paid plan):** Supabase dashboard → Database → Backups → Restore.
This replaces the whole database with that day's copy.

**From the app's JSON backup** (for example into a fresh Supabase project):

1. Create the empty structure: link the CLI to the new project and run
   `npx supabase db push --remote` (applies every migration in `supabase/migrations/`).
2. Load the tables from the JSON in dependency order (organisations, choirs, sections,
   profiles, roles … then the records that point at them) with a one-off script run as the
   database owner, for example `jsonb_populate_recordset` per table inside one transaction.
   Ask a developer to do this; it needs the database password, which never goes into the app.
3. Copy the stored files back into the same buckets and paths (listed in the backup's
   `files`).
4. Point Netlify's `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` at the new project if it
   replaces the old one, and redeploy.
5. Run the health checks and all database tests.

## Restore rehearsal (go-live item)

Before launch, do steps 1–3 once into a spare Supabase project with a recent backup, open the
app against it locally (`.env.local`), and check the counts with "Check a backup file".
Write down the date and who did it in `docs/GO-LIVE.md`.

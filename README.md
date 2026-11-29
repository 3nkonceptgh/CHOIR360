# CHOIR360

A multi-organisation, multi-choir management platform: members, sections, a shared
music library, events and programmes, attendance, announcements, finance, welfare and reports.

This is the Supabase + Netlify rebuild of the Base44 CHOIR360, following the
CHOIR360 Technical SRS v1.1 (with CR-001 Patrons Directory).

## Stack

- **Front end:** React + TypeScript + Vite, Tailwind CSS, React Router, TanStack Query
- **Database, sign-in, file storage:** Supabase (Postgres + Row Level Security)
- **Hosting:** Netlify (redeploys automatically on every push to `main`)
- **Code backup:** GitHub, `3nkonceptgh/CHOIR360`

## Run it locally

```
npm install
copy .env.example .env.local   # then fill in the Supabase URL and anon key
npm run dev
```

## Folders

- `src/` the app
- `netlify/functions/` the calendar-link endpoint (`/calendar/<token>`)
- `supabase/migrations/` database tables, security rules and functions (SQL), applied in order
- `docs/` decisions, go-live notes

## Build phases

1. Foundation: sign-in, organisations, choirs, sections, roles and permissions
2. People: members, applications, executives, patrons directory
3. Shared music library
4. Calendar, events, programmes
5. Attendance, announcements, notifications, meetings, documents
6. Finance, welfare, assets, training
7. Reports, dashboards, exports, backups, calendar feed

All seven phases are built. Before launch, see `docs/GO-LIVE.md`; for backups,
`docs/BACKUP-RESTORE.md`; for how data is protected, `docs/SECURITY.md`.

# How CHOIR360 keeps data safe

## The model

- **Reads** go from the browser straight to the database tables. Row Level Security (RLS)
  filters every row using helper functions (`choir_perms`, `org_perms`, `has_choir_perm`,
  `can_see_choir` …) that work out the caller's standing from their own active role
  assignments. Knowing a choir's id gives nothing.
- **Writes** never touch tables directly. The browser roles (`anon`, `authenticated`) have
  no INSERT/UPDATE/DELETE privilege on any table. Every change goes through a
  `SECURITY DEFINER` function (an RPC) that checks the permission, validates, writes and
  audits, in one transaction.
- **Tenancy:** organisation → choir → section. Permissions have a level (platform /
  organisation / choir). Only the Super Administrator reaches down from the platform into
  organisations and choirs. A role is ignored outside the level it was designed for.
- **Section-limited roles** (e.g. Section Leader) give their permissions only for that
  section's records.
- **Suspended accounts, expired or revoked roles, suspended choirs or organisations** stop
  working at once: every check reads live data.
- **The audit log** is append-only for the app: no user of any role can change or delete an
  entry, and a trigger refuses UPDATE, DELETE and TRUNCATE even for the database owner. It is
  not tamper-proof against someone with full database access (the project owner, or anyone
  holding the database password or a linked CLI): they could remove the trigger first.
- **Escalation:** you can only create, edit, give or take away roles whose permissions you
  hold yourself in that scope. `patrons.export` and `welfare.export_restricted` are never in a
  built-in role; only a Super Administrator can put them in a custom role. The last Super
  Administrator cannot be removed.

## Keys

- The app uses the **publishable** key (`VITE_SUPABASE_ANON_KEY`). It is public by design.
- The **secret** key and the database password are never put in the app, the repository, or
  Netlify.

## Supabase security advisor

Remaining warnings are by design:
`authenticated_security_definer_function_executable` (the RPCs and access helpers must be
callable by signed-in users; each checks permissions itself) and
`anon_security_definer_function_executable` for `is_super_admin()` and `my_grants()` (the
public-settings policy evaluates them; for a visitor they return nothing) and
`calendar_feed_events` (the calendar link; it returns nothing without a valid 64-character token).

## People data (Phase 2)

- Sensitive member details live in `member_private` (the member and holders of
  `members.view_sensitive`) and officers' notes in `member_notes` (officers only, never the
  member). Row Level Security cannot hide single columns, so sensitive data is kept in its
  own tables.
- Patron phone numbers live in `patron_phones` (`patrons.view_phone`). A choir sees only the
  patrons affiliated with it; linking an organisation's existing patron needs the matching
  name or phone, so record ids cannot be used to fish for records.
- Exports (members, patrons) are audited, and so are refusals: a refused export returns
  `{denied:true}` instead of raising an error, so the audit entry is not rolled back.
- Member history and the audit log refuse UPDATE and DELETE.

## Function access

Every migration that adds functions re-applies one rule (see
`20261129000004_function_grants.sql`): nobody may run a function by default; signed-in users
may run functions whose names do not start with `_`; internal `_` functions are callable only
by other functions; visitors may run only `is_super_admin()`, `my_grants()` and (since Phase 7)
`calendar_feed_events(text)`. **Every new grants block must name all three.**

## Phases 3 to 7

- **Files** (song files, documents, finance receipts) are in private buckets. Opening one
  needs a database check that writes a two-minute grant; only then can the browser ask for a
  five-minute signed link. Restricted openings and refusals are audited.
- **Finance:** the approver is never the recorder; approved entries are protected by a
  trigger and corrected only by approved reversals.
- **Welfare** tables have no read access at all from the browser. A case is visible only to
  people named on it, and welfare permissions count only from roles held in that choir.
  Emergency access (Super Administrator) is 24 hours, needs a reason, is audited and notifies
  the case's officers.
- **Calendar links:** the token is 64 random hex characters; only its SHA-256 is stored;
  every fetch re-checks the owner is active and still in the choir; the feed holds only
  published, cancelled and completed events.
- **Backups and health checks** are Super Administrator only, recorded with a reason. A
  backup contains everything, including confidential records (see `docs/BACKUP-RESTORE.md`).

## Tests

`tests/phase1.sql` … `tests/phase7.sql` (590 checks) create users, organisations, choirs and
records, act as each person, check what they can see and do, and roll everything back. Run
them all after every migration:

```
node scripts/run-db-tests.mjs tests/phase1.sql tests/phase2.sql tests/phase3.sql tests/phase4.sql tests/phase5.sql tests/phase6.sql tests/phase7.sql
```

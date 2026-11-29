# Go-live checklist

SRS Appendix B, with where each item stands. "Done" means built and tested; items marked
**Owner** need a decision or signature from the parish, not more building.

- Pilot: Christ the King Catholic Church, Cantonments, Angelic Choir
- Live site: https://choir360.netlify.app (redeploys on every push to `main`)
- Database: Supabase project `tcnlszoqzxodehwaeqdd`
- Code: https://github.com/3nkonceptgh/CHOIR360

## Appendix B

| Item | Status | Notes |
| --- | --- | --- |
| Product owner and pilot choir confirmed | Done | Christ the King, Angelic Choir |
| Organisation → choir → section tenancy approved | **Owner** | Built and tested (every test file checks a second organisation sees nothing); needs sign-off |
| RBAC permission catalogue and matrix approved | **Owner** | Roles and access screens list every role and its permissions; needs sign-off |
| Cross-tenant negative tests pass | Done | 590 database checks in `tests/phase1.sql` … `tests/phase7.sql` |
| Shared catalogue ownership, visibility and licensing rules approved | **Owner** | Built (Phase 3) |
| Member import template and data-cleaning process approved | **Owner** | CSV import with a dry run (Phase 2); the parish cleans its register first |
| Calendar and music programme workflows pass UAT | **Owner** | Built and tested (Phase 4); needs a session with the Music Director |
| Finance workflow passes UAT | **Owner** | Built and tested (Phase 6). Submitting and approving need two real officers, so test it with the Treasurer and the President |
| Audit events cover all critical actions | Done | Role changes, approvals, exports and refused exports, sensitive reads, welfare openings, backups |
| Private file access and signed links tested | Done | Real upload/open/expiry round trip checked on the live database (Phase 3) |
| Backup and restore procedure tested | **Open** | Backup and backup check built and tested; do one restore rehearsal (see `docs/BACKUP-RESTORE.md`) |
| Privacy notice, consent and retention policies approved | **Owner** | Platform settings hold the privacy notice text; the parish writes and approves it |
| Administrator and member training completed | **Owner** | |
| Production launch approval recorded | **Owner** | Sign below |

## Before the first real data

1. **Supabase sign-in settings** (Supabase dashboard → Authentication → URL configuration):
   Site URL `https://choir360.netlify.app`; redirect URLs include it. Under Authentication →
   Attack protection, consider switching on leaked-password protection (needs a paid plan).
2. **Platform settings** (Administration → Settings): app name, support contact, privacy
   notice, web address of the app.
3. **Angelic Choir settings**: timezone Africa/Accra, currency GHS. Finance → Accounts →
   Approval rules: keep the limit at 0 (every entry needs a second officer) and set the
   payment methods.
4. **Appoint people**: the Choir Administrator first, who then appoints the officers
   (Secretary, Treasurer, President, Music Director, Section Leaders per section, Welfare
   Officer, Inventory and Training Officer, Patron Coordinator).
5. **Import the member register** (Members → Import, dry run first).
6. **Finance setup** (Treasurer): accounts with opening balances as at the start date,
   contribution types (dues, levies).
7. **Take a full backup and check it** (Administration → System and backups).
8. **Run the health checks** there too. Every error-level check must pass.

## Tidy-up of test records

These were made while testing and can be cleaned up or ignored. The app keeps history, so
most have no delete:

- Programmes/events: a draft "TEST Mass" programme (archive it) and the published "TEST Mass"
  event on 1 Dec 2026 (cancel, then archive).
- Music: "TEST Song" is published (archive it); its archived file stays in storage.
- People: archived "TEST Member" (AC-0001, so real numbering starts at AC-0002), archived
  "TEST Patron", a withdrawn application, an ended Organiser term, a switched-off "TEST role".
- Phase 6: closed "TEST cash box", switched-off "TEST dues", archived "TEST budget", retired
  "TEST robe" (AST-0001), archived "TEST course".

## After each deploy

- Netlify shows the deploy as Published; open the live site and sign in.
- Open the Dashboard, Members, Finance and Reports as a Choir Administrator.
- Run all database tests if the deploy included a migration:
  `node scripts/run-db-tests.mjs tests/phase1.sql tests/phase2.sql tests/phase3.sql tests/phase4.sql tests/phase5.sql tests/phase6.sql tests/phase7.sql`
- Run the health checks.

## Calendar links

Each person can make a private calendar link on the choir's Calendar page. It is served by
the Netlify function `netlify/functions/calendar.mts` at `/calendar/<token>`, which needs the
Netlify environment variables `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` (already set
for the build; they must also be available to Functions, which is Netlify's default).

## Not built (by agreement or deferred)

- Email or SMS delivery of notifications (in-app only for now).
- Bookings (CR-002) and the Liturgical Planner bridge (CR-003) from the Base44 version.
- A restore button (see `docs/BACKUP-RESTORE.md`).
- Payment gateway / Mobile Money API, bank reconciliation, transfers between accounts, PDF receipts.

## Launch approval

| Role | Name | Signature | Date |
| --- | --- | --- | --- |
| Product owner | | | |
| Parish representative | | | |

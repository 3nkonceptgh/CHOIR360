// Source of truth for permissions, built-in roles and platform settings. Bump
// CATALOG_VERSION whenever these change; the next Super Admin sign-in syncs the database
// (adds what is new, never removes an administrator's changes).
//
// Permission codes are the source of truth; roles are bundles of them. Every permission has
// a LEVEL, the narrowest scope it makes sense in:
//   platform      only for platform administrators
//   organisation  across one organisation (and its choirs)
//   choir         inside one choir (also usable from an organisation or platform role)
// An ordinary member needs no role: membership itself gives access to their own records.

export const CATALOG_VERSION = 8; // 1: foundation; 2: people; 3: music library; 4: events and programmes; 5: attendance, announcements, meetings, documents; 6: finance, welfare, assets, training; 7: reports and exports; 8: bookings (CR-002)

export const SUPER_ADMIN_CODE = "super_admin";

export type Level = "platform" | "organisation" | "choir";
type PermDef = { key: string; level: Level; label: string; description?: string };
const perm = (key: string, level: Level, label: string, description?: string): PermDef => ({ key, level, label, description });

export const PERMISSIONS: PermDef[] = [
  perm("organisations.manage", "platform", "Create, suspend and archive organisations"),
  perm("users.view", "platform", "View all user accounts"),
  perm("users.suspend", "platform", "Suspend or reactivate user accounts", "A suspended account is locked out at once"),
  perm("platform.settings", "platform", "Edit platform settings"),

  perm("organisation.edit", "organisation", "Edit the organisation's details"),
  perm("choirs.administer", "organisation", "Create, suspend and archive choirs"),

  perm("dashboard.view", "choir", "View the choir dashboard"),
  perm("choirs.manage", "choir", "Edit the choir's details and settings"),
  perm("sections.manage", "choir", "Manage sections and section leaders"),

  perm("members.view", "choir", "View the member register", "Names, member numbers, sections, status and contact details"),
  perm("members.view_sensitive", "choir", "View sensitive member details", "Date of birth, address, emergency contact and notes"),
  perm("members.create", "choir", "Add members"),
  perm("members.edit", "choir", "Edit members", "Details, status and section. A section-limited role may only edit contact details in its section"),
  perm("members.archive", "choir", "Archive and restore member records"),
  perm("members.approve", "choir", "Review membership applications"),
  perm("members.export", "choir", "Export the member register", "Every export is recorded in the audit log"),

  perm("members.import", "choir", "Import members from a spreadsheet", "Checked row by row before anything is saved"),

  perm("leadership.view", "choir", "View leadership records and history", "Past terms, notes and inactive positions. Every member already sees who holds office now"),
  perm("leadership.manage", "choir", "Manage executive positions and terms of office"),
  perm("committees.manage", "choir", "Manage committees and their members"),

  perm("patrons.view", "choir", "View the patrons directory", "Names, categories and contact persons. Phone numbers need their own permission"),
  perm("patrons.view_phone", "choir", "View patrons' phone numbers"),
  perm("patrons.create", "choir", "Add patrons"),
  perm("patrons.edit", "choir", "Edit patron records"),
  perm("patrons.archive", "choir", "Archive and restore patron records"),
  perm("patrons.manage_consent", "choir", "Record consent and Do Not Contact"),
  perm("patrons.manage_affiliations", "choir", "Link patrons to the choir or organisation"),
  perm("patrons.export", "choir", "Export the patrons directory", "Not part of any built-in role: it must be given deliberately. Every export is recorded"),

  // Everyone in a choir's workspace can browse the songs shared with that choir; these are for the people who look after them.
  perm("songs.create", "choir", "Add songs to the catalogue", "For the choir's own songs; the same permission in an organisation or platform role covers their catalogues"),
  perm("songs.edit", "choir", "Edit songs you own", "Details, lyrics, versions and sharing. Never another owner's song"),
  perm("songs.approve", "choir", "Review and publish songs", "Also decides correction proposals and how widely a song is shared"),
  perm("songs.archive", "choir", "Archive and restore songs"),
  perm("songs.upload_asset", "choir", "Add and remove scores, audio and links"),
  perm("songs.download_restricted", "choir", "Open restricted files", "Files the owner marked restricted; every opening is recorded"),
  perm("songs.manage_local", "choir", "Manage the choir's own library", "Follow songs, keep local notes, tags and preferred versions, propose corrections"),

  // Everyone in the choir sees published events and published programmes; these are for the people who plan them.
  perm("events.view", "choir", "View all events", "Including drafts and archived events"),
  perm("events.create", "choir", "Create events"),
  perm("events.edit", "choir", "Edit events"),
  perm("events.publish", "choir", "Publish events"),
  perm("events.cancel", "choir", "Cancel events", "Always with a reason"),
  perm("events.rsvp_manage", "choir", "See and record members' replies"),

  perm("programmes.create", "choir", "Create music programmes"),
  perm("programmes.edit", "choir", "Edit music programmes", "Slots, songs and assignments, and the choir's slot templates"),
  perm("programmes.submit", "choir", "Submit programmes for approval"),
  perm("programmes.approve", "choir", "Approve or return programmes", "Not one you submitted yourself, unless the platform allows it"),
  perm("programmes.publish", "choir", "Publish approved programmes to members"),
  perm("programmes.record_performed", "choir", "Record what was actually sung"),

  perm("attendance.view", "choir", "View attendance registers and reports", "A section-limited role sees its own section only"),
  perm("attendance.mark", "choir", "Open registers and mark attendance", "A section-limited role marks its own section only"),
  perm("attendance.edit", "choir", "Correct a closed register", "Always with a reason; also reopens and locks registers"),
  perm("attendance.approve_absence", "choir", "Decide absence requests", "Includes reading the member's reason"),
  perm("attendance.export", "choir", "Export attendance reports"),

  perm("announcements.create", "choir", "Write announcements"),
  perm("announcements.publish", "choir", "Publish announcements", "A section-limited role publishes to its own section only"),

  perm("meetings.manage", "choir", "Manage meetings", "Schedule, agenda, attendees, minutes and action items; sees officers-only meetings"),
  perm("minutes.approve", "choir", "Approve minutes"),
  perm("resolutions.manage", "choir", "Record and follow up resolutions"),

  perm("documents.view", "choir", "View officers' documents", "Members' documents are open to everyone in the choir"),
  perm("documents.download", "choir", "Open officers' documents"),
  perm("documents.upload", "choir", "Add documents and new versions"),
  perm("documents.approve", "choir", "Publish and archive documents"),
  perm("documents.manage_access", "choir", "Set who may open a document", "Including restricted documents, which only named roles and people can open"),

  perm("finance.view", "choir", "View the choir's finances", "Entries, balances, budgets and members' statements"),
  perm("finance.record", "choir", "Record income and expenses", "Drafts and evidence; never approves its own entries"),
  perm("finance.submit", "choir", "Submit entries for approval"),
  perm("finance.approve", "choir", "Approve, return or reject entries", "Never an entry you recorded yourself"),
  perm("finance.reverse", "choir", "Correct approved entries by reversal", "Always with a reason; the reversal is approved like any entry"),
  perm("finance.export", "choir", "Export financial records", "Every export is recorded"),
  perm("finance.manage_budgets", "choir", "Manage budgets, accounts and contribution types"),

  // Welfare is never visible by role alone: a case opens only for people named on it.
  perm("welfare.view_assigned", "choir", "Open welfare cases shared with you", "Only cases you are named on, and only while that lasts"),
  perm("welfare.create", "choir", "Open welfare cases"),
  perm("welfare.manage", "choir", "Run welfare cases you are named on", "Notes, assignment, who else may see the case, support proposals and closing"),
  perm("welfare.approve_support", "choir", "Approve welfare support", "On a case you are named on; never support you proposed"),
  perm("welfare.export_restricted", "choir", "Export welfare case records", "Not part of any built-in role. Every export is recorded"),

  perm("assets.view", "choir", "View the asset register"),
  perm("assets.manage", "choir", "Manage assets", "Add, issue, receive back, maintain and retire"),
  perm("training.manage", "choir", "Manage training", "Courses, sessions, attendance and completions"),

  perm("patrons.view_support_records", "choir", "View and record patrons' support", "Pledges, gifts in kind and the donations finance has linked to a patron, without other finance access"),

  perm("roles.view", "choir", "View roles and who holds them"),
  perm("roles.manage", "choir", "Create and edit custom roles"),
  perm("permissions.assign", "choir", "Give and take away roles", "Only roles whose permissions you hold yourself"),

  perm("bookings.view", "choir", "See booking requests", "Including clients' names and contact details"),
  perm("bookings.manage", "choir", "Handle bookings", "Reply to clients, quote, confirm, decline, and set up the booking page"),

  perm("audit.view", "choir", "View the audit log"),
  perm("audit.export", "choir", "Export the audit log", "Every export is itself recorded"),
  perm("reports.export", "choir", "Export reports", "Membership, repertoire, participation and organisation reports; every export is recorded"),
];

export const ALL_PERMISSION_KEYS = PERMISSIONS.map((p) => p.key);
export const PERMISSION_LEVEL: Record<string, Level> = Object.fromEntries(PERMISSIONS.map((p) => [p.key, p.level]));
const RANK: Record<Level, number> = { choir: 1, organisation: 2, platform: 3 };
/** Keys a role of the given level may contain. */
export const keysForLevel = (level: Level) => PERMISSIONS.filter((p) => RANK[p.level] <= RANK[level]).map((p) => p.key);

export const MODULE_LABELS: Record<string, string> = {
  organisations: "Platform", users: "Platform", platform: "Platform",
  organisation: "Organisation", choirs: "Organisation and choir", sections: "Organisation and choir", dashboard: "Organisation and choir",
  members: "Membership", leadership: "Leadership", committees: "Leadership", patrons: "Patrons directory", songs: "Music library", events: "Calendar and events", programmes: "Music programmes", attendance: "Attendance", announcements: "Announcements", meetings: "Meetings", minutes: "Meetings", resolutions: "Meetings", documents: "Documents", finance: "Finance", welfare: "Welfare", assets: "Assets and training", training: "Assets and training", roles: "Access control", permissions: "Access control", audit: "Audit", reports: "Reports", bookings: "Bookings",
};

// Exporting patrons' contact details is never bundled into a built-in role (CR-001): a
// Super Administrator gives it deliberately, through a custom role.
export const EXPLICIT_ONLY = ["patrons.export", "welfare.export_restricted"];
const CHOIR_KEYS = keysForLevel("choir").filter((k) => !EXPLICIT_ONLY.includes(k));
const SONG_KEYS = ["songs.create", "songs.edit", "songs.approve", "songs.archive", "songs.upload_asset", "songs.download_restricted", "songs.manage_local"];
const EVENT_KEYS = ["events.view", "events.create", "events.edit", "events.publish", "events.cancel", "events.rsvp_manage"];
const ATTENDANCE_KEYS = ["attendance.view", "attendance.mark", "attendance.edit", "attendance.approve_absence", "attendance.export"];
const NOTICE_KEYS = ["announcements.create", "announcements.publish"];
const DOC_READ = ["documents.view", "documents.download"];
const FINANCE_KEYS = ["finance.view", "finance.record", "finance.submit", "finance.approve", "finance.reverse", "finance.export", "finance.manage_budgets"];
const PATRON_KEYS = ["patrons.view", "patrons.view_phone", "patrons.create", "patrons.edit", "patrons.archive", "patrons.manage_consent", "patrons.manage_affiliations"];

export const SYSTEM_ROLES: { code: string; name: string; scope_level: Level; description: string; permissions: string[] }[] = [
  { code: SUPER_ADMIN_CODE, name: "Platform Super Administrator", scope_level: "platform", description: "Provisions organisations and runs the platform. Always holds every permission.", permissions: [] },
  { code: "catalogue_editor", name: "Catalogue Editor", scope_level: "platform", description: "Looks after the shared CHOIR360 song catalogue. No access to any choir's members or records.", permissions: SONG_KEYS.filter((k) => k !== "songs.manage_local") },
  { code: "org_admin", name: "Organisation Administrator", scope_level: "organisation", description: "Oversees every choir in the organisation.", permissions: keysForLevel("organisation").filter((k) => !EXPLICIT_ONLY.includes(k)) },
  { code: "choir_admin", name: "Choir Administrator", scope_level: "choir", description: "Manages the choir's members, roles and settings.", permissions: CHOIR_KEYS },
  { code: "president", name: "President / Executive", scope_level: "choir", description: "Oversight and approvals.", permissions: ["dashboard.view", "members.view", "members.approve", "roles.view", "audit.view", "leadership.view", ...EVENT_KEYS, "programmes.approve", "programmes.publish", ...NOTICE_KEYS, "attendance.view", "meetings.manage", "minutes.approve", "resolutions.manage", ...DOC_READ, "documents.approve", "finance.view", "finance.approve", "welfare.view_assigned", "welfare.approve_support", "assets.view", "reports.export", "bookings.view", "bookings.manage"] },
  { code: "secretary", name: "Secretary", scope_level: "choir", description: "Keeps the member register and reviews applications.", permissions: ["dashboard.view", "members.view", "members.view_sensitive", "members.create", "members.edit", "members.archive", "members.approve", "members.export", "members.import", "leadership.view", "leadership.manage", "committees.manage", ...PATRON_KEYS, ...EVENT_KEYS, ...ATTENDANCE_KEYS, ...NOTICE_KEYS, "meetings.manage", "resolutions.manage", ...DOC_READ, "documents.upload", "documents.approve", "documents.manage_access", "assets.view", "reports.export", "bookings.view", "bookings.manage"] },
  { code: "treasurer", name: "Treasurer", scope_level: "choir", description: "Finance officer. Sees the member list, not sensitive details.", permissions: ["dashboard.view", "members.view", "events.view", ...DOC_READ, "documents.upload", ...FINANCE_KEYS, "assets.view", "bookings.view"] },
  { code: "music_director", name: "Music Director", scope_level: "choir", description: "Looks after the choir's songs and its library. Sees the member list.", permissions: ["dashboard.view", "members.view", "leadership.view", ...SONG_KEYS, "events.view", "events.create", "events.edit", "programmes.create", "programmes.edit", "programmes.submit", "programmes.publish", "programmes.record_performed", ...NOTICE_KEYS, "attendance.view", ...DOC_READ, "documents.upload", "assets.view", "bookings.view"] },
  { code: "section_leader", name: "Section Leader", scope_level: "choir", description: "Give this role for one section: the leader then sees and updates only that section's members.", permissions: ["members.view", "members.edit", "attendance.view", "attendance.mark", ...NOTICE_KEYS] },
  { code: "welfare_officer", name: "Welfare Officer", scope_level: "choir", description: "Runs confidential welfare cases, seeing only the cases they are named on. Sees the member list.", permissions: ["dashboard.view", "members.view", "events.view", ...DOC_READ, "documents.upload", "welfare.view_assigned", "welfare.create", "welfare.manage", "welfare.approve_support"] },
  { code: "inventory_training", name: "Inventory and Training Officer", scope_level: "choir", description: "Keeps the asset register, issues and receives items, and runs training.", permissions: ["dashboard.view", "members.view", "events.view", "assets.view", "assets.manage", "training.manage"] },
  { code: "patron_coordinator", name: "Patron Coordinator", scope_level: "choir", description: "Keeps the patrons directory: records, phone numbers, consent, affiliations and support. Cannot export.", permissions: [...PATRON_KEYS, "patrons.view_support_records"] },
];

export const DEFAULT_SECTIONS = ["Soprano", "Alto", "Tenor", "Bass"];
/** Every choir starts with these offices; the list is the choir's to edit. */
export const DEFAULT_POSITIONS = ["President", "Vice President", "Secretary", "Assistant Secretary", "Treasurer", "Financial Secretary", "Music Director", "Organiser"];

export const SONG_CATEGORIES = ["Entrance", "Kyrie", "Gloria", "Responsorial Psalm", "Gospel Acclamation", "Offertory", "Sanctus", "Memorial Acclamation", "Agnus Dei", "Communion", "Thanksgiving", "Recessional", "Marian", "Hymn", "Anthem", "Carol", "Praise and Worship", "Other"];
export const SONG_SEASONS = ["Any season", "Advent", "Christmas", "Lent", "Holy Week", "Easter", "Pentecost", "Ordinary Time"];
export const SONG_LANGUAGES = ["English", "Twi", "Ga", "Ewe", "Fante", "Dagbani", "Hausa", "Latin", "French", "Other"];
export const COPYRIGHT_STATUSES = ["unknown", "public_domain", "licensed", "permission_granted", "copyrighted"] as const;
export const LOCAL_STATUSES = ["proposed", "learning", "repertoire", "retired"] as const;

export const EVENT_CATEGORIES = ["Rehearsal", "Mass", "Service", "Concert", "Wedding", "Funeral", "Meeting", "Outreach", "Social", "Other"];
/** The built-in order of a Catholic Mass (FR-PRG-003). A choir can save its own templates too. */
export const MASS_SLOTS = ["Entrance", "Kyrie", "Gloria", "Responsorial Psalm", "Gospel Acclamation", "Offertory", "Sanctus", "Memorial Acclamation", "Agnus Dei", "Communion", "Thanksgiving", "Recessional"];
export const BUILT_IN_TEMPLATES = [
  { id: "builtin:mass", name: "Catholic Mass", slots: MASS_SLOTS },
  { id: "builtin:concert", name: "Concert (two halves)", slots: ["Opening", "First half", "Interval", "Second half", "Finale"] },
  { id: "builtin:blank", name: "Blank programme", slots: [] },
];

export const DOCUMENT_CATEGORIES = ["Constitution and rules", "Minutes", "Finance", "Music", "Welfare", "Forms", "Letters", "Reports", "Other"];
export const NOTICE_KINDS = [
  { key: "event", label: "Events: published, changed or cancelled" },
  { key: "programme", label: "Music programmes published" },
  { key: "announcement", label: "Announcements" },
  { key: "attendance", label: "Absence request decisions" },
  { key: "meeting", label: "Meetings and action items" },
  { key: "document", label: "New documents" },
  { key: "membership", label: "Membership applications" },
  { key: "finance", label: "Finance: entries waiting for you, decisions on yours" },
  { key: "welfare", label: "Welfare cases shared with you" },
  { key: "items", label: "Items issued to you and training" },
  { key: "booking", label: "Booking requests from clients" },
];

export const INCOME_CATEGORIES = ["Dues", "Levies", "Donations", "Patron support", "Offertory share", "Event income", "Booking fees", "Sales", "Grants", "Other income"];
export const EXPENSE_CATEGORIES = ["Music and scores", "Robes and uniforms", "Instruments and equipment", "Maintenance and repairs", "Transport", "Refreshments", "Events", "Welfare support", "Honoraria", "Administration", "Bank charges", "Other expenses"];
export const DEFAULT_PAYMENT_METHODS = ["Cash", "Bank transfer", "Mobile Money", "Cheque"];
export const WELFARE_CASE_TYPES = ["Bereavement", "Illness", "Hospitalisation", "Maternity", "Financial hardship", "Family matter", "Celebration", "Other"];
export const ASSET_CATEGORIES = ["Robes and uniforms", "Instruments", "Sound equipment", "Music stands", "Folders and scores", "Furniture", "Other"];
export const TRAINING_CATEGORIES = ["Vocal technique", "Sight-reading", "Music theory", "Liturgy", "Conducting", "Leadership", "Other"];

export const PATRON_TYPES = ["individual", "family", "business", "institution", "foundation", "other"] as const;
export const RELATIONSHIP_CATEGORIES = ["Founding patron", "Honorary patron", "Benefactor", "Sponsor", "Institutional partner", "Friend of the choir", "Other"];
export const CONTACT_METHODS = ["unspecified", "phone", "sms", "whatsapp", "email", "none"] as const;
export const CONSENT_STATUSES = ["not_recorded", "given", "other_basis", "withdrawn"] as const;

// The pilot tenant, created once on a brand-new database. Entirely editable afterwards.
export const PILOT = {
  organisation: { name: "Christ the King Catholic Church, Cantonments", slug: "ctk-accra", address: "Cantonments, Accra, Ghana" },
  choir: { name: "Angelic Choir", slug: "angelic-choir", member_no_prefix: "AC-" },
};

export const MEMBER_STATUSES = ["applicant", "pending", "active", "inactive", "on_leave", "alumni", "exited"] as const;
/** Statuses that let a member into the choir's workspace. */
export const PORTAL_STATUSES = ["active", "on_leave", "inactive"];

// ---- Platform settings -----------------------------------------------------------------

export type SettingDef = {
  key: string; label: string; group: string;
  type: "text" | "textarea" | "email" | "url" | "select";
  default: string; options?: string[]; public?: boolean; help?: string; required?: boolean;
};

export const SETTINGS: SettingDef[] = [
  { key: "app_name", label: "Application name", group: "Identity", type: "text", default: "CHOIR360", public: true, required: true },
  { key: "tagline", label: "Tagline", group: "Identity", type: "text", default: "Every voice, every rehearsal, every record: in one place.", public: true },
  { key: "intro", label: "Homepage introduction", group: "Identity", type: "textarea", default: "CHOIR360 is the shared workspace for choirs: members, sections, leadership, music, schedules and records, each choir in its own private space.", public: true },
  { key: "site_url", label: "Web address of the app", group: "Contact", type: "text", default: "", help: "Used in links sent by email, such as a booking client's status link." },
  { key: "support_email", label: "Support email", group: "Contact", type: "email", default: "", public: true },
  { key: "support_phone", label: "Support phone", group: "Contact", type: "text", default: "", public: true },
  { key: "date_format", label: "Date format", group: "Regional", type: "select", default: "D MMM YYYY", options: ["DD/MM/YYYY", "D MMM YYYY", "YYYY-MM-DD"], public: true },
  { key: "timezone", label: "Default timezone", group: "Regional", type: "select", default: "Africa/Accra", options: ["Africa/Accra", "Africa/Lagos", "Africa/Nairobi", "Africa/Johannesburg", "Europe/London", "UTC"], public: true, help: "New organisations and choirs start with this. Each choir can set its own." },
  { key: "default_currency", label: "Default currency", group: "Regional", type: "select", default: "GHS", options: ["GHS", "NGN", "KES", "ZAR", "USD", "GBP", "EUR"], public: true },
  { key: "song_two_person_review", label: "Songs need a second person to publish", group: "Music library", type: "select", default: "no", options: ["no", "yes"], public: true, help: "When yes, the person who wrote or submitted a song cannot publish it themselves." },
  { key: "programme_self_approval", label: "A programme may be approved by the person who submitted it", group: "Music programmes", type: "select", default: "no", options: ["no", "yes"], public: true, help: "Leave at no so that a second officer always checks a programme. Choose yes only for very small choirs." },
  { key: "notifications_email", label: "Also send notifications by email", group: "Notifications", type: "select", default: "off", options: ["off", "on"], help: "Sends each notice to the person's login email as well as in the app. People who muted a kind of notice get no email for it either." },
  { key: "privacy_notice", label: "Privacy notice", group: "Privacy", type: "textarea", default: "We collect only the information needed to run the choir. Your details are seen only by the choir officers who need them, and you can ask the choir secretary to correct them at any time.", public: true, help: "Shown on the application form (Data Protection Act, 2012)." },
];

export const SETTINGS_BY_KEY = Object.fromEntries(SETTINGS.map((s) => [s.key, s]));
export const TIMEZONES = SETTINGS_BY_KEY.timezone.options!;
export const CURRENCIES = SETTINGS_BY_KEY.default_currency.options!;

import type { ReactNode } from 'react'
import { Link, Navigate, Route, Routes, useLocation } from 'react-router-dom'
import { Button, ErrorNote, Loading } from './components/ui'
import { useSession } from './lib/session'
import { supabaseConfigured } from './lib/supabase'
import { AdminAccess, AdminAudit, AdminLayout, AdminLibrary, AdminOrganisations, AdminSettings, AdminSong, AdminUsers } from './pages/admin/Admin'
import { Forgot, Login, ResetPassword, Signup } from './pages/Auth'
import { ChoirAccess, ChoirAudit, ChoirLayout, ChoirLibrary, ChoirPatrons, ChoirSections, ChoirSettings, ChoirSong } from './pages/choir/Choir'
import { CalendarPage, EventPage, ProgrammePage, ProgrammesPage } from './pages/choir/Calendar'
import { AttendancePage, RegisterPage } from './pages/choir/Attendance'
import { LeadershipPage } from './pages/choir/Leadership'
import { AssetsPage, CoursePage, TrainingPage } from './pages/choir/Assets'
import { FinancePage } from './pages/choir/Finance'
import { DashboardPage, ReportsPage } from './pages/choir/Reports'
import { AdminSystem } from './pages/admin/System'
import { WelfareCasePage, WelfarePage } from './pages/choir/Welfare'
import { DocumentPage, DocumentsPage, MeetingPage, MeetingsPage } from './pages/choir/Meetings'
import { AnnouncementsPage, NotificationsPage } from './pages/choir/Notices'
import { MemberDetailPage, MemberImportPage, MembersPage } from './pages/choir/Members'
import { ApplicationsPage, JoinChoirPage, JoinListPage, MyMembershipPage } from './pages/choir/People'
import { Account, Home } from './pages/Home'
import Landing from './pages/Landing'
import { OrgAccess, OrgAudit, OrgChoirs, OrgLayout, OrgOverview, OrgPatrons, OrgReports } from './pages/org/Org'

/** Signed-in area: waits for the session and the person's access before showing anything. */
function RequireAuth({ children }: { children: ReactNode }) {
  const { session, ready, me, meLoading, meError, signOut, refresh } = useSession()
  const loc = useLocation()
  if (!ready) return <Loading />
  if (!session) return <Navigate to="/login" replace state={{ from: loc.pathname }} />
  if (meLoading) return <div className="px-6"><Loading label="Opening your workspace" /></div>
  if (meError || !me)
    return (
      <div className="mx-auto max-w-md px-4 py-20">
        <ErrorNote error={meError ?? 'Could not load your account.'} />
        <div className="mt-4 flex gap-2">
          <Button onClick={() => refresh()}>Try again</Button>
          <Button variant="secondary" onClick={signOut}>
            Sign out
          </Button>
        </div>
      </div>
    )
  return <>{children}</>
}

function NotFound() {
  return (
    <div className="mx-auto max-w-md px-4 py-24 text-center">
      <h1 className="font-display text-4xl font-bold">Page not found</h1>
      <p className="mt-3 text-night/70">The page you asked for does not exist, or you do not have access to it.</p>
      <Link to="/app" className="mt-6 inline-block font-semibold text-accent">
        Go to my workspaces
      </Link>
    </div>
  )
}

export default function App() {
  if (!supabaseConfigured)
    return (
      <div className="mx-auto max-w-lg px-4 py-24">
        <h1 className="font-display text-3xl font-bold">CHOIR360</h1>
        <p className="mt-4">The database connection is not set up. Add VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY to the environment and rebuild.</p>
      </div>
    )
  return (
    <Routes>
      <Route path="/" element={<Landing />} />
      <Route path="/login" element={<Login />} />
      <Route path="/signup" element={<Signup />} />
      <Route path="/forgot" element={<Forgot />} />
      <Route path="/reset" element={<ResetPassword />} />
      <Route path="/app" element={<RequireAuth><Home /></RequireAuth>} />
      <Route path="/app/account" element={<RequireAuth><Account /></RequireAuth>} />
      <Route path="/app/notifications" element={<RequireAuth><NotificationsPage /></RequireAuth>} />
      <Route path="/app/join" element={<RequireAuth><JoinListPage /></RequireAuth>} />
      <Route path="/app/join/:choirId" element={<RequireAuth><JoinChoirPage /></RequireAuth>} />
      <Route path="/app/admin" element={<RequireAuth><AdminLayout /></RequireAuth>}>
        <Route index element={<AdminOrganisations />} />
        <Route path="users" element={<AdminUsers />} />
        <Route path="library" element={<AdminLibrary />} />
        <Route path="library/:songId" element={<AdminSong />} />
        <Route path="access" element={<AdminAccess />} />
        <Route path="settings" element={<AdminSettings />} />
        <Route path="audit" element={<AdminAudit />} />
        <Route path="system" element={<AdminSystem />} />
      </Route>
      <Route path="/app/o/:orgId" element={<RequireAuth><OrgLayout /></RequireAuth>}>
        <Route index element={<OrgOverview />} />
        <Route path="choirs" element={<OrgChoirs />} />
        <Route path="patrons" element={<OrgPatrons />} />
        <Route path="access" element={<OrgAccess />} />
        <Route path="audit" element={<OrgAudit />} />
        <Route path="reports" element={<OrgReports />} />
      </Route>
      <Route path="/app/c/:choirId" element={<RequireAuth><ChoirLayout /></RequireAuth>}>
        <Route index element={<DashboardPage />} />
        <Route path="reports" element={<ReportsPage />} />
        <Route path="sections" element={<ChoirSections />} />
        <Route path="me" element={<MyMembershipPage />} />
        <Route path="members" element={<MembersPage />} />
        <Route path="members/import" element={<MemberImportPage />} />
        <Route path="members/:memberId" element={<MemberDetailPage />} />
        <Route path="applications" element={<ApplicationsPage />} />
        <Route path="leadership" element={<LeadershipPage />} />
        <Route path="announcements" element={<AnnouncementsPage />} />
        <Route path="attendance" element={<AttendancePage />} />
        <Route path="attendance/:registerId" element={<RegisterPage />} />
        <Route path="meetings" element={<MeetingsPage />} />
        <Route path="meetings/:meetingId" element={<MeetingPage />} />
        <Route path="documents" element={<DocumentsPage />} />
        <Route path="documents/:documentId" element={<DocumentPage />} />
        <Route path="calendar" element={<CalendarPage />} />
        <Route path="calendar/:eventId" element={<EventPage />} />
        <Route path="programmes" element={<ProgrammesPage />} />
        <Route path="programmes/:programmeId" element={<ProgrammePage />} />
        <Route path="finance" element={<FinancePage />} />
        <Route path="welfare" element={<WelfarePage />} />
        <Route path="welfare/:caseId" element={<WelfareCasePage />} />
        <Route path="assets" element={<AssetsPage />} />
        <Route path="training" element={<TrainingPage />} />
        <Route path="training/:courseId" element={<CoursePage />} />
        <Route path="patrons" element={<ChoirPatrons />} />
        <Route path="library" element={<ChoirLibrary />} />
        <Route path="library/:songId" element={<ChoirSong />} />
        <Route path="access" element={<ChoirAccess />} />
        <Route path="audit" element={<ChoirAudit />} />
        <Route path="settings" element={<ChoirSettings />} />
      </Route>
      <Route path="*" element={<NotFound />} />
    </Routes>
  )
}

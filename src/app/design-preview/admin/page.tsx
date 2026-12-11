import AdminShell from "@/app/admin/AdminShell";
import DashboardView from "@/app/admin/DashboardView";
import { TodayCard } from "@/app/admin/my-attendance/today-card";
import type { MyToday } from "@/lib/staff-attendance";

// A morning sign-in: on time, at school.
const SAMPLE_TODAY: MyToday = {
  missing: false,
  today: "2026-10-15",
  day: {
    id: "d1",
    user_id: "u1",
    staff_name: "Admin",
    work_date: "2026-10-15",
    signed_in_at: "2026-10-15T06:04:00Z",
    in_place: "on_site",
    in_distance_m: 38,
    in_accuracy_m: 12,
    signed_out_at: null,
    out_place: null,
    out_distance_m: null,
    out_accuracy_m: null,
    hours_group: "admin",
    due_in: "07:15:00",
    due_out: "17:00:00",
    corrected: false
  },
  settings: null,
  hasSite: true,
  siteName: "Main school building",
  expected: true,
  hoursGroup: "admin",
  dueIn: "07:15:00",
  dueOut: "17:00:00",
  closedReason: null,
  absence: null
};

export default function AdminPreview() {
  return (
    <AdminShell userEmail="admin@greenfieldschool.ng" role="admin">
      <DashboardView
        signIn={<TodayCard t={SAMPLE_TODAY} returnTo="/admin" compact isAdmin />}
        data={{
          greetingName: "Admin",
          isAdmin: true,
          todayLabel: "Thursday, 15 October 2026",
          stats: { activeStudents: 412, classes: 18, pendingApplications: 7, openExamSessions: 3 },
          attendanceToday: { present: 361, late: 14, absent: 22, expected: 412 },
          staffToday: { signedIn: 31, expected: 36, late: 4, flagged: 1, notIn: 5, pastArrival: true },
          openSessions: [
            { id: "1", testName: "Basic Science — Year 5", className: "primary - Year 5", endsLabel: "Until 17 Oct 2026" },
            { id: "2", testName: "English Language — SS3", className: "secondary - SS3", endsLabel: "Until 16 Oct 2026" },
            { id: "3", testName: "Numeracy — Reception", className: "creche - Reception", endsLabel: "Open" }
          ],
          finance: {
            collectedThisMonth: 4825000,
            outstanding: 12940500,
            recentPayments: [
              { id: "a", studentName: "Tobi Adeyemi", className: "primary - Preparatory", amount: 404250, method: "transfer", whenLabel: "14 Oct 2026" },
              { id: "b", studentName: "Chiamaka Obi", className: "secondary - JSS2", amount: 150000, method: "pos", whenLabel: "13 Oct 2026" },
              { id: "c", studentName: "Ada Okafor", className: "primary - Year 3", amount: 53500, method: "cash", whenLabel: "12 Oct 2026" }
            ]
          }
        }}
      />
    </AdminShell>
  );
}

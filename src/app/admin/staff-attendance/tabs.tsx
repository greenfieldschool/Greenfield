import { LinkTabs } from "@/components/ui/tabs";
import { Alert } from "@/components/ui/alert";

export type StaffAttendanceTab = "day" | "summary" | "absences" | "settings" | "log";

export function StaffAttendanceTabs({ active }: { active: StaffAttendanceTab }) {
  return (
    <LinkTabs
      className="print:hidden"
      active={active}
      tabs={[
        { key: "day", label: "Day register", href: "/admin/staff-attendance" },
        { key: "summary", label: "Summary", href: "/admin/staff-attendance/summary" },
        { key: "absences", label: "Absences & closed days", href: "/admin/staff-attendance/absences" },
        { key: "settings", label: "School building & times", href: "/admin/staff-attendance/settings" },
        { key: "log", label: "Log", href: "/admin/staff-attendance/log" }
      ]}
    />
  );
}

export function MissingUpdate() {
  return (
    <Alert tone="warning" title="Database update needed">
      Staff sign-in needs its database update (20261127d_staff_attendance.sql) before it can be used. Ask the person who looks after the website to run it.
    </Alert>
  );
}

export function NoBuildingYet() {
  return (
    <Alert
      tone="warning"
      title="The school building's location isn't set"
      action={
        <a href="/admin/staff-attendance/settings" className="gf-link whitespace-nowrap text-sm">
          Set it now
        </a>
      }
    >
      Until it is, sign-ins are recorded but nobody&apos;s distance from school is checked.
    </Alert>
  );
}

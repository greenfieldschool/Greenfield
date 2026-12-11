import { History } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDateTime } from "@/lib/lagos-dates";
import { ABSENCE_REASON_LABEL, HOURS_GROUP_LABEL, dayLabel, timeLabel, type AbsenceReason, type HoursGroup } from "@/lib/staff-attendance";
import { StaffAttendanceTabs } from "../tabs";

type Event = {
  id: string;
  action: string;
  staff_name: string | null;
  work_date: string | null;
  details: Record<string, unknown>;
  reason: string | null;
  done_by_name: string | null;
  done_at: string;
};

function times(i: unknown, o: unknown): string {
  if (!i) return "nothing";
  return `in ${timeLabel(String(i))}${o ? `, out ${timeLabel(String(o))}` : ""}`;
}

/** One plain sentence per change. */
function describe(e: Event): string {
  const d = e.details ?? {};
  const who = e.staff_name ?? "a member of staff";
  const day = e.work_date ? dayLabel(e.work_date, true) : "";
  switch (e.action) {
    case "corrected":
      return `Changed ${who}'s ${day} from ${times(d.from_in, d.from_out)} to ${times(d.to_in, d.to_out)}.`;
    case "signed_out_again":
      return `${who} signed out again on ${day} (first sign-out ${timeLabel(String(d.earlier_sign_out))}).`;
    case "absence_recorded":
      return `Recorded ${who} as away from ${day}${d.to && d.to !== e.work_date ? ` to ${dayLabel(String(d.to), true)}` : ""}: ${ABSENCE_REASON_LABEL[d.reason as AbsenceReason] ?? d.reason}${d.has_document ? ", document given" : ""}.`;
    case "absence_withdrawn":
      return `Withdrew ${who}'s absence from ${day}.`;
    case "closed_day_added":
      return `Marked ${day} as a day the school is closed.`;
    case "closed_day_removed":
      return `Opened ${day} again.`;
    case "settings_changed":
      return "Changed the arrival or closing times, or whether sign-ins must be at school.";
    case "place_added":
      return `Added the sign-in place "${d.name}" (${d.radius_m} m from the building).`;
    case "place_changed":
      return `Changed "${d.name}"${d.moved ? ": moved the building's location" : ""}${d.from_radius_m !== d.radius_m ? `, distance ${d.from_radius_m} m → ${d.radius_m} m` : ""}${d.active === false ? ", no longer in use" : ""}.`;
    case "person_changed":
      return `${who}: ${HOURS_GROUP_LABEL[d.to_group as HoursGroup] ?? d.to_group}, ${d.to_expected ? "signs in" : "doesn't sign in"}.`;
    default:
      return e.action;
  }
}

export default async function StaffAttendanceLogPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const { data, error } = await supabase
    .from("staff_attendance_events")
    .select("id, action, staff_name, work_date, details, reason, done_by_name, done_at")
    .order("done_at", { ascending: false })
    .limit(300);
  const events = (data ?? []) as Event[];

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Staff"
        title="Staff attendance log"
        description="Every correction, absence and change to the settings, with who made it and why. The newest 300."
        learn={LEARN.staffAttendance}
      />
      <StaffAttendanceTabs active="log" />
      {error ? <Alert tone="warning">The log couldn&apos;t be read. If staff sign-in is new, its database update may not have been run yet.</Alert> : null}
      <Card>
        {!events.length ? (
          <EmptyState icon={History} title="Nothing in the log yet" description="Corrections, absences and setting changes appear here. Ordinary sign-ins don't, as the day itself is the record." />
        ) : (
          <ul className="divide-y divide-slate-100">
            {events.map((e) => (
              <li key={e.id} className="px-5 py-3 sm:px-6">
                <p className="text-sm text-slate-800">{describe(e)}</p>
                {e.reason ? <p className="mt-0.5 text-sm text-slate-600">Why: {e.reason}</p> : null}
                <p className="mt-0.5 text-xs text-slate-500">
                  {e.done_by_name ?? "Someone"} · {formatLagosDateTime(e.done_at)}
                </p>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </div>
  );
}

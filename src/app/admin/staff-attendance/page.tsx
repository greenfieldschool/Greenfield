import { ChevronLeft, ChevronRight, UserCheck, Clock, MapPinOff, UserX } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card } from "@/components/ui/card";
import { Badge, type BadgeTone } from "@/components/ui/badge";
import { StatCard } from "@/components/ui/stat-card";
import { EmptyState } from "@/components/ui/empty-state";
import SubmitButton from "@/components/submit-button";
import UrlToast from "@/components/url-toast";
import { PolicyExcerpt } from "@/components/policies/policy-view";
import { LEARN } from "@/lib/learn-guides";
import {
  ABSENCE_REASON_LABEL,
  HOURS_GROUP_LABEL,
  ROLE_LABEL,
  absenceOn,
  addDays,
  closingTime,
  dayLabel,
  distanceLabel,
  judgeDay,
  lagosToday,
  loadAttendanceData,
  makeSchoolDayCheck,
  settingTimeLabel,
  timeLabel,
  type StaffDay,
  type StaffPerson
} from "@/lib/staff-attendance";
import { correctDay } from "./actions";
import { MissingUpdate, NoBuildingYet, StaffAttendanceTabs } from "./tabs";

// Day register: everyone expected on a day, who is in, who is late, who signed in away from school, and a correction
// form per person. Admins only (adminOnlyPrefixes + RLS).

type Line = {
  person: StaffPerson;
  day: StaffDay | null;
  status: { rank: number; tone: BadgeTone; text: string };
  notes: string[];
};

function hhmm(iso: string | null): string {
  if (!iso) return "";
  const d = new Date(new Date(iso).getTime() + 3600000);
  return `${String(d.getUTCHours()).padStart(2, "0")}:${String(d.getUTCMinutes()).padStart(2, "0")}`;
}

export default async function StaffAttendanceDayPage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const today = lagosToday();
  const raw = typeof sp.date === "string" ? sp.date : "";
  const date = /^\d{4}-\d{2}-\d{2}$/.test(raw) && raw <= today ? raw : today;
  const data = await loadAttendanceData(supabase, date, date);
  const here = `/admin/staff-attendance${date === today ? "" : `?date=${date}`}`;

  const closedReason = data.closedDays.find((c) => c.day === date)?.reason ?? null;
  const schoolDay = makeSchoolDayCheck(data.terms, data.closedDays.map((c) => c.day))(date);
  const nowMinutes = date === today ? (new Date(Date.now() + 3600000).getUTCHours() * 60 + new Date(Date.now() + 3600000).getUTCMinutes()) : 24 * 60;
  const arriveBy = data.settings?.arrive_by ?? "07:15";
  const [ah, am] = arriveBy.split(":").map(Number);
  const pastArrival = nowMinutes > ah * 60 + am;
  const byUser = new Map(data.days.filter((d) => d.user_id).map((d) => [d.user_id as string, d] as const));

  const lines: Line[] = data.people
    .filter((p) => p.expected || byUser.has(p.id))
    .map((person): Line => {
      const day = byUser.get(person.id) ?? null;
      const notes: string[] = [];
      if (!day) {
        const abs = absenceOn(data.absences, person.id, date);
        if (abs) return { person, day, status: { rank: 5, tone: "blue", text: `Away: ${ABSENCE_REASON_LABEL[abs.reason]}` }, notes: abs.note ? [abs.note] : [] };
        if (closedReason || !schoolDay) return { person, day, status: { rank: 6, tone: "slate", text: "Not expected" }, notes };
        return {
          person,
          day,
          status: pastArrival ? { rank: 0, tone: "red", text: date === today ? "Not signed in yet" : "Not signed in" } : { rank: 4, tone: "slate", text: "Not in yet" },
          notes
        };
      }
      const v = judgeDay(day, today);
      if (v.locationFlag === "away") notes.push(`Away from school (${distanceLabel(day.in_place === "away" ? day.in_distance_m : day.out_distance_m)} from the building)`);
      if (v.locationFlag === "no_location") notes.push("Location not shared");
      if (day.in_accuracy_m && day.in_accuracy_m > 100) notes.push(`Weak location reading (±${distanceLabel(day.in_accuracy_m)})`);
      if (v.earlyBy) notes.push(`Left ${v.earlyBy} min before closing time`);
      if (v.noSignOut) notes.push("Didn't sign out");
      if (day.corrected) notes.push("Changed by an admin");
      const status = v.lateBy
        ? { rank: 1, tone: "gold" as BadgeTone, text: `Late by ${v.lateBy} min` }
        : day.due_in
          ? { rank: v.locationFlag ? 2 : 3, tone: "green" as BadgeTone, text: "On time" }
          : { rank: 3, tone: "slate" as BadgeTone, text: "Signed in" };
      return { person, day, status, notes };
    })
    .sort((a, b) => a.status.rank - b.status.rank || a.person.name.localeCompare(b.person.name));

  const expected = lines.filter((l) => l.person.expected && l.status.rank !== 6 && l.status.rank !== 5);
  const inCount = lines.filter((l) => l.day).length;
  const lateCount = lines.filter((l) => l.status.rank === 1).length;
  const flagCount = lines.filter((l) => l.day && judgeDay(l.day, today).locationFlag).length;
  const notIn = lines.filter((l) => l.status.rank === 0).length;

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        eyebrow="Staff"
        title="Staff attendance"
        description="Who signed in and out, who was late, and who signed in away from school. Correct a day or record an absence here."
        learn={LEARN.staffAttendance}
        actions={
          <a href="/admin/my-attendance" className="gf-link text-sm">
            Your own sign-in
          </a>
        }
      />
      <StaffAttendanceTabs active="day" />
      {data.missing ? <MissingUpdate /> : null}
      {!data.missing && !data.sites.some((s) => s.active) ? <NoBuildingYet /> : null}

      <div className="flex flex-wrap items-center gap-2">
        <a href={`/admin/staff-attendance?date=${addDays(date, -1)}`} className="inline-flex h-10 w-10 items-center justify-center rounded-xl border border-slate-200 bg-white text-slate-600 hover:bg-slate-50" aria-label="Previous day">
          <ChevronLeft className="h-4 w-4" aria-hidden="true" />
        </a>
        <form method="get" action="/admin/staff-attendance" className="flex items-center gap-2">
          <label htmlFor="sa-date" className="sr-only">
            Day
          </label>
          <input id="sa-date" type="date" name="date" defaultValue={date} max={today} className="gf-input w-auto" />
          <SubmitButton variant="secondary" size="md">
            Show
          </SubmitButton>
        </form>
        {date < today ? (
          <a href={`/admin/staff-attendance?date=${addDays(date, 1)}`} className="inline-flex h-10 w-10 items-center justify-center rounded-xl border border-slate-200 bg-white text-slate-600 hover:bg-slate-50" aria-label="Next day">
            <ChevronRight className="h-4 w-4" aria-hidden="true" />
          </a>
        ) : null}
        <span className="text-sm font-semibold text-slate-900">
          {dayLabel(date, true)}
          {date === today ? " (today)" : ""}
        </span>
        {closedReason ? <Badge tone="slate">School closed: {closedReason}</Badge> : !schoolDay ? <Badge tone="slate">Not a school day</Badge> : null}
      </div>

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard label="Signed in" value={`${inCount} of ${expected.length}`} hint="Expected staff" icon={UserCheck} tone="green" />
        <StatCard label="Late" value={lateCount} hint={`After ${settingTimeLabel(arriveBy)}`} icon={Clock} tone={lateCount ? "gold" : "slate"} />
        <StatCard label="Away from school or no location" value={flagCount} hint="Check these sign-ins" icon={MapPinOff} tone={flagCount ? "rose" : "slate"} />
        <StatCard label={date === today ? "Not signed in yet" : "Not signed in"} value={notIn} hint="No absence recorded" icon={UserX} tone={notIn ? "rose" : "slate"} />
      </div>

      <Card>
        {!lines.length ? (
          <EmptyState icon={UserCheck} title="No staff to show" description="Staff accounts appear here once they are added under Staff & users." />
        ) : (
          <ul className="divide-y divide-slate-100">
            {lines.map(({ person, day, status, notes }) => {
              const closeAt = day?.due_out ?? (data.settings && schoolDay ? closingTime(data.settings, person.hoursGroup, date) : null);
              return (
                <li key={person.id} className="px-5 py-4 sm:px-6">
                  <div className="flex flex-col gap-2 sm:flex-row sm:items-start sm:gap-4">
                    <div className="min-w-0 sm:w-64">
                      <div className="font-semibold text-slate-900">{person.name}</div>
                      <div className="text-xs text-slate-500">
                        {ROLE_LABEL[person.role] ?? person.role} · {HOURS_GROUP_LABEL[person.hoursGroup]}
                        {closeAt ? `, closes ${settingTimeLabel(closeAt)}` : ""}
                      </div>
                    </div>
                    <div className="flex min-w-0 flex-1 flex-col gap-1.5">
                      <div className="flex flex-wrap items-center gap-2">
                        <Badge tone={status.tone} dot>
                          {status.text}
                        </Badge>
                        {day ? (
                          <span className="text-sm tabular-nums text-slate-700">
                            In {timeLabel(day.signed_in_at)} · Out {day.signed_out_at ? timeLabel(day.signed_out_at) : date === today ? "not yet" : "—"}
                          </span>
                        ) : null}
                      </div>
                      {notes.length ? (
                        <ul className="flex flex-wrap gap-1.5">
                          {notes.map((n) => (
                            <li key={n}>
                              <Badge tone={/Away from school|not shared|Weak/.test(n) ? "red" : "slate"}>{n}</Badge>
                            </li>
                          ))}
                        </ul>
                      ) : null}
                    </div>
                    <details className="group shrink-0 sm:w-72">
                      <summary className="cursor-pointer list-none text-sm font-semibold text-brand-green-700 hover:underline sm:text-right">
                        {day ? "Correct this day" : "Add a sign-in"}
                      </summary>
                      <form action={correctDay} className="mt-3 space-y-3 rounded-xl border border-slate-200 bg-slate-50 p-3">
                        <input type="hidden" name="user_id" value={person.id} />
                        <input type="hidden" name="date" value={date} />
                        <input type="hidden" name="return_to" value={here} />
                        <div className="grid grid-cols-2 gap-2">
                          <div>
                            <label className="gf-label" htmlFor={`in-${person.id}`}>
                              Arrived
                            </label>
                            <input id={`in-${person.id}`} type="time" name="time_in" defaultValue={hhmm(day?.signed_in_at ?? null)} className="gf-input" />
                          </div>
                          <div>
                            <label className="gf-label" htmlFor={`out-${person.id}`}>
                              Left <span className="font-normal text-slate-400">(optional)</span>
                            </label>
                            <input id={`out-${person.id}`} type="time" name="time_out" defaultValue={hhmm(day?.signed_out_at ?? null)} className="gf-input" />
                          </div>
                        </div>
                        <div>
                          <label className="gf-label" htmlFor={`why-${person.id}`}>
                            Why
                          </label>
                          <input id={`why-${person.id}`} name="reason" required minLength={3} maxLength={300} placeholder="For example: forgot to sign out" className="gf-input" />
                        </div>
                        {day ? (
                          <label className="flex items-center gap-2 text-sm text-slate-700">
                            <input type="checkbox" name="remove" className="h-4 w-4 rounded border-slate-300" />
                            Remove the sign-in for this day
                          </label>
                        ) : null}
                        <div className="flex flex-wrap items-center gap-3">
                          <SubmitButton size="sm" pendingText="Saving…">
                            Save
                          </SubmitButton>
                          {!day ? (
                            <a href={`/admin/staff-attendance/absences?user=${person.id}&from=${date}`} className="gf-link text-sm">
                              Record an absence instead
                            </a>
                          ) : null}
                        </div>
                        <p className="text-xs text-slate-500">Saved with your name in the log.</p>
                      </form>
                    </details>
                  </div>
                </li>
              );
            })}
          </ul>
        )}
      </Card>

      <PolicyExcerpt policy="staff" section="hours" />
      <p className="text-xs text-slate-500">
        Late means signing in after {settingTimeLabel(arriveBy)}. Closing times depend on each person&apos;s group (teaching staff, staff on duty,
        admin staff); change them under School building &amp; times. The school keeps only each person&apos;s distance from the school building,
        never where they were. Nothing here deducts pay: penalties stay a decision for management.
      </p>
    </div>
  );
}

import { CalendarCheck, Clock, LogOut, UserX } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card } from "@/components/ui/card";
import { StatCard } from "@/components/ui/stat-card";
import { PillLinksStatic } from "./pills";
import SubmitButton from "@/components/submit-button";
import PrintButton from "@/components/print-button";
import { LEARN } from "@/lib/learn-guides";
import {
  HOURS_GROUP_LABEL,
  ROLE_LABEL,
  addDays,
  attendanceRate,
  dayLabel,
  lagosToday,
  loadAttendanceData,
  onTimeRate,
  summarise
} from "@/lib/staff-attendance";
import { MissingUpdate, StaffAttendanceTabs } from "../tabs";

// Summary per member of staff over a range of days: attendance, lateness, leaving early, absences. Printable.

function mondayOf(date: string): string {
  const d = new Date(`${date}T00:00:00Z`);
  const dow = (d.getUTCDay() + 6) % 7;
  return addDays(date, -dow);
}

const isDate = (v: unknown): v is string => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);

export default async function StaffAttendanceSummaryPage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const today = lagosToday();
  const monthStart = `${today.slice(0, 7)}-01`;
  let from = isDate(sp.from) ? sp.from : monthStart;
  let to = isDate(sp.to) ? sp.to : today;
  if (to > today) to = today;
  if (from > to) [from, to] = [to, from];
  if (addDays(from, 366) < to) from = addDays(to, -366);

  const { data: activeTerm } = await supabase.from("academic_terms").select("name, starts_on, ends_on").eq("is_active", true).maybeSingle();
  const data = await loadAttendanceData(supabase, from, to);
  const rows = summarise(data, from, to, today).sort(
    (a, b) => b.absentNoReason - a.absentNoReason || b.late - a.late || b.leftEarly - a.leftEarly || a.person.name.localeCompare(b.person.name)
  );
  const totals = rows.reduce(
    (t, r) => ({
      expectedDays: t.expectedDays + r.expectedDays,
      daysIn: t.daysIn + r.daysIn,
      excused: t.excused + r.excused,
      absent: t.absent + r.absentNoReason,
      late: t.late + r.late,
      early: t.early + r.leftEarly
    }),
    { expectedDays: 0, daysIn: 0, excused: 0, absent: 0, late: 0, early: 0 }
  );
  const rate = attendanceRate(totals);
  const onTime = onTimeRate(data.days, today);
  const lastMonthEnd = addDays(monthStart, -1);
  const ranges = [
    { key: "week", label: "This week", from: mondayOf(today), to: today },
    { key: "lastweek", label: "Last week", from: addDays(mondayOf(today), -7), to: addDays(mondayOf(today), -1) },
    { key: "month", label: "This month", from: monthStart, to: today },
    { key: "lastmonth", label: "Last month", from: `${lastMonthEnd.slice(0, 7)}-01`, to: lastMonthEnd },
    ...(activeTerm?.starts_on ? [{ key: "term", label: `This term (${activeTerm.name})`, from: String(activeTerm.starts_on).slice(0, 10), to: today }] : [])
  ];

  return (
    <div className="space-y-6">
      <PageHeader
        eyebrow="Staff"
        title="Staff attendance summary"
        description={`${dayLabel(from, true)} to ${dayLabel(to, true)}. Most absences without a reason first.`}
        learn={LEARN.staffAttendance}
        actions={<PrintButton label="Print" variant="secondary" />}
      />
      <StaffAttendanceTabs active="summary" />
      {data.missing ? <MissingUpdate /> : null}

      <div className="space-y-3 print:hidden">
        <PillLinksStatic items={ranges.map((r) => ({ key: r.key, label: r.label, href: `/admin/staff-attendance/summary?from=${r.from}&to=${r.to}`, active: r.from === from && r.to === to }))} />
        <form method="get" className="flex flex-wrap items-end gap-2">
          <div>
            <label htmlFor="sum-from" className="gf-label">
              From
            </label>
            <input id="sum-from" type="date" name="from" defaultValue={from} max={today} className="gf-input w-auto" />
          </div>
          <div>
            <label htmlFor="sum-to" className="gf-label">
              To
            </label>
            <input id="sum-to" type="date" name="to" defaultValue={to} max={today} className="gf-input w-auto" />
          </div>
          <SubmitButton variant="secondary">Show</SubmitButton>
        </form>
      </div>

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard label="Attendance" value={rate === null ? "—" : `${rate}%`} hint="Days signed in ÷ school days expected (absences with a reason left out)" icon={CalendarCheck} tone="green" />
        <StatCard label="On time" value={onTime === null ? "—" : `${onTime}%`} hint={`${totals.late} late sign-in${totals.late === 1 ? "" : "s"}`} icon={Clock} tone="blue" />
        <StatCard label="Left before closing time" value={totals.early} icon={LogOut} tone={totals.early ? "gold" : "slate"} />
        <StatCard label="Absent, no reason recorded" value={totals.absent} hint="Staff-days" icon={UserX} tone={totals.absent ? "rose" : "slate"} />
      </div>

      {!data.settings?.counting_from && !data.missing ? (
        <p className="text-sm text-slate-500">Nobody has signed in yet, so there is nothing to count. Absences are counted from the first day anyone signs in.</p>
      ) : null}

      <Card>
        <div className="gf-table-wrap">
          <table className="gf-table">
            <thead>
              <tr>
                <th scope="col">Staff</th>
                <th scope="col" className="text-right">Days in</th>
                <th scope="col" className="text-right">Attendance</th>
                <th scope="col" className="text-right">Late</th>
                <th scope="col" className="text-right">Left early</th>
                <th scope="col" className="text-right">No sign-out</th>
                <th scope="col" className="text-right">Absent, no reason</th>
                <th scope="col" className="text-right">Away with a reason</th>
                <th scope="col" className="text-right">Away from school / no location</th>
              </tr>
            </thead>
            <tbody>
              {rows.length ? (
                rows.map((r) => {
                  const pctIn = attendanceRate(r);
                  return (
                    <tr key={r.person.id} className="break-inside-avoid">
                      <td>
                        <div className="whitespace-nowrap font-medium text-slate-900">{r.person.name}</div>
                        <div className="text-xs text-slate-500">
                          {ROLE_LABEL[r.person.role] ?? r.person.role} · {HOURS_GROUP_LABEL[r.person.hoursGroup]}
                        </div>
                      </td>
                      <td className="text-right tabular-nums">
                        {r.daysIn} of {r.expectedDays - r.excused}
                      </td>
                      <td className="text-right tabular-nums">{pctIn === null ? "—" : `${pctIn}%`}</td>
                      <td className="text-right tabular-nums">
                        {r.late}
                        {r.late ? <span className="block text-xs text-slate-500">{r.lateMinutes} min in all</span> : null}
                      </td>
                      <td className="text-right tabular-nums">{r.leftEarly}</td>
                      <td className="text-right tabular-nums">{r.noSignOut}</td>
                      <td className={`text-right tabular-nums ${r.absentNoReason ? "font-semibold text-red-700" : ""}`}>{r.absentNoReason}</td>
                      <td className="text-right tabular-nums">{r.excused}</td>
                      <td className="text-right tabular-nums">{r.locationFlags}</td>
                    </tr>
                  );
                })
              ) : (
                <tr>
                  <td colSpan={9} className="text-center text-sm text-slate-500">
                    No staff are expected to sign in. Choose who signs in under School building &amp; times.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </Card>
      <p className="text-xs text-slate-500">
        School days are weekdays inside the term dates, except days marked closed. Today isn&apos;t counted as an absence until it is over.
        &quot;Late&quot; and &quot;left early&quot; use the times that applied on each day. Printed {dayLabel(today, true)}.
      </p>
    </div>
  );
}

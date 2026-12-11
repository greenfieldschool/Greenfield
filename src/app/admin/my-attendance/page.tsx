import { redirect } from "next/navigation";
import { ChevronLeft, ChevronRight, ShieldCheck } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { StatCard } from "@/components/ui/stat-card";
import UrlToast from "@/components/url-toast";
import { PolicyExcerpt } from "@/components/policies/policy-view";
import { LEARN } from "@/lib/learn-guides";
import {
  ABSENCE_REASON_LABEL,
  STAFF_DAY_COLUMNS,
  ABSENCE_COLUMNS,
  absenceOn,
  addDays,
  dayLabel,
  judgeDay,
  lagosToday,
  loadMyToday,
  makeSchoolDayCheck,
  onTimeRate,
  placeLabel,
  timeLabel,
  type StaffAbsence,
  type StaffDay
} from "@/lib/staff-attendance";
import { TodayCard } from "./today-card";

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];

function monthOf(v: string | string[] | undefined, today: string): string {
  const s = Array.isArray(v) ? v[0] : v;
  return s && /^\d{4}-(0[1-9]|1[0-2])$/.test(s) && s <= today.slice(0, 7) ? s : today.slice(0, 7);
}

function shiftMonth(month: string, n: number): string {
  const [y, m] = month.split("-").map(Number);
  const d = new Date(Date.UTC(y, m - 1 + n, 1));
  return d.toISOString().slice(0, 7);
}

export default async function MyAttendancePage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const {
    data: { user }
  } = await supabase.auth.getUser();
  if (!user) redirect("/admin/login?redirectTo=/admin/my-attendance");
  const { data: profile } = await supabase.from("profiles").select("role").eq("id", user.id).maybeSingle();
  const role = String(profile?.role ?? "");
  const isAdmin = role === "admin" || role === "super_admin";

  const today = lagosToday();
  const month = monthOf(sp.month, today);
  const from = `${month}-01`;
  const lastDay = addDays(`${shiftMonth(month, 1)}-01`, -1);
  const to = lastDay < today ? lastDay : today;

  const [t, daysRes, absRes, closedRes, termsRes] = await Promise.all([
    loadMyToday(supabase, user.id, role),
    supabase.from("staff_attendance").select(STAFF_DAY_COLUMNS).eq("user_id", user.id).gte("work_date", from).lte("work_date", to).order("work_date"),
    supabase.from("staff_absences").select(ABSENCE_COLUMNS).eq("user_id", user.id).lte("starts_on", to).gte("ends_on", from),
    supabase.from("staff_attendance_closed_days").select("day, reason").gte("day", from).lte("day", to),
    supabase.from("academic_terms").select("starts_on, ends_on")
  ]);
  const days = (daysRes.data ?? []) as StaffDay[];
  const absences = (absRes.data ?? []) as StaffAbsence[];
  const closed = new Map(((closedRes.data ?? []) as Array<{ day: string; reason: string }>).map((c) => [c.day, c.reason] as const));
  const isSchoolDay = makeSchoolDayCheck((termsRes.data ?? []) as Array<{ starts_on: string | null; ends_on: string | null }>, closed.keys());
  const countFrom = t.settings?.counting_from ?? null;
  const byDate = new Map(days.map((d) => [d.work_date, d] as const));

  // Newest first: every school day of the month so far, plus any other day they signed in.
  const dates: string[] = [];
  for (let d = to; d >= from; d = addDays(d, -1)) {
    if (byDate.has(d) || closed.has(d) || (isSchoolDay(d) && countFrom && d >= countFrom)) dates.push(d);
  }

  const verdicts = days.map((d) => judgeDay(d, today));
  const late = verdicts.filter((v) => (v.lateBy ?? 0) > 0).length;
  const early = verdicts.filter((v) => (v.earlyBy ?? 0) > 0).length;
  const onTime = onTimeRate(days, today);
  const monthName = `${MONTHS[Number(month.slice(5)) - 1]} ${month.slice(0, 4)}`;

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        eyebrow="Staff"
        title="Sign in and out"
        description="Sign in when you arrive at school and sign out when you leave. Use your phone or a school computer."
        learn={LEARN.staffAttendance}
        actions={
          isAdmin ? (
            <a href="/admin/staff-attendance" className="gf-link text-sm">
              Everyone&apos;s attendance
            </a>
          ) : null
        }
      />

      <TodayCard t={t} returnTo="/admin/my-attendance" isAdmin={isAdmin} />

      <div className="flex items-start gap-2 rounded-2xl border border-slate-200 bg-white px-4 py-3 text-sm text-slate-600">
        <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-brand-green-700" aria-hidden="true" />
        <p>
          When you press the button, your phone shares its location once. The school keeps only how far you were from the school building,
          never where you were. Only you and the school&apos;s admins can see your record.
        </p>
      </div>

      <PolicyExcerpt policy="staff" section="hours" />

      {!t.missing ? (
        <>
          <div className="grid gap-4 sm:grid-cols-3">
            <StatCard label={`Days signed in, ${MONTHS[Number(month.slice(5)) - 1]}`} value={days.length} tone="green" />
            <StatCard label="On time" value={onTime === null ? "—" : `${onTime}%`} hint={late ? `Late ${late} time${late === 1 ? "" : "s"}` : "Never late"} tone="blue" />
            <StatCard label="Left before closing time" value={early} tone={early ? "gold" : "slate"} />
          </div>

          <Card>
            <div className="flex items-center justify-between gap-2 border-b border-slate-100 px-5 py-4 sm:px-6">
              <a href={`/admin/my-attendance?month=${shiftMonth(month, -1)}`} className="inline-flex h-9 items-center gap-1 rounded-lg px-2 text-sm font-medium text-slate-600 hover:bg-slate-100" aria-label="Previous month">
                <ChevronLeft className="h-4 w-4" aria-hidden="true" />
              </a>
              <h2 className="text-base font-semibold text-slate-900">{monthName}</h2>
              {month < today.slice(0, 7) ? (
                <a href={`/admin/my-attendance?month=${shiftMonth(month, 1)}`} className="inline-flex h-9 items-center gap-1 rounded-lg px-2 text-sm font-medium text-slate-600 hover:bg-slate-100" aria-label="Next month">
                  <ChevronRight className="h-4 w-4" aria-hidden="true" />
                </a>
              ) : (
                <span className="w-9" />
              )}
            </div>
            {!dates.length ? (
              <p className="px-5 py-6 text-sm text-slate-500 sm:px-6">No days to show for {monthName}.</p>
            ) : (
              <ul className="divide-y divide-slate-100">
                {dates.map((date) => {
                  const d = byDate.get(date);
                  const v = d ? judgeDay(d, today) : null;
                  const abs = absenceOn(absences, user.id, date);
                  return (
                    <li key={date} className="flex flex-col gap-1.5 px-5 py-3 sm:flex-row sm:items-center sm:gap-4 sm:px-6">
                      <div className="w-28 shrink-0 text-sm font-semibold text-slate-900">{dayLabel(date)}</div>
                      {d ? (
                        <div className="flex min-w-0 flex-1 flex-wrap items-center gap-x-3 gap-y-1 text-sm text-slate-700">
                          <span className="tabular-nums">
                            In {timeLabel(d.signed_in_at)} · Out {d.signed_out_at ? timeLabel(d.signed_out_at) : date === today ? "not yet" : "—"}
                          </span>
                          {v?.lateBy ? <Badge tone="gold">Late {v.lateBy} min</Badge> : d.due_in ? <Badge tone="green">On time</Badge> : null}
                          {v?.earlyBy ? <Badge tone="gold">Left {v.earlyBy} min early</Badge> : null}
                          {v?.noSignOut ? <Badge tone="slate">Didn&apos;t sign out</Badge> : null}
                          {v?.locationFlag ? <Badge tone="red">{v.locationFlag === "away" ? "Away from school" : "Location not shared"}</Badge> : null}
                          {d.corrected ? <Badge tone="slate">Changed by an admin</Badge> : null}
                          <span className="sr-only">{placeLabel(d.in_place, d.in_distance_m)}</span>
                        </div>
                      ) : closed.has(date) ? (
                        <span className="text-sm text-slate-500">School closed: {closed.get(date)}</span>
                      ) : abs ? (
                        <span className="text-sm text-slate-600">
                          Away: {ABSENCE_REASON_LABEL[abs.reason]}
                          {abs.has_document ? " (document given)" : ""}
                        </span>
                      ) : date === today ? (
                        <span className="text-sm text-slate-500">Not signed in yet</span>
                      ) : (
                        <Badge tone="red">Not signed in</Badge>
                      )}
                    </li>
                  );
                })}
              </ul>
            )}
          </Card>
          <p className="text-xs text-slate-500">
            If a day is wrong (you forgot to sign out, or your phone was off), tell an admin. They can correct it, and the change is recorded with their name.
          </p>
        </>
      ) : null}
    </div>
  );
}

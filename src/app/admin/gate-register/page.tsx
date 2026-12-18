import Link from "next/link";
import { ChevronLeft, ChevronRight, Clock, DoorOpen, LogOut, ShieldAlert, UserX } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { fetchAllRows } from "@/lib/fetch-all";
import { PageHeader } from "@/components/ui/page-header";
import { Card } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { StatCard } from "@/components/ui/stat-card";
import { EmptyState } from "@/components/ui/empty-state";
import { Alert } from "@/components/ui/alert";
import { ButtonLink } from "@/components/ui/button";
import UrlToast from "@/components/url-toast";
import { LEARN } from "@/lib/learn-guides";
import { lagosToday } from "@/lib/staff-attendance";
import { formatLagosDate } from "@/lib/lagos-dates";
import { COLLECTED_LABEL, GATE_LOG_COLUMNS, IN_STATUS, OUT_STATUS, clockLabel, isoWeekday, type GateLogRow } from "@/lib/learner-gate";
import { GateMissingUpdate, GateRegisterTabs, isMissingTable } from "./tabs";

// Day register: every learner on the roll for a day, who came in, who is late, who left early and who collected
// them, plus the check against the class register. Admins only (adminOnlyPrefixes + RLS on learner_gate_log).

type Learner = { id: string; first_name: string; last_name: string; admission_number: string | null; class_id: string | null };
type ClassRow = { id: string; name: string; level: string | null };
type RegisterRow = { student_id: string; status: string };

const SHOWS = [
  { key: "all", label: "Everyone" },
  { key: "not_in", label: "Not signed in" },
  { key: "still_in", label: "Not signed out" },
  { key: "late", label: "Late" },
  { key: "early", label: "Left early" },
  { key: "check", label: "Gate and class register differ" }
] as const;
type Show = (typeof SHOWS)[number]["key"];

function addDays(date: string, n: number) {
  const d = new Date(`${date}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

export default async function GateRegisterDayPage({ searchParams }: { searchParams?: Promise<Record<string, string | string[] | undefined>> }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const today = lagosToday();
  const rawDate = typeof sp.date === "string" ? sp.date : "";
  const date = /^\d{4}-\d{2}-\d{2}$/.test(rawDate) && rawDate <= today ? rawDate : today;
  const classFilter = typeof sp.class === "string" ? sp.class : "";
  const show: Show = (SHOWS.find((s) => s.key === sp.show)?.key ?? "all") as Show;

  const logRes = await supabase.from("learner_gate_log").select(GATE_LOG_COLUMNS).eq("gate_date", date).limit(5000);
  if (logRes.error && isMissingTable(logRes.error.message)) {
    return (
      <div className="space-y-6">
        <PageHeader eyebrow="Management" title="Learner gate register" />
        <GateRegisterTabs active="day" />
        <GateMissingUpdate />
      </div>
    );
  }
  const [learners, classesRes, registerRes] = await Promise.all([
    fetchAllRows<Learner>(() =>
      supabase.from("students").select("id, first_name, last_name, admission_number, class_id").in("status", ["active", "enrolled"]).order("last_name").order("id")
    ),
    supabase.from("classes").select("id, name, level").order("name"),
    supabase.from("student_attendance").select("student_id, status").eq("date", date).limit(5000)
  ]);
  const logs = (logRes.data ?? []) as GateLogRow[];
  const classes = (classesRes.data ?? []) as ClassRow[];
  const className = new Map(classes.map((c) => [c.id, c.name]));
  const register = new Map(((registerRes.data ?? []) as RegisterRow[]).map((r) => [r.student_id, r.status]));
  const logBy = new Map(logs.map((l) => [l.student_id, l]));
  const registerTaken = register.size > 0;
  const weekend = isoWeekday(date) >= 6;

  type Line = {
    id: string;
    name: string;
    admission: string | null;
    classId: string | null;
    className: string;
    log: GateLogRow | null;
    classMark: string | null;
    check: string | null;
  };
  const lines: Line[] = learners.map((l) => {
    const log = logBy.get(l.id) ?? null;
    const mark = register.get(l.id) ?? null;
    let check: string | null = null;
    if (log?.in_at && mark === "absent") check = "Signed in at the gate but marked absent in class";
    else if (!log?.in_at && (mark === "present" || mark === "late")) check = "Marked present in class but not signed in at the gate";
    return {
      id: l.id,
      name: `${l.first_name} ${l.last_name}`.trim(),
      admission: l.admission_number,
      classId: l.class_id,
      className: (l.class_id && className.get(l.class_id)) || "No class",
      log,
      classMark: mark,
      check
    };
  });
  // Learners in today's gate log who have since left the roll still show.
  for (const log of logs) {
    if (!lines.some((x) => x.id === log.student_id)) {
      lines.push({
        id: log.student_id,
        name: log.student_name,
        admission: log.admission_number,
        classId: log.class_id,
        className: log.class_name ?? "No class",
        log,
        classMark: register.get(log.student_id) ?? null,
        check: null
      });
    }
  }

  const counts = {
    in: lines.filter((x) => x.log?.in_at).length,
    notIn: lines.filter((x) => !x.log?.in_at).length,
    late: lines.filter((x) => x.log?.in_status === "late" || x.log?.in_status === "after_gate").length,
    early: lines.filter((x) => x.log?.out_status === "early").length,
    stillIn: lines.filter((x) => x.log?.in_at && !x.log?.out_at).length,
    check: lines.filter((x) => x.check).length
  };

  const shown = lines
    .filter((x) => !classFilter || x.classId === classFilter)
    .filter((x) => {
      switch (show) {
        case "not_in":
          return !x.log?.in_at;
        case "still_in":
          return Boolean(x.log?.in_at && !x.log?.out_at);
        case "late":
          return x.log?.in_status === "late" || x.log?.in_status === "after_gate";
        case "early":
          return x.log?.out_status === "early";
        case "check":
          return Boolean(x.check);
        default:
          return true;
      }
    })
    .sort((a, b) => a.className.localeCompare(b.className, "en", { numeric: true }) || a.name.localeCompare(b.name));

  const q = (o: Record<string, string>) => {
    const p = new URLSearchParams({ date, ...(classFilter ? { class: classFilter } : {}), ...(show !== "all" ? { show } : {}), ...o });
    for (const [k, v] of Array.from(p.entries())) if (!v) p.delete(k);
    return `/admin/gate-register?${p.toString()}`;
  };

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        eyebrow="Management"
        title="Learner gate register"
        description="Learners signed in and out at the security post. Only admins can see these records."
        learn={LEARN.gateRegister}
        actions={
          <ButtonLink href="/admin/gate" variant="secondary">
            <DoorOpen className="h-4 w-4" aria-hidden="true" />
            Open the gate screen
          </ButtonLink>
        }
      />
      <GateRegisterTabs active="day" />

      <div className="flex flex-wrap items-center gap-2">
        <Link href={q({ date: addDays(date, -1) })} className="gf-link inline-flex items-center gap-1 text-sm" aria-label="Day before">
          <ChevronLeft className="h-4 w-4" aria-hidden="true" />
          Day before
        </Link>
        <form className="flex items-center gap-2" action="/admin/gate-register">
          <label htmlFor="gate-date" className="sr-only">
            Date
          </label>
          <input id="gate-date" type="date" name="date" defaultValue={date} max={today} className="gf-input w-auto" />
          {classFilter ? <input type="hidden" name="class" value={classFilter} /> : null}
          <button className="gf-link text-sm" type="submit">
            Show
          </button>
        </form>
        {date < today ? (
          <Link href={q({ date: addDays(date, 1) })} className="gf-link inline-flex items-center gap-1 text-sm">
            Day after
            <ChevronRight className="h-4 w-4" aria-hidden="true" />
          </Link>
        ) : null}
        <span className="text-sm font-semibold text-slate-700">{formatLagosDate(`${date}T12:00:00Z`)}</span>
      </div>

      {weekend && counts.in === 0 ? <Alert tone="info">This is a weekend, so nobody is expected.</Alert> : null}

      <div className="grid grid-cols-2 gap-3 lg:grid-cols-5">
        <StatCard label="Signed in" value={counts.in} icon={DoorOpen} href={q({ show: "all" })} />
        <StatCard label="Not signed in" value={counts.notIn} icon={UserX} tone="slate" href={q({ show: "not_in" })} />
        <StatCard label="Late" value={counts.late} icon={Clock} tone="gold" href={q({ show: "late" })} />
        <StatCard label="Not signed out" value={counts.stillIn} icon={LogOut} tone="blue" href={q({ show: "still_in" })} hint={date === today ? "Still in school" : "Never signed out"} />
        <StatCard
          label="Gate and class differ"
          value={registerTaken ? counts.check : "—"}
          icon={ShieldAlert}
          tone="rose"
          href={q({ show: "check" })}
          hint={registerTaken ? "Check these with the class teacher" : "Class register not taken"}
        />
      </div>

      <Card>
        <form action="/admin/gate-register" className="flex flex-wrap items-end gap-3 border-b border-slate-100 px-5 py-4 print:hidden">
          <input type="hidden" name="date" value={date} />
          <div>
            <label htmlFor="gate-class" className="gf-label">
              Class
            </label>
            <select id="gate-class" name="class" defaultValue={classFilter} className="gf-select mt-1">
              <option value="">All classes</option>
              {classes.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor="gate-show" className="gf-label">
              Show
            </label>
            <select id="gate-show" name="show" defaultValue={show} className="gf-select mt-1">
              {SHOWS.map((s) => (
                <option key={s.key} value={s.key}>
                  {s.label}
                </option>
              ))}
            </select>
          </div>
          <button type="submit" className="gf-link pb-2 text-sm">
            Apply
          </button>
          <a
            href={`/admin/gate-register/export?from=${date}&to=${date}`}
            className="ml-auto pb-2 text-sm font-medium text-brand-green-700 hover:underline"
          >
            Download this day (Excel)
          </a>
        </form>
        {shown.length === 0 ? (
          <EmptyState icon={DoorOpen} title="Nobody to show" description="No learner matches this view." />
        ) : (
          <div className="gf-table-wrap">
            <table className="gf-table">
              <thead>
                <tr>
                  <th>Learner</th>
                  <th>Class</th>
                  <th>In</th>
                  <th>Out</th>
                  <th>Collected by</th>
                  <th>Class register</th>
                  <th className="print:hidden">
                    <span className="sr-only">Correct</span>
                  </th>
                </tr>
              </thead>
              <tbody>
                {shown.map((x) => {
                  const l = x.log;
                  return (
                    <tr key={x.id}>
                      <td>
                        <div className="font-medium text-slate-900">{x.name}</div>
                        <div className="text-xs text-slate-500">{x.admission}</div>
                      </td>
                      <td>{x.className}</td>
                      <td>
                        {l?.in_at ? (
                          <div className="space-y-0.5">
                            <div>{clockLabel(l.in_at)}</div>
                            {l.in_status && l.in_status !== "on_time" ? <Badge tone={IN_STATUS[l.in_status].tone}>{IN_STATUS[l.in_status].label}</Badge> : null}
                            {l.in_note ? <div className="text-xs text-slate-500">{l.in_note}</div> : null}
                          </div>
                        ) : (
                          <span className="text-slate-400">Not signed in</span>
                        )}
                      </td>
                      <td>
                        {l?.out_at ? (
                          <div className="space-y-0.5">
                            <div>{clockLabel(l.out_at)}</div>
                            {l.out_status && l.out_status !== "normal" ? (
                              <Badge tone={OUT_STATUS[l.out_status].tone}>{OUT_STATUS[l.out_status].label}</Badge>
                            ) : null}
                            {l.out_reason ? <div className="text-xs text-slate-500">{l.out_reason}</div> : null}
                          </div>
                        ) : l?.in_at ? (
                          <span className="text-slate-400">{date === today ? "Still in school" : "Not signed out"}</span>
                        ) : (
                          <span className="text-slate-400">—</span>
                        )}
                      </td>
                      <td>
                        {l?.collected_kind ? (
                          <div>
                            <div>{l.collected_by || COLLECTED_LABEL[l.collected_kind]}</div>
                            {l.collected_by ? <div className="text-xs text-slate-500">{COLLECTED_LABEL[l.collected_kind]}</div> : null}
                          </div>
                        ) : (
                          <span className="text-slate-400">—</span>
                        )}
                      </td>
                      <td>
                        {x.classMark ? <span className="capitalize">{x.classMark}</span> : <span className="text-slate-400">Not taken</span>}
                        {x.check ? <div className="mt-0.5 text-xs font-medium text-rose-700">{x.check}</div> : null}
                        {l?.corrected ? <div className="mt-0.5 text-xs text-slate-500">Corrected by an admin</div> : null}
                      </td>
                      <td className="print:hidden">
                        <Link href={`/admin/gate-register/correct?student=${x.id}&date=${date}`} className="gf-link text-sm">
                          Correct
                        </Link>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </Card>
    </div>
  );
}

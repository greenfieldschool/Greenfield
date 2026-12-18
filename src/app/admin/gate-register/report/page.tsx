import { CalendarRange } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { fetchAllRows } from "@/lib/fetch-all";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardHeader } from "@/components/ui/card";
import { EmptyState } from "@/components/ui/empty-state";
import { LEARN } from "@/lib/learn-guides";
import { lagosToday } from "@/lib/staff-attendance";
import { formatLagosDate } from "@/lib/lagos-dates";
import { GATE_LOG_COLUMNS, type GateLogRow } from "@/lib/learner-gate";
import { GateMissingUpdate, GateRegisterTabs, isMissingTable } from "../tabs";

// Report over a date range: per learner, days signed in, late, left early and never signed out, against the days
// the gate register was used. Admins only.

type Learner = { id: string; first_name: string; last_name: string; admission_number: string | null; class_id: string | null };

export default async function GateRegisterReportPage({ searchParams }: { searchParams?: Promise<Record<string, string | string[] | undefined>> }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const today = lagosToday();
  const ok = (v: unknown) => typeof v === "string" && /^\d{4}-\d{2}-\d{2}$/.test(v);
  const from = ok(sp.from) ? String(sp.from) : `${today.slice(0, 7)}-01`;
  const to = ok(sp.to) && String(sp.to) <= today ? String(sp.to) : today;
  const classFilter = typeof sp.class === "string" ? sp.class : "";

  const probe = await supabase.from("learner_gate_log").select("id").limit(1);
  if (probe.error && isMissingTable(probe.error.message)) {
    return (
      <div className="space-y-6">
        <PageHeader eyebrow="Management" title="Learner gate register" />
        <GateRegisterTabs active="report" />
        <GateMissingUpdate />
      </div>
    );
  }

  const [logs, learners, classesRes] = await Promise.all([
    fetchAllRows<GateLogRow>(() => supabase.from("learner_gate_log").select(GATE_LOG_COLUMNS).gte("gate_date", from).lte("gate_date", to).order("gate_date").order("id")),
    fetchAllRows<Learner>(() =>
      supabase.from("students").select("id, first_name, last_name, admission_number, class_id").in("status", ["active", "enrolled"]).order("last_name").order("id")
    ),
    supabase.from("classes").select("id, name").order("name")
  ]);
  const classes = (classesRes.data ?? []) as { id: string; name: string }[];
  const className = new Map(classes.map((c) => [c.id, c.name]));
  const days = Array.from(new Set(logs.map((l) => l.gate_date))).sort();

  type Row = { id: string; name: string; admission: string | null; cls: string; in: number; late: number; afterGate: number; early: number; notOut: number };
  const rows = new Map<string, Row>();
  for (const l of learners) {
    rows.set(l.id, {
      id: l.id,
      name: `${l.first_name} ${l.last_name}`.trim(),
      admission: l.admission_number,
      cls: (l.class_id && className.get(l.class_id)) || "No class",
      in: 0,
      late: 0,
      afterGate: 0,
      early: 0,
      notOut: 0
    });
  }
  const classOf = new Map(learners.map((l) => [l.id, l.class_id]));
  for (const g of logs) {
    let r = rows.get(g.student_id);
    if (!r) {
      r = { id: g.student_id, name: g.student_name, admission: g.admission_number, cls: g.class_name ?? "No class", in: 0, late: 0, afterGate: 0, early: 0, notOut: 0 };
      rows.set(g.student_id, r);
      classOf.set(g.student_id, g.class_id);
    }
    if (g.in_at) r.in++;
    if (g.in_status === "late") r.late++;
    if (g.in_status === "after_gate") r.afterGate++;
    if (g.out_status === "early") r.early++;
    if (g.in_at && !g.out_at && g.gate_date < today) r.notOut++;
  }
  const list = Array.from(rows.values())
    .filter((r) => !classFilter || classOf.get(r.id) === classFilter)
    .sort((a, b) => a.cls.localeCompare(b.cls, "en", { numeric: true }) || a.name.localeCompare(b.name));

  return (
    <div className="space-y-6">
      <PageHeader eyebrow="Management" title="Learner gate register" description="Arrivals and departures over a period." learn={LEARN.gateRegister} />
      <GateRegisterTabs active="report" />

      <Card>
        <form action="/admin/gate-register/report" className="flex flex-wrap items-end gap-3 px-5 py-4 print:hidden">
          <div>
            <label htmlFor="r-from" className="gf-label">
              From
            </label>
            <input id="r-from" type="date" name="from" defaultValue={from} max={today} className="gf-input mt-1" />
          </div>
          <div>
            <label htmlFor="r-to" className="gf-label">
              To
            </label>
            <input id="r-to" type="date" name="to" defaultValue={to} max={today} className="gf-input mt-1" />
          </div>
          <div>
            <label htmlFor="r-class" className="gf-label">
              Class
            </label>
            <select id="r-class" name="class" defaultValue={classFilter} className="gf-select mt-1">
              <option value="">All classes</option>
              {classes.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          </div>
          <button type="submit" className="gf-link pb-2 text-sm">
            Show
          </button>
          <a href={`/admin/gate-register/export?from=${from}&to=${to}`} className="ml-auto pb-2 text-sm font-medium text-brand-green-700 hover:underline">
            Download every entry (Excel)
          </a>
        </form>
      </Card>

      <Card>
        <CardHeader
          title={`${formatLagosDate(`${from}T12:00:00Z`)} to ${formatLagosDate(`${to}T12:00:00Z`)}`}
          description={
            days.length
              ? `The gate register was used on ${days.length} day${days.length === 1 ? "" : "s"} in this period. "Missed" counts those days only.`
              : "The gate register wasn't used in this period."
          }
        />
        {list.length === 0 || days.length === 0 ? (
          <EmptyState icon={CalendarRange} title="Nothing to show" description="Choose another period or class." />
        ) : (
          <div className="gf-table-wrap">
            <table className="gf-table">
              <thead>
                <tr>
                  <th>Learner</th>
                  <th>Class</th>
                  <th className="text-right">Days in</th>
                  <th className="text-right">Missed</th>
                  <th className="text-right">Late</th>
                  <th className="text-right">After the gate closed</th>
                  <th className="text-right">Left early</th>
                  <th className="text-right">Never signed out</th>
                </tr>
              </thead>
              <tbody>
                {list.map((r) => (
                  <tr key={r.id}>
                    <td>
                      <div className="font-medium text-slate-900">{r.name}</div>
                      <div className="text-xs text-slate-500">{r.admission}</div>
                    </td>
                    <td>{r.cls}</td>
                    <td className="text-right tabular-nums">{r.in}</td>
                    <td className="text-right tabular-nums">{Math.max(0, days.length - r.in) || ""}</td>
                    <td className="text-right tabular-nums">{r.late || ""}</td>
                    <td className="text-right tabular-nums">{r.afterGate || ""}</td>
                    <td className="text-right tabular-nums">{r.early || ""}</td>
                    <td className="text-right tabular-nums">{r.notOut || ""}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>
    </div>
  );
}

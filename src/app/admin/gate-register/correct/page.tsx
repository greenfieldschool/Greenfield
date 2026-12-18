import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import SubmitButton from "@/components/submit-button";
import UrlToast from "@/components/url-toast";
import { lagosToday } from "@/lib/staff-attendance";
import { formatLagosDate, formatLagosDateTime } from "@/lib/lagos-dates";
import { COLLECTED_LABEL, GATE_LOG_COLUMNS, hhmm, type CollectedKind, type GateLogRow } from "@/lib/learner-gate";
import { correctGateDayAction } from "../actions";
import { GateRegisterTabs } from "../tabs";

// An admin corrects one learner's day (the gate tablet was off, a wrong learner was tapped, a time was missed).
// A reason is required and the change is logged with the old and new times.

type Event = { id: string; action: string; detail: Record<string, unknown>; done_by_name: string | null; created_at: string };

const ACTION_LABEL: Record<string, string> = {
  signed_in: "Signed in",
  signed_out: "Signed out",
  undone_in: "Sign-in undone",
  undone_out: "Sign-out undone",
  corrected: "Corrected by an admin"
};

export default async function GateCorrectPage({ searchParams }: { searchParams?: Promise<Record<string, string | string[] | undefined>> }) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const today = lagosToday();
  const student = typeof sp.student === "string" && /^[0-9a-f-]{36}$/i.test(sp.student) ? sp.student : "";
  const date = typeof sp.date === "string" && /^\d{4}-\d{2}-\d{2}$/.test(sp.date) && sp.date <= today ? sp.date : today;

  const [{ data: learner }, { data: log }, { data: events }] = await Promise.all([
    supabase.from("students").select("id, first_name, last_name, admission_number, classes(name)").eq("id", student).maybeSingle(),
    supabase.from("learner_gate_log").select(GATE_LOG_COLUMNS).eq("student_id", student).eq("gate_date", date).maybeSingle(),
    supabase
      .from("learner_gate_events")
      .select("id, action, detail, done_by_name, created_at")
      .eq("student_id", student)
      .eq("gate_date", date)
      .order("created_at", { ascending: false })
      .limit(50)
  ]);

  if (!learner) {
    return (
      <div className="space-y-6">
        <PageHeader eyebrow="Learner gate register" title="Correct a day" back={{ href: "/admin/gate-register", label: "Day register" }} />
        <Alert tone="warning">That learner wasn&apos;t found. Go back to the day register and choose Correct beside their name.</Alert>
      </div>
    );
  }
  const l = log as GateLogRow | null;
  const name = `${learner.first_name} ${learner.last_name}`.trim();
  const cls = (learner as unknown as { classes: { name: string } | null }).classes?.name ?? "No class";

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        eyebrow="Learner gate register"
        title={`Correct ${name}'s day`}
        description={`${cls} · ${learner.admission_number ?? ""} · ${formatLagosDate(`${date}T12:00:00Z`)}`}
        back={{ href: `/admin/gate-register?date=${date}`, label: "Day register" }}
      />
      <GateRegisterTabs active="day" />

      <Card>
        <CardHeader title="Times" description="Leave a time empty to remove it. Late and leaving early are worked out from the school's gate times." />
        <CardBody>
          <form action={correctGateDayAction} className="grid gap-4 sm:grid-cols-2">
            <input type="hidden" name="student_id" value={student} />
            <input type="hidden" name="date" value={date} />
            <input type="hidden" name="return_to" value={`/admin/gate-register/correct?student=${student}&date=${date}`} />
            <div>
              <label htmlFor="c-in" className="gf-label">
                Signed in at
              </label>
              <input id="c-in" type="time" name="in_time" defaultValue={hhmm(l?.in_at)} className="gf-input mt-1" />
            </div>
            <div>
              <label htmlFor="c-out" className="gf-label">
                Signed out at
              </label>
              <input id="c-out" type="time" name="out_time" defaultValue={hhmm(l?.out_at)} className="gf-input mt-1" />
            </div>
            <div>
              <label htmlFor="c-kind" className="gf-label">
                Collected by (if signed out)
              </label>
              <select id="c-kind" name="collected_kind" defaultValue={l?.collected_kind ?? ""} className="gf-select mt-1">
                <option value="">Choose…</option>
                {(Object.keys(COLLECTED_LABEL) as CollectedKind[]).map((k) => (
                  <option key={k} value={k}>
                    {COLLECTED_LABEL[k]}
                  </option>
                ))}
              </select>
            </div>
            <div>
              <label htmlFor="c-by" className="gf-label">
                Name of the person
              </label>
              <input id="c-by" name="collected_by" defaultValue={l?.collected_by ?? ""} maxLength={120} className="gf-input mt-1" autoComplete="off" />
            </div>
            <div className="sm:col-span-2">
              <label htmlFor="c-reason" className="gf-label">
                Why are you correcting this day?
              </label>
              <input
                id="c-reason"
                name="reason"
                required
                maxLength={300}
                placeholder="e.g. the gate phone was off; signed in on paper at 7:30"
                className="gf-input mt-1"
                autoComplete="off"
              />
            </div>
            <div className="sm:col-span-2">
              <SubmitButton>Save the correction</SubmitButton>
            </div>
          </form>
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="History for this day" />
        <CardBody>
          {((events ?? []) as Event[]).length === 0 ? (
            <p className="text-sm text-slate-500">Nothing recorded for this day yet.</p>
          ) : (
            <ul className="space-y-2 text-sm">
              {((events ?? []) as Event[]).map((e) => (
                <li key={e.id} className="flex flex-wrap justify-between gap-2 border-b border-slate-100 pb-2 last:border-0">
                  <span>
                    <span className="font-medium text-slate-900">{ACTION_LABEL[e.action] ?? e.action}</span>
                    {typeof e.detail?.reason === "string" && e.detail.reason ? <span className="text-slate-600"> · {e.detail.reason}</span> : null}
                    {typeof e.detail?.note === "string" && e.detail.note ? <span className="text-slate-600"> · {e.detail.note}</span> : null}
                  </span>
                  <span className="text-slate-500">
                    {e.done_by_name ?? "Staff"} · {formatLagosDateTime(e.created_at)}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </CardBody>
      </Card>
    </div>
  );
}

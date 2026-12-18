import Link from "next/link";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import SubmitButton from "@/components/submit-button";
import UrlToast from "@/components/url-toast";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDateTime } from "@/lib/lagos-dates";
import { DEFAULT_GATE_SETTINGS, GATE_SETTINGS_COLUMNS, timeLabel, type GateSettings } from "@/lib/learner-gate";
import { saveGateSettingsAction } from "../actions";
import { GateMissingUpdate, GateRegisterTabs, isMissingTable } from "../tabs";

// Gate times (from the school policy by default) and the full log of every entry, undo and correction. Admins only.

type Event = {
  id: string;
  action: string;
  student_name: string | null;
  gate_date: string | null;
  detail: Record<string, unknown>;
  done_by_name: string | null;
  created_at: string;
};

const ACTION_LABEL: Record<string, string> = {
  signed_in: "signed in",
  signed_out: "signed out",
  undone_in: "sign-in undone",
  undone_out: "sign-out undone",
  corrected: "corrected by an admin",
  settings: "Gate times changed"
};

const FIELDS: { key: keyof GateSettings; label: string; hint: string }[] = [
  { key: "opens_at", label: "Register opens", hint: "Nobody can be signed in before this." },
  { key: "arrive_by", label: "On time until", hint: "Policy: learners are in school by 7:45 am. After this is late." },
  { key: "gate_closes", label: "Gate closes", hint: "After this, the guard writes a reason and the learner goes to the front desk." },
  { key: "close_creche", label: "Creche closing time", hint: "Leaving before this is \u201cleft early\u201d and needs a reason." },
  { key: "close_primary", label: "Primary closing time", hint: "" },
  { key: "close_secondary", label: "Secondary closing time", hint: "" },
  { key: "close_friday", label: "Friday closing time (every section)", hint: "Policy: every section closes at 1:00 pm on Friday." },
  { key: "latest_pickup", label: "Latest pick-up", hint: "After this, a sign-out is marked as a late pick-up." }
];

export default async function GateSettingsPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const [settingsRes, eventsRes, sitesRes] = await Promise.all([
    supabase.from("learner_gate_settings").select(`${GATE_SETTINGS_COLUMNS}, updated_at`).maybeSingle(),
    supabase.from("learner_gate_events").select("id, action, student_name, gate_date, detail, done_by_name, created_at").order("created_at", { ascending: false }).limit(100),
    supabase.from("staff_attendance_sites").select("id").eq("active", true).limit(1)
  ]);
  if (settingsRes.error && isMissingTable(settingsRes.error.message)) {
    return (
      <div className="space-y-6">
        <PageHeader eyebrow="Management" title="Learner gate register" />
        <GateRegisterTabs active="settings" />
        <GateMissingUpdate />
      </div>
    );
  }
  const s: GateSettings = { ...DEFAULT_GATE_SETTINGS, ...((settingsRes.data ?? {}) as Partial<GateSettings>) };
  const events = (eventsRes.data ?? []) as Event[];
  const noBuilding = !sitesRes.error && (sitesRes.data ?? []).length === 0;

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader eyebrow="Management" title="Learner gate register" description="Gate times and everything recorded at the gate." learn={LEARN.gateRegister} />
      <GateRegisterTabs active="settings" />

      {noBuilding ? (
        <Alert
          tone="warning"
          title="The school building's location isn't set"
          action={
            <Link href="/admin/staff-attendance/settings" className="gf-link whitespace-nowrap text-sm">
              Set it now
            </Link>
          }
        >
          The gate screen uses the same school location as staff sign-in. Until it is set, nobody can be signed in at the gate.
        </Alert>
      ) : (
        <Alert tone="info">
          The gate screen only works inside the school compound, using the building and radius set in{" "}
          <Link href="/admin/staff-attendance/settings" className="gf-link">
            Staff attendance settings
          </Link>
          .
        </Alert>
      )}

      <Card>
        <CardHeader title="Gate times" description="Times decide what is recorded as late or leaving early. Nobody is turned away for being late." />
        <CardBody>
          <form action={saveGateSettingsAction} className="grid gap-4 sm:grid-cols-2">
            {FIELDS.map((f) => (
              <div key={f.key}>
                <label htmlFor={`g-${f.key}`} className="gf-label">
                  {f.label}
                </label>
                <input id={`g-${f.key}`} type="time" name={f.key} required defaultValue={String(s[f.key]).slice(0, 5)} className="gf-input mt-1" />
                {f.hint ? <p className="gf-hint mt-1">{f.hint}</p> : null}
              </div>
            ))}
            <div className="sm:col-span-2">
              <SubmitButton>Save gate times</SubmitButton>
            </div>
          </form>
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Log" description="The latest 100 entries, undos, corrections and changes to the times." />
        <CardBody>
          {events.length === 0 ? (
            <p className="text-sm text-slate-500">Nothing recorded yet.</p>
          ) : (
            <ul className="space-y-2 text-sm">
              {events.map((e) => {
                const d = e.detail ?? {};
                const extra =
                  e.action === "settings"
                    ? `on time until ${timeLabel(String(d.arrive_by ?? ""))}, gate closes ${timeLabel(String(d.gate_closes ?? ""))}`
                    : [typeof d.reason === "string" ? d.reason : "", typeof d.note === "string" ? d.note : "", typeof d.collected_by === "string" ? `collected by ${d.collected_by}` : ""]
                        .filter(Boolean)
                        .join(" · ");
                return (
                  <li key={e.id} className="flex flex-wrap justify-between gap-2 border-b border-slate-100 pb-2 last:border-0">
                    <span>
                      {e.action === "settings" ? (
                        <span className="font-medium text-slate-900">{ACTION_LABEL.settings}</span>
                      ) : (
                        <>
                          <span className="font-medium text-slate-900">{e.student_name}</span> {ACTION_LABEL[e.action] ?? e.action}
                          {e.action === "corrected" && e.gate_date ? ` (${e.gate_date})` : ""}
                        </>
                      )}
                      {extra ? <span className="text-slate-600"> · {extra}</span> : null}
                    </span>
                    <span className="text-slate-500">
                      {e.done_by_name ?? "Staff"} · {formatLagosDateTime(e.created_at)}
                    </span>
                  </li>
                );
              })}
            </ul>
          )}
        </CardBody>
      </Card>
    </div>
  );
}

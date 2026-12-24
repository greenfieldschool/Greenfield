import Link from "next/link";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import SubmitButton from "@/components/submit-button";
import UrlToast from "@/components/url-toast";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDateTime } from "@/lib/lagos-dates";
import { DEFAULT_GATE_SETTINGS, GATE_DEVICE_COLUMNS, GATE_SETTINGS_COLUMNS, timeLabel, type GateDeviceRow, type GateSettings } from "@/lib/learner-gate";
import { saveGateSettingsAction } from "../actions";
import { GateDeviceCard } from "./gate-device-card";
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
  settings: "Gate times changed",
  device_code: "Gate device code made",
  device_approved: "Gate device approved",
  device_limit: "Gate device limit changed",
  device_off: "Gate device switched off"
};

// What the log adds after each entry, in words.
function extraFor(action: string, d: Record<string, unknown>) {
  const text = (k: string) => (typeof d[k] === "string" ? (d[k] as string) : "");
  if (action === "settings") return `on time until ${timeLabel(text("arrive_by"))}, gate closes ${timeLabel(text("gate_closes"))}`;
  if (action.startsWith("device_")) {
    const limit = typeof d.limit_m === "number" ? `within ${d.limit_m} m${typeof d.was_m === "number" ? ` (was ${d.was_m} m)` : ""}` : "";
    return [text("device"), limit, text("replaced") ? `replaces ${text("replaced")}` : ""].filter(Boolean).join(" · ");
  }
  const where = typeof d.accuracy_m === "number" && text("gate_device") ? `${text("gate_device")}, location within ${d.accuracy_m} m` : "";
  return [text("reason"), text("note"), text("collected_by") ? `collected by ${text("collected_by")}` : "", where].filter(Boolean).join(" · ");
}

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
  const [settingsRes, eventsRes, sitesRes, devicesRes] = await Promise.all([
    supabase.from("learner_gate_settings").select(`${GATE_SETTINGS_COLUMNS}, updated_at`).maybeSingle(),
    supabase.from("learner_gate_events").select("id, action, student_name, gate_date, detail, done_by_name, created_at").order("created_at", { ascending: false }).limit(100),
    supabase.from("staff_attendance_sites").select("id").eq("active", true).limit(1),
    supabase.from("learner_gate_devices").select(GATE_DEVICE_COLUMNS).is("off_at", null)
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
  const devices = (devicesRes.data ?? []) as GateDeviceRow[];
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

      {devicesRes.error ? (
        isMissingTable(devicesRes.error.message) ? (
          <Alert tone="warning" title="Database update needed for the gate device">
            Approving the security post&apos;s iPad needs the update 20261224_gate_device.sql. Everything else on this page works without it.
          </Alert>
        ) : (
          <Alert tone="danger">The gate device couldn&apos;t be loaded. Refresh the page to try again.</Alert>
        )
      ) : (
        <GateDeviceCard device={devices.find((d) => d.paired_at) ?? null} waiting={devices.find((d) => !d.paired_at) ?? null} />
      )}

      <Card>
        <CardHeader title="Log" description="The latest 100 entries, undos, corrections and changes to the times or the gate device." />
        <CardBody>
          {events.length === 0 ? (
            <p className="text-sm text-slate-500">Nothing recorded yet.</p>
          ) : (
            <ul className="space-y-2 text-sm">
              {events.map((e) => {
                const extra = extraFor(e.action, e.detail ?? {});
                return (
                  <li key={e.id} className="flex flex-wrap justify-between gap-2 border-b border-slate-100 pb-2 last:border-0">
                    <span>
                      {e.action === "settings" || e.action.startsWith("device_") ? (
                        <span className="font-medium text-slate-900">{ACTION_LABEL[e.action] ?? e.action}</span>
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

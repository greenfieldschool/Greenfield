// Learner gate register (18 Dec 2026): learners signed in and out at the security post. See the learner-gate-register
// skill. The database (20261218d_learner_gate_register.sql) decides everything: who may use it, the times, the
// location, one sign-in and one sign-out a day. This file only holds labels and helpers for the pages.

import type { BadgeTone } from "@/components/ui/badge";

export type GateSettings = {
  opens_at: string;
  arrive_by: string;
  gate_closes: string;
  close_creche: string;
  close_primary: string;
  close_secondary: string;
  close_friday: string;
  latest_pickup: string;
};

export const GATE_SETTINGS_COLUMNS = "opens_at, arrive_by, gate_closes, close_creche, close_primary, close_secondary, close_friday, latest_pickup";

export const DEFAULT_GATE_SETTINGS: GateSettings = {
  opens_at: "06:15",
  arrive_by: "07:45",
  gate_closes: "08:00",
  close_creche: "14:00",
  close_primary: "15:00",
  close_secondary: "15:00",
  close_friday: "13:00",
  latest_pickup: "17:00"
};

/** The one device an admin has approved for the gate (20261224_gate_device.sql). It may use a less exact location
 *  reading, up to its own limit; every other device keeps the 50 m rule. The database decides on every entry. */
export type ApprovedGateDevice = { name: string; maxAccuracyM: number };

export type GateDeviceRow = {
  id: string;
  name: string;
  max_accuracy_m: number;
  code_expires_at: string | null;
  approved_by_name: string | null;
  paired_at: string | null;
  paired_by_name: string | null;
  last_used_at: string | null;
  last_accuracy_m: number | null;
};
export const GATE_DEVICE_COLUMNS =
  "id, name, max_accuracy_m, code_expires_at, approved_by_name, paired_at, paired_by_name, last_used_at, last_accuracy_m";

export const GATE_DEVICE_LIMITS = [65, 100, 150, 200];

/** Holds the approved device's secret. Only the server reads it, and the browser sends it to the gate screen only. */
export const GATE_DEVICE_COOKIE = "gf_gate_device";

export type GateLogRow = {
  id: string;
  student_id: string;
  gate_date: string;
  student_name: string;
  admission_number: string | null;
  class_id: string | null;
  class_name: string | null;
  level: string | null;
  in_at: string | null;
  in_status: "on_time" | "late" | "after_gate" | null;
  in_note: string | null;
  in_by_name: string | null;
  out_at: string | null;
  out_status: "normal" | "early" | "late_pickup" | null;
  out_reason: string | null;
  collected_kind: CollectedKind | null;
  collected_by: string | null;
  out_by_name: string | null;
  corrected: boolean;
};

export const GATE_LOG_COLUMNS =
  "id, student_id, gate_date, student_name, admission_number, class_id, class_name, level, in_at, in_status, in_note, in_by_name, out_at, out_status, out_reason, collected_kind, collected_by, out_by_name, corrected";

export type CollectedKind = "guardian" | "named" | "alone" | "staff";

export const COLLECTED_LABEL: Record<CollectedKind, string> = {
  guardian: "Parent or guardian",
  named: "Someone the parent named",
  staff: "A member of staff",
  alone: "Went home on their own"
};

export const IN_STATUS: Record<string, { label: string; tone: BadgeTone }> = {
  on_time: { label: "On time", tone: "green" },
  late: { label: "Late", tone: "gold" },
  after_gate: { label: "After the gate closed", tone: "red" }
};

export const OUT_STATUS: Record<string, { label: string; tone: BadgeTone }> = {
  normal: { label: "Signed out", tone: "green" },
  early: { label: "Left early", tone: "gold" },
  late_pickup: { label: "Late pick-up", tone: "red" }
};

/** "07:45:00" or "07:45" → "7:45 am". */
export function timeLabel(t: string | null | undefined): string {
  if (!t) return "";
  const [h, m] = t.split(":").map((x) => Number(x));
  if (!Number.isFinite(h) || !Number.isFinite(m)) return t;
  const suffix = h >= 12 ? "pm" : "am";
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12}:${String(m).padStart(2, "0")} ${suffix}`;
}

/** An ISO time → "7:32 am" in Lagos. */
export function clockLabel(iso: string | null | undefined): string {
  if (!iso) return "";
  return new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Lagos", hour: "numeric", minute: "2-digit", hour12: true })
    .format(new Date(iso))
    .replace(/\s?(am|pm)$/i, (x) => ` ${x.trim().toLowerCase()}`);
}

/** An ISO time → "07:32" in Lagos (for time inputs). */
export function hhmm(iso: string | null | undefined): string {
  if (!iso) return "";
  return new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Lagos", hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(iso));
}

/** Monday = 1 … Sunday = 7, for a yyyy-mm-dd date. */
export function isoWeekday(date: string): number {
  const d = new Date(`${date}T12:00:00Z`).getUTCDay();
  return d === 0 ? 7 : d;
}

/** The closing time that applies to a level on a date (Friday is early for everyone). */
export function closingFor(s: GateSettings, level: string | null | undefined, date: string): string {
  if (isoWeekday(date) === 5) return s.close_friday;
  if (level === "creche") return s.close_creche;
  if (level === "primary") return s.close_primary;
  return s.close_secondary;
}

/** Creche and primary learners must be collected by someone (school policy). */
export function mustBeCollected(level: string | null | undefined): boolean {
  return level === "creche" || level === "primary";
}

export function gateCsv(rows: GateLogRow[]): string {
  const cell = (v: unknown) => {
    let s = v === null || v === undefined ? "" : String(v);
    if (/^[=+\-@\t\r]/.test(s)) s = `'${s}`;
    return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
  };
  const head = [
    "Date",
    "Learner",
    "Admission number",
    "Class",
    "Signed in",
    "Arrival",
    "Note",
    "Signed out",
    "Leaving",
    "Reason",
    "Collected by",
    "Name of collector",
    "Corrected by an admin"
  ];
  const lines = rows.map((r) =>
    [
      r.gate_date,
      r.student_name,
      r.admission_number,
      r.class_name,
      clockLabel(r.in_at),
      r.in_status ? IN_STATUS[r.in_status]?.label : "",
      r.in_note,
      clockLabel(r.out_at),
      r.out_status ? OUT_STATUS[r.out_status]?.label : "",
      r.out_reason,
      r.collected_kind ? COLLECTED_LABEL[r.collected_kind] : "",
      r.collected_by,
      r.corrected ? "Yes" : ""
    ]
      .map(cell)
      .join(",")
  );
  return "\uFEFF" + [head.join(","), ...lines].join("\r\n");
}

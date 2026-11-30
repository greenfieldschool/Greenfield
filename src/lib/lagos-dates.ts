// The school runs on Lagos time (WAT, UTC+1, no daylight saving). Date-only inputs are converted with
// this fixed offset so results don't depend on the server's timezone (Vercel runs in UTC).
const LAGOS_OFFSET_MS = 60 * 60 * 1000;

function isDateOnly(v: string) {
  return /^\d{4}-\d{2}-\d{2}$/.test(v);
}

/** "2026-10-14" → start of that day in Lagos, as an ISO timestamp. */
export function lagosStartOfDayIso(date: string): string | null {
  if (!isDateOnly(date)) return null;
  return new Date(`${date}T00:00:00+01:00`).toISOString();
}

/** "2026-10-14" → last second of that day in Lagos, as an ISO timestamp. */
export function lagosEndOfDayIso(date: string): string | null {
  if (!isDateOnly(date)) return null;
  return new Date(`${date}T23:59:59+01:00`).toISOString();
}

/** ISO timestamp → "YYYY-MM-DD" in Lagos, for <input type="date">. */
export function toLagosDateInput(iso: string | null | undefined): string {
  if (!iso) return "";
  const t = new Date(iso).getTime();
  if (Number.isNaN(t)) return "";
  return new Date(t + LAGOS_OFFSET_MS).toISOString().slice(0, 10);
}

/** ISO timestamp → "14 Oct 2026" in Lagos. */
export function formatLagosDate(iso: string | null | undefined): string {
  if (!iso) return "—";
  const t = new Date(iso).getTime();
  if (Number.isNaN(t)) return "—";
  // Months spelled by hand: "en-GB" gives "Sept" on some servers.
  const d = new Date(t + LAGOS_OFFSET_MS);
  const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  return `${d.getUTCDate()} ${months[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
}

/** ISO timestamp → "14 Oct 2026, 09:05" in Lagos. */
export function formatLagosDateTime(iso: string | null | undefined): string {
  const day = formatLagosDate(iso);
  if (day === "—" || !iso) return day;
  const d = new Date(new Date(iso).getTime() + LAGOS_OFFSET_MS);
  return `${day}, ${String(d.getUTCHours()).padStart(2, "0")}:${String(d.getUTCMinutes()).padStart(2, "0")}`;
}

export type SessionVisibilityInput = {
  active: boolean;
  status: string;
  starts_at: string | null;
  ends_at: string | null;
  /** The test's approval: false keeps the session hidden from learners until an admin approves (null = unknown). */
  approved?: boolean | null;
  /** The class that sits it; a session with no class is hidden from every learner until one is chosen. */
  class_id?: string | null;
};

/** Why students can or cannot see a session right now (mirrors the database access rule). */
export function sessionVisibility(s: SessionVisibilityInput, now = new Date()): { visible: boolean; reason: string } {
  if (!s.active) return { visible: false, reason: "Turned off (not active)" };
  if ("class_id" in s && !s.class_id) return { visible: false, reason: "No class chosen: pick the class that sits it" };
  if (s.status === "draft") return { visible: false, reason: "Draft — set status to active" };
  if (s.status === "closed") return { visible: false, reason: "Closed" };
  if (s.status !== "active") return { visible: false, reason: `Status is ${s.status}` };
  if (s.starts_at && new Date(s.starts_at) > now) return { visible: false, reason: `Opens ${formatLagosWhen(s.starts_at)}` };
  if (s.ends_at && new Date(s.ends_at) < now) return { visible: false, reason: `Ended ${formatLagosWhen(s.ends_at)}` };
  if (s.approved === false) return { visible: false, reason: "Waiting for the test's approval: it opens to learners as soon as an admin approves it" };
  return { visible: true, reason: "Open to learners now" };
}

/** "2026-10-14" + "09:30" → that moment in Lagos, as an ISO timestamp. Null for a bad date or time. */
export function lagosDateTimeIso(date: string, time: string): string | null {
  if (!isDateOnly(date) || !/^([01]\d|2[0-3]):[0-5]\d$/.test(time)) return null;
  return new Date(`${date}T${time}:00+01:00`).toISOString();
}

/** A session's start: the chosen time, or the start of the day when no time is given. */
export function lagosStartIso(date: string, time: string): string | null {
  return time ? lagosDateTimeIso(date, time) : lagosStartOfDayIso(date);
}

/** A session's end: the chosen time, or the end of the day when no time is given. */
export function lagosEndIso(date: string, time: string): string | null {
  return time ? lagosDateTimeIso(date, time) : lagosEndOfDayIso(date);
}

/** ISO timestamp → "HH:MM" in Lagos for <input type="time">; "" at the start or end of the day (whole-day times). */
export function toLagosTimeInput(iso: string | null | undefined): string {
  if (!iso) return "";
  const t = new Date(iso).getTime();
  if (Number.isNaN(t)) return "";
  const d = new Date(t + LAGOS_OFFSET_MS);
  const hh = d.getUTCHours();
  const mm = d.getUTCMinutes();
  const ss = d.getUTCSeconds();
  if ((hh === 0 && mm === 0 && ss === 0) || (hh === 23 && mm === 59 && ss === 59)) return "";
  return `${String(hh).padStart(2, "0")}:${String(mm).padStart(2, "0")}`;
}

/** "14 Oct 2026" for whole-day times, "14 Oct 2026, 09:30" otherwise. */
export function formatLagosWhen(iso: string | null | undefined): string {
  return toLagosTimeInput(iso) ? formatLagosDateTime(iso) : formatLagosDate(iso);
}

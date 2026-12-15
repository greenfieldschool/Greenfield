import type { SupabaseClient } from "@supabase/supabase-js";
import { fetchAllRows } from "@/lib/fetch-all";

// Staff attendance (20261127d_staff_attendance.sql): staff sign in and out on the dashboard; the database keeps the
// distance from the school building, never the position. This file is the ONE place that decides "late",
// "left early", "absent" and "school day", for the staff pages, the dashboard and the management pack.

// Everyone who signs in and out, including support staff (clerk, security, cleaner: 20261215).
export const STAFF_ROLES = ["super_admin", "admin", "teacher", "front_desk", "nurse", "clerk", "security", "cleaner"] as const;

export type HoursGroup = "teaching" | "duty" | "admin" | "cleaner" | "security";
export type Place = "on_site" | "away" | "no_location" | "not_checked" | "by_admin";
export type AbsenceReason = "sick" | "permission" | "official_duty" | "leave" | "training" | "other";

export const HOURS_GROUP_LABEL: Record<HoursGroup, string> = {
  teaching: "Teaching staff",
  duty: "Staff on duty",
  admin: "Admin staff",
  cleaner: "Cleaners",
  security: "Security"
};

export const ABSENCE_REASON_LABEL: Record<AbsenceReason, string> = {
  sick: "Sick",
  permission: "Permission from management",
  official_duty: "Official duty away from school",
  leave: "Leave",
  training: "Training",
  other: "Other"
};

export const ROLE_LABEL: Record<string, string> = {
  super_admin: "Super admin",
  admin: "Admin",
  teacher: "Teacher",
  front_desk: "Front desk",
  nurse: "Nurse",
  clerk: "Clerk",
  security: "Security",
  cleaner: "Cleaner"
};

export type StaffDay = {
  id: string;
  user_id: string | null;
  staff_name: string;
  work_date: string;
  signed_in_at: string;
  in_place: Place;
  in_distance_m: number | null;
  in_accuracy_m: number | null;
  signed_out_at: string | null;
  out_place: Place | null;
  out_distance_m: number | null;
  out_accuracy_m: number | null;
  hours_group: HoursGroup | null;
  due_in: string | null;
  due_out: string | null;
  corrected: boolean;
};

export const STAFF_DAY_COLUMNS =
  "id, user_id, staff_name, work_date, signed_in_at, in_place, in_distance_m, in_accuracy_m, signed_out_at, out_place, out_distance_m, out_accuracy_m, hours_group, due_in, due_out, corrected";

export type StaffAbsence = {
  id: string;
  user_id: string | null;
  staff_name: string;
  starts_on: string;
  ends_on: string;
  reason: AbsenceReason;
  has_document: boolean;
  note: string | null;
  recorded_by_name: string | null;
  recorded_at: string;
  withdrawn_at: string | null;
  withdrawn_by_name: string | null;
  withdrawn_reason: string | null;
};

export const ABSENCE_COLUMNS =
  "id, user_id, staff_name, starts_on, ends_on, reason, has_document, note, recorded_by_name, recorded_at, withdrawn_at, withdrawn_by_name, withdrawn_reason";

export type StaffSettings = {
  arrive_by: string;
  teaching_close: string;
  teaching_close_friday: string;
  duty_close: string;
  duty_close_friday: string;
  admin_close: string;
  admin_close_friday: string;
  require_on_site: boolean;
  counting_from: string | null;
  /** Cleaners and security have their own arrival time (20261215b); absent before that update. */
  cleaner_arrive?: string;
  cleaner_close?: string;
  cleaner_close_friday?: string;
  security_arrive?: string;
  security_close?: string;
  security_close_friday?: string;
};

export type StaffSite = { id: string; name: string; latitude: number; longitude: number; radius_m: number; active: boolean };

export type StaffPerson = {
  id: string;
  name: string;
  role: string;
  createdAt: string;
  hoursGroup: HoursGroup;
  expected: boolean;
  /** True when an admin chose the group / expected; false when it is the default for the role. */
  custom: boolean;
};

// ---------- Times (Lagos, UTC+1, no daylight saving) ----------

const LAGOS_MS = 60 * 60 * 1000;

/** ISO timestamp → minutes after midnight in Lagos. */
export function lagosMinutes(iso: string): number {
  const d = new Date(new Date(iso).getTime() + LAGOS_MS);
  return d.getUTCHours() * 60 + d.getUTCMinutes();
}

/** "07:15:00" → 435. */
export function timeMinutes(t: string | null | undefined): number | null {
  if (!t) return null;
  const m = /^(\d{1,2}):(\d{2})/.exec(t);
  return m ? Number(m[1]) * 60 + Number(m[2]) : null;
}

/** 435 → "7:15 am". */
export function clockLabel(minutes: number): string {
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  const h12 = h % 12 === 0 ? 12 : h % 12;
  return `${h12}:${String(m).padStart(2, "0")} ${h < 12 ? "am" : "pm"}`;
}

/** ISO timestamp → "7:05 am" (Lagos). */
export function timeLabel(iso: string | null | undefined): string {
  return iso ? clockLabel(lagosMinutes(iso)) : "—";
}

/** "07:15:00" → "7:15 am". */
export function settingTimeLabel(t: string | null | undefined): string {
  const m = timeMinutes(t);
  return m === null ? "—" : clockLabel(m);
}

/** "2026-11-27" → "Fri 27 Nov". Months by hand ("Sept" on some servers). */
export function dayLabel(date: string, withYear = false): string {
  const d = new Date(`${date}T00:00:00Z`);
  const days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  return `${days[d.getUTCDay()]} ${d.getUTCDate()} ${months[d.getUTCMonth()]}${withYear ? ` ${d.getUTCFullYear()}` : ""}`;
}

export function lagosToday(now = new Date()): string {
  return new Date(now.getTime() + LAGOS_MS).toISOString().slice(0, 10);
}

export function addDays(date: string, n: number): string {
  const d = new Date(`${date}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

export function isWeekday(date: string): boolean {
  const dow = new Date(`${date}T00:00:00Z`).getUTCDay();
  return dow >= 1 && dow <= 5;
}

/** "1.2 km" / "56 m". */
export function distanceLabel(m: number | null | undefined): string {
  if (m === null || m === undefined) return "";
  return m >= 1000 ? `${(m / 1000).toFixed(1)} km` : `${m} m`;
}

// ---------- Defaults and rules ----------

/** Teachers close at the teaching time; everyone else at the admin staff time, until an admin changes it. */
export function defaultHoursGroup(role: string): HoursGroup {
  if (role === "teacher") return "teaching";
  if (role === "cleaner") return "cleaner";
  if (role === "security") return "security";
  return "admin";
}

/** The arrival time for a group: cleaners and security have their own; everyone else the school's. */
export function arrivalTime(settings: StaffSettings, group: HoursGroup): string {
  if (group === "cleaner") return settings.cleaner_arrive ?? "06:45:00";
  if (group === "security") return settings.security_arrive ?? "06:30:00";
  return settings.arrive_by;
}

/** Super admin accounts (developers, the proprietress) don't sign in unless an admin switches them on. */
export function expectedByDefault(role: string): boolean {
  return role !== "super_admin";
}

/** The closing time for a group on a day, from the settings (Friday has its own). */
export function closingTime(settings: StaffSettings, group: HoursGroup, date: string): string {
  const friday = new Date(`${date}T00:00:00Z`).getUTCDay() === 5;
  if (group === "teaching") return friday ? settings.teaching_close_friday : settings.teaching_close;
  if (group === "duty") return friday ? settings.duty_close_friday : settings.duty_close;
  if (group === "cleaner") return (friday ? settings.cleaner_close_friday : settings.cleaner_close) ?? "17:00:00";
  if (group === "security") return (friday ? settings.security_close_friday : settings.security_close) ?? "18:00:00";
  return friday ? settings.admin_close_friday : settings.admin_close;
}

export type DayVerdict = {
  /** Minutes after the arrival time (0 = on time). Null when the day has no times (weekend). */
  lateBy: number | null;
  /** Minutes before the closing time. Null when not signed out or no times. */
  earlyBy: number | null;
  /** Past day with no sign-out. */
  noSignOut: boolean;
  /** Signed in or out away from school or without a location. */
  locationFlag: "away" | "no_location" | null;
};

/**
 * Late = signed in after the arrival time, to the minute ("on or before 7:15": 7:15 and 59 seconds is on time).
 * Left early = signed out before the closing time that applied that day (snapshot on the row).
 */
export function judgeDay(d: StaffDay, today: string): DayVerdict {
  const dueIn = timeMinutes(d.due_in);
  const dueOut = timeMinutes(d.due_out);
  const inAt = lagosMinutes(d.signed_in_at);
  const lateBy = dueIn === null ? null : Math.max(0, inAt - dueIn);
  const earlyBy = dueOut === null || !d.signed_out_at ? null : Math.max(0, dueOut - lagosMinutes(d.signed_out_at));
  const places = [d.in_place, d.out_place];
  const locationFlag = places.includes("away") ? "away" : places.includes("no_location") ? "no_location" : null;
  return { lateBy, earlyBy, noSignOut: !d.signed_out_at && d.work_date < today, locationFlag };
}

export function placeLabel(place: Place | null, distance: number | null, siteName?: string): string {
  switch (place) {
    case "on_site":
      return distance !== null ? `At school (${distanceLabel(distance)} from ${siteName ?? "the building"})` : "At school";
    case "away":
      return `Away from school (${distanceLabel(distance)} from ${siteName ?? "the building"})`;
    case "no_location":
      return "Location not shared";
    case "not_checked":
      return "Not checked (no school building set)";
    case "by_admin":
      return "Entered by an admin";
    default:
      return "";
  }
}

// ---------- School days ----------

export type TermDates = { starts_on: string | null; ends_on: string | null };

/**
 * A school day is a weekday inside a term (when terms have dates) that isn't marked closed. Without any term dates,
 * every weekday counts.
 */
export function makeSchoolDayCheck(terms: TermDates[], closedDays: Iterable<string>) {
  const closed = new Set(closedDays);
  const ranges = terms.filter((t): t is { starts_on: string; ends_on: string } => Boolean(t.starts_on && t.ends_on));
  return (date: string) =>
    isWeekday(date) && !closed.has(date) && (!ranges.length || ranges.some((t) => date >= t.starts_on.slice(0, 10) && date <= t.ends_on.slice(0, 10)));
}

export function daysBetween(from: string, to: string): string[] {
  const out: string[] = [];
  for (let d = from, i = 0; d <= to && i < 400; d = addDays(d, 1), i++) out.push(d);
  return out;
}

export function absenceOn(absences: StaffAbsence[], userId: string, date: string): StaffAbsence | null {
  return absences.find((a) => !a.withdrawn_at && a.user_id === userId && a.starts_on <= date && a.ends_on >= date) ?? null;
}

// ---------- Summary per person over a range ----------

export type PersonSummary = {
  person: StaffPerson;
  /** School days the person was expected (finished days only, from the counting start and their account). */
  expectedDays: number;
  /** Expected days they signed in. */
  daysIn: number;
  /** Expected days covered by an absence (not counted against them). */
  excused: number;
  /** Expected days with no sign-in and no absence. */
  absentNoReason: number;
  signIns: number;
  late: number;
  lateMinutes: number;
  leftEarly: number;
  noSignOut: number;
  locationFlags: number;
};

export type AttendanceData = {
  settings: StaffSettings | null;
  sites: StaffSite[];
  people: StaffPerson[];
  days: StaffDay[];
  absences: StaffAbsence[];
  closedDays: Array<{ day: string; reason: string }>;
  terms: TermDates[];
  /** A read failed: most likely the database update hasn't been run. */
  missing: boolean;
};

export function summarise(data: AttendanceData, from: string, to: string, today: string): PersonSummary[] {
  const isSchoolDay = makeSchoolDayCheck(data.terms, data.closedDays.map((c) => c.day));
  const countFrom = data.settings?.counting_from ?? null;
  // Today isn't finished: people may still arrive, so absences count up to yesterday.
  const lastFinished = to < today ? to : addDays(today, -1);
  const byPerson = new Map<string, StaffDay[]>();
  for (const d of data.days) {
    if (!d.user_id || d.work_date < from || d.work_date > to) continue;
    const list = byPerson.get(d.user_id) ?? [];
    list.push(d);
    byPerson.set(d.user_id, list);
  }
  return data.people
    .filter((p) => p.expected)
    .map((person) => {
      const mine = byPerson.get(person.id) ?? [];
      const signedDays = new Set(mine.map((d) => d.work_date));
      const start = [from, countFrom ?? "9999-12-31", person.createdAt.slice(0, 10)].sort().reverse()[0];
      const counted = countFrom && start <= lastFinished ? daysBetween(start, lastFinished).filter(isSchoolDay) : [];
      let excused = 0;
      let absentNoReason = 0;
      let daysIn = 0;
      for (const date of counted) {
        if (signedDays.has(date)) daysIn++;
        else if (absenceOn(data.absences, person.id, date)) excused++;
        else absentNoReason++;
      }
      let late = 0;
      let lateMinutes = 0;
      let leftEarly = 0;
      let noSignOut = 0;
      let locationFlags = 0;
      for (const d of mine) {
        const v = judgeDay(d, today);
        if (v.lateBy && v.lateBy > 0) {
          late++;
          lateMinutes += v.lateBy;
        }
        if (v.earlyBy && v.earlyBy > 0) leftEarly++;
        if (v.noSignOut) noSignOut++;
        if (v.locationFlag) locationFlags++;
      }
      return {
        person,
        expectedDays: counted.length,
        daysIn,
        excused,
        absentNoReason,
        signIns: mine.length,
        late,
        lateMinutes,
        leftEarly,
        noSignOut,
        locationFlags
      };
    });
}

/** Attendance = days signed in ÷ (expected days − excused days). */
export function attendanceRate(s: Pick<PersonSummary, "daysIn" | "expectedDays" | "excused">): number | null {
  const base = s.expectedDays - s.excused;
  return base > 0 ? Math.round((s.daysIn / base) * 1000) / 10 : null;
}

/** On time = sign-ins on school days that weren't late ÷ sign-ins on school days (weekends aren't judged). */
export function onTimeRate(rows: StaffDay[], today: string): number | null {
  const judged = rows.filter((d) => d.due_in);
  if (!judged.length) return null;
  const onTime = judged.filter((d) => (judgeDay(d, today).lateBy ?? 0) === 0).length;
  return Math.round((onTime / judged.length) * 1000) / 10;
}

// ---------- Loading ----------

type Row = Record<string, unknown>;

/** Everything the staff attendance pages need for a range of days (inclusive), read as the signed-in user. */
export async function loadAttendanceData(supabase: SupabaseClient, from: string, to: string): Promise<AttendanceData> {
  const [settingsRes, sitesRes, peopleRes, profiles, days, absencesRes, closedRes, termsRes] = await Promise.all([
    supabase.from("staff_attendance_settings").select("*").maybeSingle(),
    supabase.from("staff_attendance_sites").select("id, name, latitude, longitude, radius_m, active").order("created_at"),
    supabase.from("staff_attendance_people").select("user_id, hours_group, expected"),
    fetchAllRows<Row>(() => supabase.from("profiles").select("id, role, full_name, email, created_at").in("role", [...STAFF_ROLES]).order("id")),
    fetchAllRows<StaffDay>(
      () => supabase.from("staff_attendance").select(STAFF_DAY_COLUMNS).gte("work_date", from).lte("work_date", to).order("id"),
      1000,
      100000
    ),
    supabase.from("staff_absences").select(ABSENCE_COLUMNS).lte("starts_on", to).gte("ends_on", from).order("starts_on", { ascending: false }).limit(2000),
    supabase.from("staff_attendance_closed_days").select("day, reason").gte("day", from).lte("day", to).order("day"),
    supabase.from("academic_terms").select("starts_on, ends_on")
  ]);
  const overrides = new Map(((peopleRes.data ?? []) as Array<{ user_id: string; hours_group: HoursGroup; expected: boolean }>).map((r) => [r.user_id, r] as const));
  const people: StaffPerson[] = profiles
    .map((p) => {
      const role = String(p.role);
      const o = overrides.get(String(p.id));
      return {
        id: String(p.id),
        name: String(p.full_name || p.email || "Staff member"),
        role,
        createdAt: String(p.created_at ?? "2000-01-01"),
        hoursGroup: o?.hours_group ?? defaultHoursGroup(role),
        expected: o ? o.expected : expectedByDefault(role),
        custom: Boolean(o)
      };
    })
    .sort((a, b) => a.name.localeCompare(b.name));
  return {
    settings: (settingsRes.data as StaffSettings | null) ?? null,
    sites: ((sitesRes.data ?? []) as StaffSite[]).map((s) => ({ ...s, latitude: Number(s.latitude), longitude: Number(s.longitude) })),
    people,
    days,
    absences: (absencesRes.data ?? []) as StaffAbsence[],
    closedDays: (closedRes.data ?? []) as Array<{ day: string; reason: string }>,
    terms: (termsRes.data ?? []) as TermDates[],
    missing: Boolean(settingsRes.error || sitesRes.error || absencesRes.error)
  };
}

export type MyToday = {
  missing: boolean;
  today: string;
  day: StaffDay | null;
  settings: StaffSettings | null;
  hasSite: boolean;
  siteName: string | null;
  expected: boolean;
  hoursGroup: HoursGroup;
  /** Arrival and closing time today; null on weekends. */
  dueIn: string | null;
  dueOut: string | null;
  closedReason: string | null;
  absence: StaffAbsence | null;
};

/** The signed-in person's day today, for the sign-in card (dashboard and Sign in and out page). */
export async function loadMyToday(supabase: SupabaseClient, userId: string, role: string): Promise<MyToday> {
  const today = lagosToday();
  const [settingsRes, sitesRes, personRes, dayRes, closedRes, absenceRes] = await Promise.all([
    supabase.from("staff_attendance_settings").select("*").maybeSingle(),
    supabase.from("staff_attendance_sites").select("name").eq("active", true).limit(5),
    supabase.from("staff_attendance_people").select("hours_group, expected").eq("user_id", userId).maybeSingle(),
    supabase.from("staff_attendance").select(STAFF_DAY_COLUMNS).eq("user_id", userId).eq("work_date", today).maybeSingle(),
    supabase.from("staff_attendance_closed_days").select("reason").eq("day", today).maybeSingle(),
    supabase.from("staff_absences").select(ABSENCE_COLUMNS).eq("user_id", userId).is("withdrawn_at", null).lte("starts_on", today).gte("ends_on", today).limit(1)
  ]);
  const settings = (settingsRes.data as StaffSettings | null) ?? null;
  const person = personRes.data as { hours_group: HoursGroup; expected: boolean } | null;
  const hoursGroup = person?.hours_group ?? defaultHoursGroup(role);
  const sites = (sitesRes.data ?? []) as Array<{ name: string }>;
  const weekday = isWeekday(today);
  return {
    missing: Boolean(settingsRes.error || dayRes.error),
    today,
    day: (dayRes.data as StaffDay | null) ?? null,
    settings,
    hasSite: sites.length > 0,
    siteName: sites.length === 1 ? sites[0].name : null,
    expected: person ? person.expected : expectedByDefault(role),
    hoursGroup,
    dueIn: settings && weekday ? arrivalTime(settings, hoursGroup) : null,
    dueOut: settings && weekday ? closingTime(settings, hoursGroup, today) : null,
    closedReason: (closedRes.data as { reason: string } | null)?.reason ?? null,
    absence: ((absenceRes.data ?? []) as StaffAbsence[])[0] ?? null
  };
}

/** Database messages from the staff attendance functions are already written for people; anything else isn't. */
export function attendanceErrorMessage(message: string | undefined): string {
  const m = message ?? "";
  if (/does not exist|schema cache|Could not find the function/i.test(m)) {
    return "Staff sign-in needs a database update. Ask the person who looks after the website to run it.";
  }
  if (/permission denied|row-level security/i.test(m)) return "You don't have permission to do that.";
  return m.replace(/^.*?ERROR:\s*/i, "") || "Something went wrong. Please try again.";
}

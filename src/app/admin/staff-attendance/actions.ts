"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { attendanceErrorMessage } from "@/lib/staff-attendance";

// Admin actions for staff attendance. Every write goes through a database function that checks the person is an
// admin and logs the change; nothing here decides permission.

const BASE = "/admin/staff-attendance";

function str(f: FormData, k: string): string {
  return String(f.get(k) ?? "").trim();
}

/** Back to the page (and its filters) the form came from. */
function backTo(f: FormData): string {
  const s = str(f, "return_to");
  return s.startsWith(BASE) ? s : BASE;
}

function back(path: string, message: string, type: "success" | "error" = "success"): never {
  const sep = path.includes("?") ? "&" : "?";
  redirect(`${path}${sep}toast=${encodeURIComponent(message)}&toast_type=${type}`);
}

function client(path: string) {
  const supabase = getSupabaseServerClient();
  if (!supabase) back(path, "Server error — please try again later.", "error");
  return supabase;
}

function refresh() {
  revalidatePath(BASE, "layout");
  revalidatePath("/admin/my-attendance");
  revalidatePath("/admin");
}

const isDate = (v: string) => /^\d{4}-\d{2}-\d{2}$/.test(v);
const isTime = (v: string) => /^\d{2}:\d{2}$/.test(v);

/** "2026-11-27" + "07:05" → a Lagos timestamp. */
function lagosAt(date: string, time: string): string {
  return `${date}T${time}:00+01:00`;
}

export async function correctDay(f: FormData) {
  const path = backTo(f);
  const user = str(f, "user_id");
  const date = str(f, "date");
  const remove = f.get("remove") === "on";
  const tin = str(f, "time_in");
  const tout = str(f, "time_out");
  const reason = str(f, "reason");
  if (!isDate(date)) back(path, "Choose the day.", "error");
  if (!remove && !isTime(tin)) back(path, "Enter the time they arrived.", "error");
  if (!remove && tout && !isTime(tout)) back(path, "Enter the time they left, or leave it empty.", "error");
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_attendance_correct", {
    p_user: user,
    p_day: date,
    p_in: remove ? null : lagosAt(date, tin),
    p_out: remove || !tout ? null : lagosAt(date, tout),
    p_reason: reason
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, remove ? "Sign-in removed. The change is in the log." : "Day corrected. The change is in the log.");
}

export async function recordAbsence(f: FormData) {
  const path = backTo(f);
  const from = str(f, "from");
  const to = str(f, "to") || from;
  if (!str(f, "user_id")) back(path, "Choose the member of staff.", "error");
  if (!isDate(from) || !isDate(to)) back(path, "Choose the first and last day.", "error");
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_absence_record", {
    p_user: str(f, "user_id"),
    p_from: from,
    p_to: to,
    p_reason: str(f, "reason"),
    p_has_document: f.get("has_document") === "on",
    p_note: str(f, "note") || null
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, "Absence recorded.");
}

export async function withdrawAbsence(f: FormData) {
  const path = backTo(f);
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_absence_withdraw", { p_id: str(f, "absence_id"), p_reason: str(f, "reason") });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, "Absence withdrawn. It stays in the log.");
}

export async function setClosedDay(f: FormData) {
  const path = backTo(f);
  const day = str(f, "day");
  if (!isDate(day)) back(path, "Choose the day.", "error");
  const open = f.get("open") === "1";
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_attendance_set_closed_day", { p_day: day, p_reason: open ? null : str(f, "reason") });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, open ? "The school is open that day again." : "Day marked as closed. Nobody is expected to sign in.");
}

export async function saveSettings(f: FormData) {
  const path = backTo(f);
  const keys = ["arrive_by", "teaching_close", "teaching_close_friday", "duty_close", "duty_close_friday", "admin_close", "admin_close_friday"];
  for (const k of keys) if (!isTime(str(f, k))) back(path, "Fill in every time.", "error");
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_attendance_save_settings", {
    p_arrive_by: str(f, "arrive_by"),
    p_teaching_close: str(f, "teaching_close"),
    p_teaching_close_friday: str(f, "teaching_close_friday"),
    p_duty_close: str(f, "duty_close"),
    p_duty_close_friday: str(f, "duty_close_friday"),
    p_admin_close: str(f, "admin_close"),
    p_admin_close_friday: str(f, "admin_close_friday"),
    // Compound-only is school policy, not a setting (15 Dec 2026): always on.
    p_require_on_site: true
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, "Times saved. They apply from the next sign-in; past days keep the times they had.");
}

/** Cleaners' and security's own arrival and closing times (20261215b). */
export async function saveGroupHours(f: FormData) {
  const path = backTo(f);
  const group = str(f, "group");
  if (group !== "cleaner" && group !== "security") back(path, "Choose cleaners or security.", "error");
  for (const k of ["arrive", "close", "close_friday"]) if (!isTime(str(f, k))) back(path, "Fill in every time.", "error");
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_attendance_save_group_hours", {
    p_group: group,
    p_arrive: str(f, "arrive"),
    p_close: str(f, "close"),
    p_close_friday: str(f, "close_friday")
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, `${group === "cleaner" ? "Cleaners'" : "Security's"} times saved. They apply from the next sign-in.`);
}

export async function saveSite(f: FormData) {
  const path = backTo(f);
  const lat = Number(str(f, "latitude"));
  const lng = Number(str(f, "longitude"));
  const radius = Math.round(Number(str(f, "radius_m")));
  if (!str(f, "latitude") || !str(f, "longitude") || !Number.isFinite(lat) || !Number.isFinite(lng)) {
    back(path, "Set the building's location: press \"Use my location here\" while standing at the building, or paste it from Google Maps.", "error");
  }
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_attendance_save_site", {
    p_id: str(f, "site_id") || null,
    p_name: str(f, "name"),
    p_latitude: lat,
    p_longitude: lng,
    p_radius_m: Number.isFinite(radius) ? radius : null,
    p_active: f.get("active") !== "off"
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, "School building saved. Sign-ins are now checked against it.");
}

export async function setPerson(f: FormData) {
  const path = backTo(f);
  const supabase = client(path);
  const { error } = await supabase.rpc("staff_attendance_set_person", {
    p_user: str(f, "user_id"),
    p_hours_group: str(f, "hours_group"),
    p_expected: f.get("expected") === "on"
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  refresh();
  back(path, "Saved.");
}

"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { attendanceErrorMessage, distanceLabel, timeLabel } from "@/lib/staff-attendance";

function safeReturn(v: FormDataEntryValue | null): string {
  const s = String(v ?? "");
  return s === "/admin" || s.startsWith("/admin/") ? s.split("?")[0] : "/admin/my-attendance";
}

function back(path: string, message: string, type: "success" | "error" | "info" = "success"): never {
  redirect(`${path}?toast=${encodeURIComponent(message)}&toast_type=${type}`);
}

function num(v: FormDataEntryValue | null): number | null {
  const s = String(v ?? "").trim();
  if (!s) return null;
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
}

// Sign in or out. The database works out the distance from the school building and keeps only that.
export async function signAction(formData: FormData) {
  const path = safeReturn(formData.get("return_to"));
  const action = formData.get("action") === "out" ? "out" : "in";
  const supabase = getSupabaseServerClient();
  if (!supabase) back(path, "Server error — please try again later.", "error");
  const { data, error } = await supabase.rpc("staff_sign", {
    p_action: action,
    p_lat: num(formData.get("lat")),
    p_lng: num(formData.get("lng")),
    p_accuracy: num(formData.get("accuracy"))
  });
  if (error) back(path, attendanceErrorMessage(error.message), "error");
  const r = (data ?? {}) as { at?: string; place?: string; distance_m?: number | null; site_name?: string | null };
  const when = `${action === "in" ? "Signed in" : "Signed out"} at ${timeLabel(r.at ?? new Date().toISOString())}`;
  const where =
    r.place === "on_site"
      ? "You're at school."
      : r.place === "away"
        ? `You were ${distanceLabel(r.distance_m)} from ${r.site_name ?? "the school building"}, so admins will see it as away from school.`
        : r.place === "no_location"
          ? "Your location wasn't checked."
          : "";
  revalidatePath("/admin");
  revalidatePath("/admin/my-attendance");
  revalidatePath("/admin/staff-attendance");
  back(path, `${when}. ${where}`.trim(), r.place === "away" || r.place === "no_location" ? "info" : "success");
}

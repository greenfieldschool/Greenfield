"use server";

import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import { getSupabaseServerClient } from "@/lib/supabase/server";

// Admin actions for the learner gate register. The database functions check that the caller is an admin.

function back(path: string, toast: string, type: "success" | "error" = "success"): never {
  const sep = path.includes("?") ? "&" : "?";
  redirect(`${path}${sep}toast=${encodeURIComponent(toast)}&toast_type=${type}`);
}

function safePath(raw: FormDataEntryValue | null, fallback: string) {
  const p = String(raw ?? "");
  return p.startsWith("/admin/gate-register") && !p.startsWith("//") ? p : fallback;
}

function friendly(message: string) {
  if (/permission denied|Only admins/i.test(message)) return "Only admins can do that.";
  if (/does not exist|schema cache/i.test(message)) return "The gate register needs its database update (20261218d).";
  return message;
}

const time = (v: FormDataEntryValue | null) => {
  const s = String(v ?? "").trim();
  return /^\d{2}:\d{2}$/.test(s) ? s : null;
};

export async function correctGateDayAction(formData: FormData) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return;
  const student = String(formData.get("student_id") ?? "");
  const date = String(formData.get("date") ?? "");
  const here = safePath(formData.get("return_to"), `/admin/gate-register/correct?student=${student}&date=${date}`);
  const done = `/admin/gate-register?date=${encodeURIComponent(date)}`;
  const { error } = await supabase.rpc("learner_gate_correct", {
    p_student: student,
    p_date: date,
    p_in: time(formData.get("in_time")),
    p_out: time(formData.get("out_time")),
    p_reason: String(formData.get("reason") ?? "").slice(0, 300),
    p_collected_kind: String(formData.get("collected_kind") ?? "") || null,
    p_collected_by: String(formData.get("collected_by") ?? "").slice(0, 120) || null
  });
  if (error) back(here, friendly(error.message), "error");
  revalidatePath("/admin/gate-register");
  back(done, "The day is corrected and the change is in the log.");
}

export async function saveGateSettingsAction(formData: FormData) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return;
  const here = "/admin/gate-register/settings";
  const { error } = await supabase.rpc("learner_gate_save_settings", {
    p_opens_at: time(formData.get("opens_at")),
    p_arrive_by: time(formData.get("arrive_by")),
    p_gate_closes: time(formData.get("gate_closes")),
    p_close_creche: time(formData.get("close_creche")),
    p_close_primary: time(formData.get("close_primary")),
    p_close_secondary: time(formData.get("close_secondary")),
    p_close_friday: time(formData.get("close_friday")),
    p_latest_pickup: time(formData.get("latest_pickup"))
  });
  if (error) back(here, friendly(error.message), "error");
  revalidatePath("/admin/gate-register");
  back(here, "Gate times saved.");
}

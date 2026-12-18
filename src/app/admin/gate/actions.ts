"use server";

import { getSupabaseServerClient } from "@/lib/supabase/server";
import type { CollectedKind } from "@/lib/learner-gate";

// The gate screen's actions. They return results instead of redirecting, so the guard stays on one quick screen.
// The database functions check who is asking (Security or admin), the location and the times; nothing here decides.

export type GateMatch = {
  student_id: string;
  name: string;
  class_name: string | null;
  level: string | null;
  admission_number: string | null;
  photo_url: string | null;
  signed_in_at: string | null;
  signed_out_at: string | null;
  guardians: { name: string; relationship: string | null }[];
};

export type GateTap = {
  log_id: string;
  name: string;
  class_name: string | null;
  action: "in" | "out";
  at: string;
  status: string | null;
  can_undo: boolean;
};

function plain(message: string | undefined): string {
  const m = (message ?? "").trim();
  if (!m) return "Something went wrong. Please try again.";
  if (/permission denied|not allowed|JWT|row-level security/i.test(m)) return "Only security staff and admins can use the gate register.";
  if (/function .* does not exist|relation .* does not exist|schema cache/i.test(m)) {
    return "The gate register needs its database update (20261218d_learner_gate_register.sql). Ask the person who looks after the website.";
  }
  if (/fetch failed|network/i.test(m)) return "No connection. Check the internet and try again.";
  return m;
}

export async function findLearners(code: string): Promise<{ ok: true; matches: GateMatch[] } | { ok: false; error: string }> {
  const supabase = getSupabaseServerClient();
  if (!supabase) return { ok: false, error: "The website isn't connected to its database." };
  const cleaned = String(code ?? "").slice(0, 40);
  const { data, error } = await supabase.rpc("learner_gate_find", { p_code: cleaned });
  if (error) return { ok: false, error: plain(error.message) };
  return { ok: true, matches: ((data ?? []) as GateMatch[]).map((m) => ({ ...m, guardians: Array.isArray(m.guardians) ? m.guardians : [] })) };
}

export type SignInput = {
  studentId: string;
  action: "in" | "out";
  lat: number | null;
  lng: number | null;
  accuracy: number | null;
  reason?: string;
  collectedKind?: CollectedKind | "";
  collectedBy?: string;
};

export async function signLearner(
  input: SignInput
): Promise<{ ok: true; name: string; status: string; at: string } | { ok: false; error: string }> {
  const supabase = getSupabaseServerClient();
  if (!supabase) return { ok: false, error: "The website isn't connected to its database." };
  const num = (v: number | null) => (typeof v === "number" && Number.isFinite(v) ? v : null);
  const { data, error } = await supabase.rpc("learner_gate_sign", {
    p_student: input.studentId,
    p_action: input.action === "out" ? "out" : "in",
    p_lat: num(input.lat),
    p_lng: num(input.lng),
    p_accuracy: num(input.accuracy),
    p_reason: (input.reason ?? "").slice(0, 300) || null,
    p_collected_kind: input.action === "out" ? input.collectedKind || null : null,
    p_collected_by: input.action === "out" ? (input.collectedBy ?? "").slice(0, 120) || null : null
  });
  if (error) return { ok: false, error: plain(error.message) };
  const j = (data ?? {}) as { name?: string; status?: string; at?: string };
  return { ok: true, name: j.name ?? "", status: j.status ?? "", at: j.at ?? new Date().toISOString() };
}

export async function recentTaps(): Promise<GateTap[]> {
  const supabase = getSupabaseServerClient();
  if (!supabase) return [];
  const { data } = await supabase.rpc("learner_gate_my_recent");
  return (data ?? []) as GateTap[];
}

export async function undoTap(logId: string, action: "in" | "out"): Promise<{ ok: true } | { ok: false; error: string }> {
  const supabase = getSupabaseServerClient();
  if (!supabase) return { ok: false, error: "The website isn't connected to its database." };
  const { error } = await supabase.rpc("learner_gate_undo", { p_log: logId, p_action: action === "out" ? "out" : "in" });
  if (error) return { ok: false, error: plain(error.message) };
  return { ok: true };
}

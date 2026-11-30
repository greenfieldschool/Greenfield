"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { lagosEndIso, lagosStartIso } from "@/lib/lagos-dates";
import { resilienceError } from "@/lib/exam-resilience";

// Moving an exam, lock settings, setting an attempt aside, letting a learner back in and re-marking. The database
// checks who may do each (docs/migrations/20261130_exam_resilience.sql) and logs it; these only pass the form on.

function backTo(fd: FormData) {
  const b = String(fd.get("back") ?? "");
  return b.startsWith("/admin/exams/sessions/") ? b : "/admin/exams/sessions";
}

function go(url: string, message: string, type: "success" | "error" = "success"): never {
  const [path, hash] = url.split("#");
  redirect(`${path}${path.includes("?") ? "&" : "?"}toast=${encodeURIComponent(message)}&toast_type=${type}${hash ? `#${hash}` : ""}`);
}

function refresh(sessionId: string) {
  revalidatePath(`/admin/exams/sessions/${sessionId}`);
  revalidatePath(`/admin/exams/sessions/${sessionId}/attempts`);
  revalidatePath("/admin/exams/sessions");
  revalidatePath("/portal/exams");
}

const text = (fd: FormData, k: string) => String(fd.get(k) ?? "").trim();

export async function moveSessionAction(fd: FormData) {
  const back = backTo(fd);
  const sessionId = text(fd, "session_id");
  const startDate = text(fd, "start_date");
  const endDate = text(fd, "end_date");
  if (!startDate || !endDate) go(back, "Choose the new start and end dates.", "error");
  const starts = lagosStartIso(startDate, text(fd, "start_time"));
  const ends = lagosEndIso(endDate, text(fd, "end_time"));
  if (!starts || !ends) go(back, "Check the new dates and times.", "error");
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The school system is not available.", "error");
  const { data, error } = await supabase!.rpc("exam_move_session", {
    p_session: sessionId,
    p_starts_at: starts,
    p_ends_at: ends,
    p_reason: text(fd, "reason") || null,
    p_note: text(fd, "note") || null
  });
  if (error) go(back, resilienceError(error.message), "error");
  refresh(sessionId);
  const paused = Number(data ?? 0);
  go(
    back,
    paused
      ? `Exam moved. ${paused} learner${paused === 1 ? " was" : "s were"} paused and will carry on with the time they had left; unlock them in the exam room when it reopens.`
      : "Exam moved. The class has been told on the portal."
  );
}

export async function setLockSettingsAction(fd: FormData) {
  const back = backTo(fd);
  const sessionId = text(fd, "session_id");
  const away = text(fd, "away");
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The school system is not available.", "error");
  const { data, error } = await supabase!.rpc("exam_set_lock_settings", {
    p_session: sessionId,
    p_away_seconds: away === "off" ? null : Number(away),
    p_lock_on_cutoff: text(fd, "cutoff") !== "off",
    p_reason: text(fd, "reason") || null,
    p_note: text(fd, "note") || null
  });
  if (error) go(back, resilienceError(error.message), "error");
  refresh(sessionId);
  const n = Number(data ?? 0);
  go(back, n ? `Lock settings saved. They apply now to the ${n} learner${n === 1 ? "" : "s"} writing, and it is in their record.` : "Lock settings saved.");
}

export async function setAsideAttemptAction(fd: FormData) {
  const back = backTo(fd);
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The school system is not available.", "error");
  const { error } = await supabase!.rpc("exam_set_aside_attempt", {
    p_attempt: text(fd, "attempt_id"),
    p_reason: text(fd, "reason") || null,
    p_note: text(fd, "note") || null
  });
  if (error) go(back, resilienceError(error.message), "error");
  refresh(text(fd, "session_id"));
  go(back, "Attempt set aside and kept on record. The learner can start the exam again while the session is open.");
}

export async function letBackInAction(fd: FormData) {
  const back = backTo(fd);
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The school system is not available.", "error");
  const minutes = Number(text(fd, "minutes") || "0");
  const { error } = await supabase!.rpc("exam_let_back_in", {
    p_attempt: text(fd, "attempt_id"),
    p_reason: text(fd, "reason") || null,
    p_note: text(fd, "note") || null,
    p_minutes: Number.isFinite(minutes) ? minutes : 0
  });
  if (error) go(back, resilienceError(error.message), "error");
  refresh(text(fd, "session_id"));
  go(back, `Let back in${minutes ? ` with ${minutes} extra minutes` : ""}. The learner opens the exam again and carries on with their saved answers.`);
}

export async function remarkAction(fd: FormData) {
  const back = backTo(fd);
  const sessionId = text(fd, "session_id");
  const one = text(fd, "attempt_id");
  const supabase = getSupabaseServerClient();
  if (!supabase) go(back, "The school system is not available.", "error");
  const { data, error } = await supabase!.rpc("exam_remark_attempts", {
    p_session: sessionId,
    p_attempts: one ? [one] : null,
    p_reason: text(fd, "reason") || null,
    p_note: text(fd, "note") || null
  });
  if (error) go(back, resilienceError(error.message), "error");
  refresh(sessionId);
  const rows = (data ?? []) as Array<{ old_obtained: number; new_obtained: number; old_max: number; new_max: number }>;
  const changed = rows.filter((r) => Number(r.old_obtained) !== Number(r.new_obtained) || Number(r.old_max) !== Number(r.new_max)).length;
  if (!rows.length) go(back, "No handed-in attempts to mark again.", "error");
  if (one) {
    const r = rows[0];
    go(back, `Marked again: ${Number(r.old_obtained)}/${Number(r.old_max)} → ${Number(r.new_obtained)}/${Number(r.new_max)}.`);
  }
  go(back, `${rows.length} attempt${rows.length === 1 ? "" : "s"} marked again; ${changed} score${changed === 1 ? "" : "s"} changed. If you copied scores to the result sheet, copy them again.`);
}

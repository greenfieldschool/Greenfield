import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseServerClient } from "@/lib/supabase/server";

// Hands the exam in. The page sends every answer still waiting on the device with it, so the learner submits once
// and nothing is left behind: { attemptId, answers?: [{ questionId, answer, rev }] }.
// Reply: { ok: true } or { ok: false, state?: "locked" | "closed" | "time_up", error }.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function POST(request: NextRequest) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return NextResponse.json({ ok: false, error: "The school system is not available." }, { status: 503 });

  const body = (await request.json().catch(() => null)) as
    | { attemptId?: string; answers?: Array<{ questionId?: string; answer?: unknown; rev?: unknown }> }
    | null;
  const attemptId = String(body?.attemptId ?? "").trim();
  if (!UUID.test(attemptId)) return NextResponse.json({ ok: false, error: "Attempt not found" }, { status: 400 });

  const answers = (Array.isArray(body?.answers) ? body!.answers : [])
    .slice(0, 500)
    .filter((x) => UUID.test(String(x?.questionId ?? "")))
    .map((x) => {
      const a = x?.answer;
      const value = a && typeof a === "object" && "value" in a ? (a as { value?: unknown }).value : undefined;
      return {
        question_id: String(x.questionId),
        answer: a === null || a === undefined ? null : { value: typeof value === "string" ? value.slice(0, 20000) : "" },
        rev: Math.max(0, Math.floor(Number(x?.rev) || 0))
      };
    });

  if (answers.length) {
    const { data, error } = await supabase.rpc("exam_save_answers", { p_attempt: attemptId, p_answers: answers });
    if (error && !/could not find the function|schema cache/i.test(error.message)) {
      return NextResponse.json({ ok: false, error: error.message }, { status: 400 });
    }
    const state = (data as { state?: string } | null)?.state ?? "ok";
    if (!error && state !== "ok" && state !== "submitted") {
      return NextResponse.json({ ok: false, state, error: state }, { status: 409 });
    }
  }

  const { error } = await supabase.rpc("submit_exam_attempt", { attempt_uuid: attemptId });
  if (error) {
    const state = /locked/i.test(error.message) ? "locked" : /not accessible/i.test(error.message) ? "closed" : undefined;
    return NextResponse.json({ ok: false, state, error: error.message }, { status: 400 });
  }
  return NextResponse.json({ ok: true });
}

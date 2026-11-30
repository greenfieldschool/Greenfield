import { NextResponse, type NextRequest } from "next/server";
import { getSupabaseServerClient } from "@/lib/supabase/server";

// Saves a batch of answers from the learner's device: { attemptId, answers: [{ questionId, answer, rev }] }.
// The database keeps the newest version of each answer and never touches marks (exam_save_answers,
// docs/migrations/20261130_exam_resilience.sql). Pages opened before the update send one answer at a time
// ({ attemptId, questionId, answer }); that still works.
// Reply: { ok, state: "ok" | "locked" | "submitted" | "closed" | "time_up", saved: { questionId: rev }, rejected: [] }.

type Item = { questionId: string; answer: unknown; rev: number };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function cleanAnswer(a: unknown) {
  if (a === null || a === undefined) return null;
  const value = typeof a === "object" && a && "value" in a ? (a as { value?: unknown }).value : undefined;
  return { value: typeof value === "string" ? value.slice(0, 20000) : "" };
}

export async function POST(request: NextRequest) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return NextResponse.json({ ok: false, error: "The school system is not available." }, { status: 503 });

  const body = (await request.json().catch(() => null)) as
    | { attemptId?: string; questionId?: string; answer?: unknown; answers?: Array<{ questionId?: string; answer?: unknown; rev?: unknown }> }
    | null;
  const attemptId = String(body?.attemptId ?? "").trim();
  if (!UUID.test(attemptId)) return NextResponse.json({ ok: false, error: "Attempt not found" }, { status: 400 });

  const items: Item[] = Array.isArray(body?.answers)
    ? body!.answers
        .slice(0, 500)
        .map((x) => ({ questionId: String(x?.questionId ?? ""), answer: cleanAnswer(x?.answer), rev: Math.max(0, Math.floor(Number(x?.rev) || 0)) }))
        .filter((x) => UUID.test(x.questionId))
    : body?.questionId
      ? [{ questionId: String(body.questionId), answer: cleanAnswer(body.answer), rev: Date.now() }]
      : [];
  if (!items.length) return NextResponse.json({ ok: true, state: "ok", saved: {}, rejected: [] });

  const { data, error } = await supabase.rpc("exam_save_answers", {
    p_attempt: attemptId,
    p_answers: items.map((x) => ({ question_id: x.questionId, answer: x.answer, rev: x.rev }))
  });

  if (error && /could not find the function|schema cache/i.test(error.message)) {
    // Before the 30 Nov 2026 database update: save one by one, the old way.
    const saved: Record<string, number> = {};
    for (const x of items) {
      const { error: e } = await supabase
        .from("exam_attempt_answers")
        .upsert({ attempt_id: attemptId, question_id: x.questionId, answer: x.answer }, { onConflict: "attempt_id,question_id" });
      if (e) {
        const state = /time is up/i.test(e.message) ? "time_up" : "locked";
        return NextResponse.json({ ok: true, state, saved, rejected: [] });
      }
      saved[x.questionId] = x.rev;
    }
    return NextResponse.json({ ok: true, state: "ok", saved, rejected: [] });
  }
  if (error) return NextResponse.json({ ok: false, error: error.message }, { status: 400 });

  const result = (data ?? {}) as { state?: string; saved?: Record<string, number>; rejected?: string[] };
  return NextResponse.json({ ok: true, state: result.state ?? "ok", saved: result.saved ?? {}, rejected: result.rejected ?? [] });
}

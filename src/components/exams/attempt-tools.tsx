import { AlertTriangle, Archive, CloudOff, RotateCcw, ShieldCheck, Sigma } from "lucide-react";
import type { getSupabaseServerClient } from "@/lib/supabase/server";
import SubmitButton from "@/components/submit-button";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { formatLagosDateTime } from "@/lib/lagos-dates";
import {
  ATTEMPT_REASONS,
  REMARK_REASONS,
  awayRule,
  cutoffRule,
  resilienceError,
  type AttemptReason,
  type LockSettings
} from "@/lib/exam-resilience";
import { letBackInAction, remarkAction, setAsideAttemptAction } from "@/lib/exam-resilience-actions";
import { eventLine, type SessionEvent } from "@/components/exams/session-schedule-panels";

// The admin Attempts page, after the exam: the conditions it was sat under (for an auditor), "Check for lost
// answers" with what each learner's attempt holds, and the ways to put it right: mark again from the stored answers
// (admins and the paper's teacher), let a learner back in to finish with extra time, or set the attempt aside so they
// sit again (admins). Set-aside attempts are listed at the end. docs/migrations/20261130_exam_resilience.sql.

type Supabase = NonNullable<ReturnType<typeof getSupabaseServerClient>>;

type Health = {
  attempt_id: string;
  questions: number;
  answered: number;
  on_other_paper: number;
  last_answer_at: string | null;
  last_seen_at: string | null;
  submitted_at: string | null;
  used_seconds: number | null;
  duration_minutes: number | null;
  cut_offs: number;
  away_locks: number;
  handed_in_how: string | null;
  looks_short: boolean;
};
type Person = { attempt_id: string; first_name: string; last_name: string; admission_number: string | null; obtained_marks: number; max_marks: number };
type SetAside = {
  attempt_id: string;
  first_name: string;
  last_name: string;
  admission_number: string | null;
  obtained_marks: number;
  max_marks: number;
  set_aside_at: string;
  set_aside_by_name: string | null;
  set_aside_reason: string | null;
  set_aside_note: string | null;
};

const HOW: Record<string, string> = {
  submit: "Learner submitted",
  time_up: "Time ran out",
  handed_in_by_school: "Handed in by the school",
  reopened: "Let back in"
};

function minutes(sec: number | null | undefined) {
  return Math.round(Number(sec ?? 0) / 60);
}

function Hidden({ back, sessionId, attemptId }: { back: string; sessionId: string; attemptId?: string }) {
  return (
    <>
      <input type="hidden" name="back" value={back} />
      <input type="hidden" name="session_id" value={sessionId} />
      {attemptId ? <input type="hidden" name="attempt_id" value={attemptId} /> : null}
    </>
  );
}

function ReasonSelect({ name, id, options, label }: { name: string; id: string; options: Record<string, string>; label: string }) {
  return (
    <select id={id} name={name} className="gf-select" required defaultValue="" aria-label={label}>
      <option value="" disabled>
        Why
      </option>
      {Object.entries(options).map(([k, v]) => (
        <option key={k} value={k}>
          {v}
        </option>
      ))}
    </select>
  );
}

const fixSummary =
  "inline-flex min-h-[36px] cursor-pointer list-none items-center gap-1.5 rounded-lg border border-slate-200 px-2.5 text-xs font-semibold text-slate-700 hover:bg-slate-50";

export async function AttemptTools({
  supabase,
  sessionId,
  back,
  isAdmin,
  released
}: {
  supabase: Supabase;
  sessionId: string;
  back: string;
  isAdmin: boolean;
  released: boolean;
}) {
  const [health, people, setAside, lockRow, events] = await Promise.all([
    supabase.rpc("exam_attempt_health", { p_session: sessionId }),
    supabase
      .from("exam_attempt_list_v")
      .select("attempt_id, first_name, last_name, admission_number, obtained_marks, max_marks")
      .eq("session_id", sessionId),
    supabase.rpc("exam_set_aside_list", { p_session: sessionId }),
    supabase.from("exam_test_sessions").select("lock_away_seconds, lock_on_cutoff").eq("id", sessionId).maybeSingle(),
    supabase
      .from("exam_session_events")
      .select("id, action, detail, reason, note, done_by_name, created_at")
      .eq("session_id", sessionId)
      .order("created_at", { ascending: true })
      .limit(100)
  ]);

  if (health.error && /could not find the function|schema cache|does not exist/i.test(health.error.message)) {
    return (
      <Alert tone="warning" title="Checking for lost answers needs a database update">
        {resilienceError(health.error.message)}
      </Alert>
    );
  }

  const byId = new Map(((people.data ?? []) as Person[]).map((p) => [p.attempt_id, p]));
  const rows = ((health.data ?? []) as Health[])
    .filter((h) => h.submitted_at)
    .map((h) => ({ h, p: byId.get(h.attempt_id) }))
    .sort((a, b) => Number(b.h.looks_short || b.h.on_other_paper > 0) - Number(a.h.looks_short || a.h.on_other_paper > 0) || (a.p?.last_name ?? "").localeCompare(b.p?.last_name ?? ""));
  const flagged = rows.filter((r) => r.h.looks_short || r.h.on_other_paper > 0);
  const lock = lockRow.error ? null : ((lockRow.data ?? null) as LockSettings | null);
  const changes = events.error ? [] : ((events.data ?? []) as SessionEvent[]);
  const asides = setAside.error ? [] : ((setAside.data ?? []) as SetAside[]);
  const canMark = !health.error; // the function returns rows only to admins and the paper's teacher

  return (
    <div className="space-y-6">
      {lock ? (
        <Card id="conditions" className="break-inside-avoid">
          <CardHeader
            title={
              <span className="inline-flex items-center gap-2">
                <ShieldCheck className="h-5 w-5 text-brand-green-600" aria-hidden="true" />
                Exam conditions
              </span>
            }
            description="The rules this exam was sat under, kept with the results. Each learner's attempt also keeps the settings it started under."
          />
          <CardBody className="space-y-3 text-sm text-slate-700">
            <p>
              <span className="font-semibold text-slate-900">Leaving the page:</span> {awayRule(lock.lock_away_seconds)}.
            </p>
            <p>
              <span className="font-semibold text-slate-900">Power cut or lost connection:</span> {cutoffRule(lock.lock_on_cutoff)}.
            </p>
            {changes.length ? (
              <div>
                <div className="font-semibold text-slate-900">Changes</div>
                <ul className="mt-1 space-y-1">
                  {changes.map((e) => {
                    const l = eventLine(e);
                    return (
                      <li key={e.id} className="text-xs text-slate-600">
                        {formatLagosDateTime(e.created_at)} · {e.done_by_name ?? "Unknown"}: {l.what}
                        {l.why ? ` (${l.why})` : ""}
                      </li>
                    );
                  })}
                </ul>
              </div>
            ) : (
              <p className="text-xs text-slate-500">No changes to the dates or lock settings.</p>
            )}
          </CardBody>
        </Card>
      ) : null}

      {canMark ? (
        <Card id="lost-answers" className="print:hidden">
          <CardHeader
            title={
              <span className="inline-flex items-center gap-2">
                <CloudOff className="h-5 w-5 text-amber-600" aria-hidden="true" />
                Check for lost answers
              </span>
            }
            description={
              flagged.length
                ? `${flagged.length} of ${rows.length} handed-in learner${rows.length === 1 ? "" : "s"} saved answers to fewer than half the questions. Look at each before deciding.`
                : rows.length
                  ? `All ${rows.length} handed-in learner${rows.length === 1 ? "" : "s"} saved answers to at least half the questions.`
                  : "No one has handed in yet."
            }
          />
          <CardBody className="space-y-4">
            <Alert tone="info">
              The school can only see answers that reached it. Before 30 Nov 2026 an answer that failed to send (network or power) was never
              sent again, so a learner may have answered more than is shown. Signs: few answers, cut-offs, or a long time on the page after
              the last saved answer. To put it right: <strong>Let back in</strong> (they finish their own attempt, with extra time) or{" "}
              <strong>Set aside</strong> (they sit again from the start). <strong>Mark again</strong> only recounts the answers the school holds.
              {isAdmin ? null : " Letting a learner back in and setting an attempt aside are for admins: ask one."}
            </Alert>
            {rows.length ? (
              <form action={remarkAction} className="grid gap-2 rounded-xl border border-slate-200 p-3 sm:grid-cols-[minmax(0,16rem)_minmax(0,1fr)_auto] sm:items-center">
                <Hidden back={`${back}#lost-answers`} sessionId={sessionId} />
                <ReasonSelect name="reason" id="remark-all-reason" options={REMARK_REASONS} label="Why mark everyone again" />
                <input name="note" className="gf-input" maxLength={300} placeholder="Note (needed for another reason)" aria-label="Note for marking everyone again" />
                <SubmitButton variant="secondary" pendingText="Marking…">
                  <span className="inline-flex items-center gap-1.5">
                    <Sigma className="h-4 w-4" aria-hidden="true" />
                    Mark everyone again ({rows.length})
                  </span>
                </SubmitButton>
                {released && !isAdmin ? <p className="text-xs text-slate-500 sm:col-span-3">Results are released: only an admin can mark again now.</p> : null}
              </form>
            ) : null}
            {rows.length ? (
              <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
                {rows.map(({ h, p }) => {
                  const name = p ? `${p.first_name} ${p.last_name}` : "Learner";
                  const silent =
                    h.submitted_at && (h.last_seen_at || h.submitted_at)
                      ? Math.max(0, Math.round((new Date(h.last_seen_at ?? h.submitted_at).getTime() - new Date(h.last_answer_at ?? h.submitted_at).getTime()) / 60000))
                      : 0;
                  return (
                    <li key={h.attempt_id} className="space-y-2 px-4 py-3 text-sm">
                      <div className="flex flex-col gap-1 sm:flex-row sm:items-center sm:justify-between">
                        <div className="min-w-0">
                          <span className="font-semibold text-slate-900">{name}</span>{" "}
                          <span className="font-mono text-xs text-slate-500">{p?.admission_number ?? ""}</span>
                        </div>
                        <div className="flex flex-wrap items-center gap-2">
                          {h.looks_short ? (
                            <Badge tone="gold">
                              <AlertTriangle className="h-3 w-3" aria-hidden="true" />
                              Few answers
                            </Badge>
                          ) : null}
                          {h.on_other_paper > 0 ? <Badge tone="red">{h.on_other_paper} answers on another paper</Badge> : null}
                          <span className="tabular-nums text-slate-700">
                            {Number(p?.obtained_marks ?? 0)} / {Number(p?.max_marks ?? 0)}
                          </span>
                        </div>
                      </div>
                      <p className="text-xs text-slate-600">
                        Answered {h.answered} of {h.questions} · used {minutes(h.used_seconds)} of {h.duration_minutes ?? "—"} min
                        {h.cut_offs ? ` · cut off ${h.cut_offs}×` : ""}
                        {h.away_locks ? ` · locked for leaving ${h.away_locks}×` : ""}
                        {silent >= 5 ? ` · on the page ${silent} min after the last saved answer` : ""}
                        {h.handed_in_how ? ` · ${HOW[h.handed_in_how] ?? h.handed_in_how}` : ""}
                      </p>
                      <div className="flex flex-wrap gap-2">
                        <details>
                          <summary className={fixSummary}>
                            <Sigma className="h-3.5 w-3.5" aria-hidden="true" />
                            Mark again
                          </summary>
                          <form action={remarkAction} className="mt-2 grid gap-2 sm:grid-cols-[minmax(0,14rem)_minmax(0,1fr)_auto] sm:items-center">
                            <Hidden back={`${back}#lost-answers`} sessionId={sessionId} attemptId={h.attempt_id} />
                            <ReasonSelect name="reason" id={`rm-${h.attempt_id}`} options={REMARK_REASONS} label={`Why mark ${name} again`} />
                            <input name="note" className="gf-input" maxLength={300} placeholder="Note (for another reason)" aria-label={`Note for marking ${name} again`} />
                            <SubmitButton variant="secondary" size="sm" pendingText="Marking…">
                              Mark again
                            </SubmitButton>
                          </form>
                        </details>
                        {isAdmin ? (
                          <details>
                            <summary className={fixSummary}>
                              <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
                              Let back in
                            </summary>
                            <form action={letBackInAction} className="mt-2 grid gap-2 sm:grid-cols-[minmax(0,12rem)_minmax(0,8rem)_minmax(0,1fr)_auto] sm:items-center">
                              <Hidden back={`${back}#lost-answers`} sessionId={sessionId} attemptId={h.attempt_id} />
                              <ReasonSelect name="reason" id={`lb-${h.attempt_id}`} options={ATTEMPT_REASONS} label={`Why let ${name} back in`} />
                              <select name="minutes" className="gf-select" defaultValue="15" aria-label={`Extra minutes for ${name}`}>
                                {[0, 5, 10, 15, 20, 30, 45, 60, 90, 120].map((m) => (
                                  <option key={m} value={m}>
                                    {m ? `+${m} min` : "No extra time"}
                                  </option>
                                ))}
                              </select>
                              <input name="note" className="gf-input" maxLength={300} placeholder="Note (for another reason)" aria-label={`Note for letting ${name} back in`} />
                              <SubmitButton variant="secondary" size="sm" pendingText="Opening…">
                                Let back in
                              </SubmitButton>
                              <p className="text-xs text-slate-500 sm:col-span-4">
                                They carry on with the answers the school holds and the time left plus the extra minutes. The session must be open
                                now (move it first if needed) and results not released.
                              </p>
                            </form>
                          </details>
                        ) : null}
                        {isAdmin ? (
                          <details>
                            <summary className={fixSummary}>
                              <Archive className="h-3.5 w-3.5" aria-hidden="true" />
                              Set aside
                            </summary>
                            <form action={setAsideAttemptAction} className="mt-2 grid gap-2 sm:grid-cols-[minmax(0,14rem)_minmax(0,1fr)_auto] sm:items-center">
                              <Hidden back={`${back}#lost-answers`} sessionId={sessionId} attemptId={h.attempt_id} />
                              <ReasonSelect name="reason" id={`sa-${h.attempt_id}`} options={ATTEMPT_REASONS} label={`Why set aside ${name}'s attempt`} />
                              <input name="note" className="gf-input" maxLength={300} placeholder="Note (for another reason)" aria-label={`Note for setting aside ${name}'s attempt`} />
                              <SubmitButton variant="secondary" size="sm" pendingText="Setting aside…">
                                Set aside
                              </SubmitButton>
                              <p className="text-xs text-slate-500 sm:col-span-3">
                                The attempt and its answers are kept on record with your name; nothing is deleted. The learner starts the exam again
                                from the beginning while the session is open.
                              </p>
                            </form>
                          </details>
                        ) : null}
                      </div>
                    </li>
                  );
                })}
              </ul>
            ) : null}
          </CardBody>
        </Card>
      ) : null}

      {asides.length ? (
        <Card id="set-aside">
          <CardHeader
            title={
              <span className="inline-flex items-center gap-2">
                <Archive className="h-5 w-5 text-slate-500" aria-hidden="true" />
                Set aside ({asides.length})
              </span>
            }
            description="Kept on record, not counted in the results. The learner's current attempt, if any, is in the lists above."
          />
          <ul className="divide-y divide-slate-100">
            {asides.map((a) => (
              <li key={a.attempt_id} className="px-5 py-3 text-sm sm:px-6">
                <div>
                  <span className="font-semibold text-slate-900">
                    {a.first_name} {a.last_name}
                  </span>{" "}
                  <span className="font-mono text-xs text-slate-500">{a.admission_number ?? ""}</span>{" "}
                  <span className="tabular-nums text-slate-600">
                    · {Number(a.obtained_marks)} / {Number(a.max_marks)}
                  </span>
                </div>
                <div className="mt-0.5 text-xs text-slate-500">
                  {formatLagosDateTime(a.set_aside_at)} · {a.set_aside_by_name ?? "Unknown"} ·{" "}
                  {ATTEMPT_REASONS[a.set_aside_reason as AttemptReason]?.replace(" (say why)", "") ?? a.set_aside_reason}
                  {a.set_aside_note ? `: ${a.set_aside_note}` : ""}
                </div>
              </li>
            ))}
          </ul>
        </Card>
      ) : null}
    </div>
  );
}


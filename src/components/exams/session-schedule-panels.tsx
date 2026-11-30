import { CalendarClock, History, ShieldCheck } from "lucide-react";
import SubmitButton from "@/components/submit-button";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Field, FormSection } from "@/components/ui/form-section";
import { Alert } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { formatLagosDateTime, formatLagosWhen, toLagosDateInput, toLagosTimeInput } from "@/lib/lagos-dates";
import {
  AWAY_CHOICES,
  LOCK_CHANGE_REASONS,
  MOVE_REASONS,
  awayRule,
  cutoffRule,
  type LockChangeReason,
  type LockSettings,
  type MoveReason
} from "@/lib/exam-resilience";
import { moveSessionAction, setLockSettingsAction } from "@/lib/exam-resilience-actions";

// On the session page: move the exam (admins and the paper's teacher, with a reason), the lock settings (admins
// change them; everyone sees them) and the history of both. docs/migrations/20261130_exam_resilience.sql.

export type SessionEvent = {
  id: string;
  action: "moved" | "lock_settings";
  detail: Record<string, unknown> | null;
  reason: string | null;
  note: string | null;
  done_by_name: string | null;
  created_at: string;
};

function Hidden({ back, sessionId }: { back: string; sessionId: string }) {
  return (
    <>
      <input type="hidden" name="back" value={back} />
      <input type="hidden" name="session_id" value={sessionId} />
    </>
  );
}

/** "30 Nov 2026, 09:00 → 12:00", "28 Nov 2026 → end of day", "28 Nov 2026, 08:00 → 2 Dec 2026". */
export function timeWindow(startsAt: string | null | undefined, endsAt: string | null | undefined) {
  if (!startsAt && !endsAt) return "no dates";
  const start = startsAt ? formatLagosWhen(startsAt) : "any time";
  if (!endsAt) return `${start} → no end`;
  const sameDay = !!startsAt && toLagosDateInput(startsAt) === toLagosDateInput(endsAt);
  const endTime = toLagosTimeInput(endsAt);
  const end = sameDay ? endTime || "end of day" : formatLagosWhen(endsAt);
  return `${start} → ${end}`;
}

function window_(from: unknown) {
  const f = (from ?? {}) as { starts_at?: string | null; ends_at?: string | null };
  return timeWindow(f.starts_at, f.ends_at);
}

function lockWords(x: unknown) {
  const l = (x ?? {}) as { away_seconds?: number | null; lock_on_cutoff?: boolean };
  const away = l.away_seconds === null || l.away_seconds === undefined ? "leaving never locks" : `locks after ${l.away_seconds} s away`;
  return `${away}, cut-offs ${l.lock_on_cutoff === false ? "don't lock" : "lock"}`;
}

export function eventLine(e: SessionEvent) {
  const d = e.detail ?? {};
  if (e.action === "moved") {
    const reason = e.reason ? MOVE_REASONS[e.reason as MoveReason] ?? e.reason : d.via === "session_settings" ? "Changed in session settings" : null;
    return {
      what: `Moved from ${window_(d.from)}, to ${window_(d.to)}`,
      why: [reason?.replace(" (say why)", ""), e.note].filter(Boolean).join(": "),
      extra: Number(d.paused ?? 0) ? `${Number(d.paused)} writing were paused` : null
    };
  }
  return {
    what: `Lock settings: ${lockWords(d.from)} → ${lockWords(d.to)}`,
    why: [e.reason ? LOCK_CHANGE_REASONS[e.reason as LockChangeReason]?.replace(" (say why)", "") ?? e.reason : null, e.note].filter(Boolean).join(": "),
    extra: Number(d.open_attempts ?? 0) ? `applied to ${Number(d.open_attempts)} writing` : null
  };
}

export function SessionSchedulePanels({
  sessionId,
  back,
  canChange,
  isAdmin,
  startsAt,
  endsAt,
  writing,
  lock,
  events
}: {
  sessionId: string;
  back: string;
  canChange: boolean;
  isAdmin: boolean;
  startsAt: string | null;
  endsAt: string | null;
  writing: number;
  /** Null before the 30 Nov 2026 database update. */
  lock: LockSettings | null;
  events: SessionEvent[] | null;
}) {
  const now = Date.now();
  const ended = !!endsAt && new Date(endsAt).getTime() < now;
  return (
    <div className="space-y-6">
      {lock === null ? (
        <Alert tone="warning" title="Moving exams and lock settings need a database update">
          Ask an admin to run docs/migrations/20261130_exam_resilience.sql in Supabase. Until then dates change in the settings above.
        </Alert>
      ) : null}

      {canChange && lock !== null ? (
        <form action={moveSessionAction} id="move">
          <Hidden back={`${back}#move`} sessionId={sessionId} />
          <FormSection
            title={
              <span className="inline-flex items-center gap-2">
                <CalendarClock className="h-5 w-5 text-brand-green-600" aria-hidden="true" />
                Move this exam
              </span>
            }
            description={
              <>
                Now: <strong className="font-semibold text-slate-700">{timeWindow(startsAt, endsAt)}</strong>
                {ended ? " (ended)" : ""}. Use this when the power or network fails, or the day changes. The class is told on the portal,
                and the move is kept in the history below.
              </>
            }
            footer={
              <SubmitButton variant="primary" pendingText="Moving…">
                Move exam
              </SubmitButton>
            }
          >
            <div className="space-y-4">
              {writing > 0 ? (
                <Alert tone="info" title={`${writing} learner${writing === 1 ? " is" : "s are"} writing or locked now`}>
                  If the new start is later than now, they are paused: their answers are kept and their clock stops. When the exam opens
                  again they carry on with the time they had left, once the conductor unlocks them (reason &ldquo;Exam was moved, now reopened&rdquo;).
                </Alert>
              ) : null}
              <div className="grid gap-4 sm:grid-cols-2">
                <Field label="New start date" htmlFor="move-start-date" required>
                  <input id="move-start-date" name="start_date" type="date" className="gf-input" required defaultValue={toLagosDateInput(startsAt)} />
                </Field>
                <Field label="Start time (optional)" htmlFor="move-start-time" hint="Blank = from the start of the day.">
                  <input id="move-start-time" name="start_time" type="time" className="gf-input" defaultValue={toLagosTimeInput(startsAt)} />
                </Field>
                <Field label="New end date" htmlFor="move-end-date" required>
                  <input id="move-end-date" name="end_date" type="date" className="gf-input" required defaultValue={toLagosDateInput(endsAt)} />
                </Field>
                <Field label="End time (optional)" htmlFor="move-end-time" hint="Blank = until the end of the day.">
                  <input id="move-end-time" name="end_time" type="time" className="gf-input" defaultValue={toLagosTimeInput(endsAt)} />
                </Field>
                <Field label="Why it is moving" htmlFor="move-reason" required>
                  <select id="move-reason" name="reason" className="gf-select" required defaultValue="">
                    <option value="" disabled>
                      Choose a reason
                    </option>
                    {(Object.keys(MOVE_REASONS) as MoveReason[]).map((k) => (
                      <option key={k} value={k}>
                        {MOVE_REASONS[k]}
                      </option>
                    ))}
                  </select>
                </Field>
                <Field label="Note (needed for another reason)" htmlFor="move-note">
                  <input id="move-note" name="note" className="gf-input" maxLength={300} placeholder="e.g. Network down in the lab" />
                </Field>
              </div>
            </div>
          </FormSection>
        </form>
      ) : null}

      {lock !== null ? (
        <Card id="lock-settings">
          <CardHeader
            title={
              <span className="inline-flex items-center gap-2">
                <ShieldCheck className="h-5 w-5 text-brand-green-600" aria-hidden="true" />
                Lock settings
              </span>
            }
            description="The conditions learners sit this exam under. They are kept with every learner's attempt and shown with the results."
            action={
              lock.lock_away_seconds === 10 && lock.lock_on_cutoff ? (
                <Badge tone="slate">School&apos;s usual rule</Badge>
              ) : (
                <Badge tone="gold" dot>
                  Changed for this exam
                </Badge>
              )
            }
          />
          <CardBody className="space-y-4">
            <ul className="space-y-1.5 text-sm text-slate-700">
              <li>
                <span className="font-semibold text-slate-900">Leaving the page:</span> {awayRule(lock.lock_away_seconds)}.
              </li>
              <li>
                <span className="font-semibold text-slate-900">Power cut or lost connection:</span> {cutoffRule(lock.lock_on_cutoff)}.
              </li>
            </ul>
            {isAdmin ? (
              <details className="rounded-xl border border-slate-200 p-4">
                <summary className="cursor-pointer text-sm font-semibold text-slate-900">Change the lock settings</summary>
                <form action={setLockSettingsAction} className="mt-4 grid gap-4 sm:grid-cols-2">
                  <Hidden back={`${back}#lock-settings`} sessionId={sessionId} />
                  <Field label="Lock after leaving the page" htmlFor="lock-away">
                    <select
                      id="lock-away"
                      name="away"
                      className="gf-select"
                      defaultValue={lock.lock_away_seconds === null ? "off" : String(lock.lock_away_seconds)}
                    >
                      {AWAY_CHOICES.some((c) => c.value === String(lock.lock_away_seconds)) || lock.lock_away_seconds === null ? null : (
                        <option value={String(lock.lock_away_seconds)}>{lock.lock_away_seconds} seconds</option>
                      )}
                      {AWAY_CHOICES.map((c) => (
                        <option key={c.value} value={c.value}>
                          {c.label}
                        </option>
                      ))}
                    </select>
                  </Field>
                  <Field label="When the power or connection is cut" htmlFor="lock-cutoff">
                    <select id="lock-cutoff" name="cutoff" className="gf-select" defaultValue={lock.lock_on_cutoff ? "on" : "off"}>
                      <option value="on">Lock until the supervisor unlocks (school&apos;s usual rule)</option>
                      <option value="off">Record it and let the learner carry on</option>
                    </select>
                  </Field>
                  <Field label="Why" htmlFor="lock-reason" required>
                    <select id="lock-reason" name="reason" className="gf-select" required defaultValue="">
                      <option value="" disabled>
                        Choose a reason
                      </option>
                      {(Object.keys(LOCK_CHANGE_REASONS) as LockChangeReason[]).map((k) => (
                        <option key={k} value={k}>
                          {LOCK_CHANGE_REASONS[k]}
                        </option>
                      ))}
                    </select>
                  </Field>
                  <Field label="Note (needed for another reason)" htmlFor="lock-note">
                    <input id="lock-note" name="note" className="gf-input" maxLength={300} />
                  </Field>
                  <p className="text-xs text-slate-500 sm:col-span-2">
                    A change applies at once, also to learners writing now, and is written into each of their records.
                  </p>
                  <div className="sm:col-span-2">
                    <SubmitButton variant="secondary" pendingText="Saving…">
                      Save lock settings
                    </SubmitButton>
                  </div>
                </form>
              </details>
            ) : (
              <p className="text-xs text-slate-500">Only admins can change these.</p>
            )}
          </CardBody>
        </Card>
      ) : null}

      {events !== null ? (
        <Card id="history">
          <CardHeader
            title={
              <span className="inline-flex items-center gap-2">
                <History className="h-5 w-5 text-slate-500" aria-hidden="true" />
                Changes to dates and lock settings
              </span>
            }
          />
          {events.length ? (
            <ol className="divide-y divide-slate-100">
              {events.map((e) => {
                const l = eventLine(e);
                return (
                  <li key={e.id} className="px-5 py-3 text-sm sm:px-6">
                    <div className="font-medium text-slate-900">{l.what}</div>
                    <div className="mt-0.5 text-xs text-slate-500">
                      {formatLagosDateTime(e.created_at)} · {e.done_by_name ?? "Unknown"}
                      {l.why ? ` · ${l.why}` : ""}
                      {l.extra ? ` · ${l.extra}` : ""}
                    </div>
                  </li>
                );
              })}
            </ol>
          ) : (
            <p className="px-5 pb-5 text-sm text-slate-600 sm:px-6">No changes yet.</p>
          )}
        </Card>
      ) : null}
    </div>
  );
}

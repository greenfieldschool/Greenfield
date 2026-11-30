"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { AlertCircle, Check, CheckCircle2, CloudOff, CloudUpload, FileQuestion, Hourglass, RefreshCw } from "lucide-react";
import {
  clearStore,
  isPending,
  nextRev,
  purgeOldStores,
  readStore,
  registerFlusher,
  writeStore,
  type StoredAnswer
} from "@/lib/exam-answer-store";
import SubmitExamButton from "./SubmitExamButton";
import { cn } from "@/lib/cn";
import { QuestionImage } from "@/components/question-image";
import { marksLabel, questionTypeLabel } from "../../_components/exam-labels";

function hasValue(v: unknown) {
  const a = asValueAnswer(v);
  return typeof a?.value === "string" && a.value.trim().length > 0;
}

function OptionTile({
  marker,
  label,
  selected,
  disabled,
  onSelect
}: {
  marker: string;
  label: string;
  selected: boolean;
  disabled: boolean;
  onSelect: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onSelect}
      disabled={disabled}
      aria-pressed={selected}
      className={cn(
        "flex min-h-[56px] w-full items-center gap-3 rounded-2xl border-2 px-4 py-3 text-left text-base transition",
        "focus-visible:outline-none focus-visible:ring-4 focus-visible:ring-brand-green-500/20",
        "disabled:cursor-default",
        selected
          ? "border-brand-green-500 bg-brand-green-50 text-slate-900 shadow-sm"
          : "border-slate-200 bg-white text-slate-800 enabled:hover:border-brand-green-200 enabled:hover:bg-brand-green-50/40"
      )}
    >
      <span
        className={cn(
          "inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full text-sm font-bold",
          selected ? "bg-brand-green text-white" : "bg-slate-100 text-slate-600"
        )}
        aria-hidden="true"
      >
        {selected ? <Check className="h-4 w-4" /> : marker}
      </span>
      <span className="min-w-0 flex-1 whitespace-pre-wrap font-medium">{label}</span>
    </button>
  );
}

type QuestionRow = {
  id: string;
  question_type: string;
  prompt: string;
  marks: number;
  options?: unknown;
  image_url?: string | null;
};

type InitialAnswer = { question_id: string; answer: unknown; client_rev?: number | string | null };

type ValueAnswer = { value?: string };

function asValueAnswer(v: unknown): ValueAnswer | null {
  if (!v || typeof v !== "object") return null;
  if (!("value" in v)) return null;
  const value = (v as { value?: unknown }).value;
  return { value: typeof value === "string" ? value : undefined };
}

type McqOption = { key: string; label: string };

function hashStringToInt(input: string) {
  let h = 2166136261;
  for (let i = 0; i < input.length; i += 1) {
    h ^= input.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

function seededShuffle<T>(items: T[], seed: number) {
  const a = [...items];
  let s = seed;
  for (let i = a.length - 1; i > 0; i -= 1) {
    s = (Math.imul(1664525, s) + 1013904223) >>> 0;
    const j = s % (i + 1);
    const tmp = a[i];
    a[i] = a[j];
    a[j] = tmp;
  }
  return a;
}

function parseMcqOptions(options: unknown): McqOption[] {
  if (!options) return [];

  if (Array.isArray(options)) {
    return options
      .map((o, idx) => {
        if (typeof o === "string") return { key: String(idx + 1), label: o };
        if (o && typeof o === "object") {
          const k = (o as { key?: unknown }).key;
          const l = (o as { label?: unknown }).label;
          const key = typeof k === "string" && k.length ? k : String(idx + 1);
          const label = typeof l === "string" ? l : JSON.stringify(o);
          return { key, label };
        }
        return { key: String(idx + 1), label: String(o) };
      })
      .filter((o) => o.label.length > 0);
  }

  if (typeof options === "object") {
    const maybeArr = (options as { options?: unknown }).options;
    if (Array.isArray(maybeArr)) return parseMcqOptions(maybeArr);
  }

  return [];
}

type SyncState = "idle" | "sending" | "offline" | "closed" | "timeup" | "full";

const RETRY_MS = [2000, 4000, 8000, 15000, 20000];

export default function ExamAnswersClient({
  attemptId,
  questions,
  initialAnswers,
  readOnly,
  timer
}: {
  attemptId: string;
  questions: QuestionRow[];
  initialAnswers: InitialAnswer[];
  readOnly?: boolean;
  /** Time left and the "you left the page" warning (ExamGuardClient), shown in the pinned bar. */
  timer?: ReactNode;
}) {
  // The device copy is the source of truth while writing: every change is written to it at once, then sent.
  const storeRef = useRef<ReturnType<typeof readStore> | null>(null);
  const [version, setVersion] = useState(0);
  const [sync, setSync] = useState<SyncState>("idle");
  const [submitting, setSubmitting] = useState(false);
  const [submitError, setSubmitError] = useState<string | null>(null);
  const inFlight = useRef<Promise<void> | null>(null);
  const again = useRef(false);
  const failures = useRef(0);
  const timerRef = useRef<number | null>(null);

  if (storeRef.current === null) {
    // First render (on the server and in the browser): what the school holds. The device copy is merged in after
    // the page has loaded (see the effect below), so both renders match.
    const answersFromSchool: Record<string, StoredAnswer> = {};
    for (const a of initialAnswers) {
      const serverRev = Number(a.client_rev ?? 0) || 0;
      answersFromSchool[a.question_id] = { a: a.answer, r: serverRev, s: serverRev };
    }
    storeRef.current = { v: 1, t: Date.now(), answers: answersFromSchool };
  }

  const answers = useMemo(() => {
    const obj: Record<string, unknown> = {};
    const st = storeRef.current?.answers ?? {};
    for (const q of questions) obj[q.id] = st[q.id]?.a ?? null;
    return obj;
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [questions, version]);

  const pendingIds = useMemo(
    () => questions.filter((q) => isPending(storeRef.current?.answers[q.id])).map((q) => q.id),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [questions, version]
  );

  const pendingItems = useCallback(() => {
    const st = storeRef.current?.answers ?? {};
    return Object.entries(st)
      .filter(([, x]) => isPending(x))
      .map(([questionId, x]) => ({ questionId, answer: x.a, rev: x.r }));
  }, []);

  const flush = useCallback(async (): Promise<void> => {
    if (readOnly) return;
    if (inFlight.current) {
      again.current = true;
      return inFlight.current;
    }
    const items = pendingItems().slice(0, 200);
    if (!items.length) {
      setSync((s) => (s === "sending" || s === "offline" ? "idle" : s));
      return;
    }
    if (timerRef.current) {
      window.clearTimeout(timerRef.current);
      timerRef.current = null;
    }
    setSync("sending");
    const run = (async () => {
      try {
        const res = await fetch("/portal/exams/answer", {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ attemptId, answers: items }),
          keepalive: JSON.stringify(items).length < 60000
        });
        const data = (await res.json().catch(() => null)) as
          | { ok: boolean; state?: string; saved?: Record<string, number>; rejected?: string[] }
          | null;
        if (!res.ok || !data?.ok) throw new Error("not saved");
        const st = storeRef.current!;
        for (const [qid, rev] of Object.entries(data.saved ?? {})) {
          const x = st.answers[qid];
          if (x) x.s = Math.max(x.s, Number(rev) || 0);
        }
        // Questions the school doesn't recognise (removed from the paper) stop being sent.
        for (const qid of data.rejected ?? []) {
          const x = st.answers[qid];
          if (x) x.s = x.r;
        }
        writeStore(attemptId, st);
        failures.current = 0;
        setVersion((n) => n + 1);
        if (data.state === "locked" || data.state === "submitted") {
          // Locked or handed in: the page shows why. The answers stay on this device for after the unlock.
          window.location.reload();
          return;
        }
        if (data.state === "closed") {
          setSync("closed");
          return;
        }
        if (data.state === "time_up") {
          setSync("timeup");
          return;
        }
        setSync("idle");
        if (pendingItems().length) again.current = true;
      } catch {
        failures.current += 1;
        setSync("offline");
        const wait = RETRY_MS[Math.min(failures.current - 1, RETRY_MS.length - 1)];
        timerRef.current = window.setTimeout(() => void flush(), wait);
      } finally {
        inFlight.current = null;
      }
    })();
    inFlight.current = run;
    await run;
    if (again.current) {
      again.current = false;
      if (pendingItems().length) await flush();
    }
  }, [attemptId, pendingItems, readOnly]);

  const debounceRef = useRef<number | null>(null);
  const scheduleFlush = useCallback(
    (delay: number) => {
      if (debounceRef.current) window.clearTimeout(debounceRef.current);
      debounceRef.current = window.setTimeout(() => {
        debounceRef.current = null;
        void flush();
      }, delay);
    },
    [flush]
  );

  // Send what is waiting on load, when the connection comes back, when the page is shown again, and every 15 seconds.
  useEffect(() => {
    if (readOnly) {
      clearStore(attemptId); // handed in: the device copy is no longer needed
      return;
    }
    purgeOldStores(attemptId);
    // Merge this device's copy: an answer still waiting here wins when it is newer than the school's copy
    // (for example after a power cut or a reload while offline).
    const local = readStore(attemptId);
    const merged = storeRef.current!;
    let changed = false;
    for (const [qid, x] of Object.entries(local.answers)) {
      const school = merged.answers[qid];
      if (!school && x.a !== null && x.a !== undefined) {
        // The school has no copy at all: send it (again). Harmless, because the newest version wins.
        merged.answers[qid] = { a: x.a, r: Math.max(x.r, 1), s: 0 };
        changed = true;
      } else if (school && isPending(x) && x.r > school.r) {
        merged.answers[qid] = { a: x.a, r: x.r, s: school.s };
        changed = true;
      }
    }
    writeStore(attemptId, merged);
    if (changed) setVersion((n) => n + 1);
    const unregister = registerFlusher(attemptId, flush);
    void flush();
    const onOnline = () => {
      failures.current = 0;
      void flush();
    };
    const onVisible = () => {
      if (document.visibilityState === "visible") void flush();
    };
    window.addEventListener("online", onOnline);
    document.addEventListener("visibilitychange", onVisible);
    const tick = window.setInterval(() => {
      if (pendingItems().length && !inFlight.current) void flush();
    }, 15000);
    return () => {
      unregister();
      window.removeEventListener("online", onOnline);
      document.removeEventListener("visibilitychange", onVisible);
      window.clearInterval(tick);
      if (timerRef.current) window.clearTimeout(timerRef.current);
      if (debounceRef.current) window.clearTimeout(debounceRef.current);
    };
  }, [attemptId, flush, pendingItems, readOnly]);

  function setAnswer(questionId: string, answer: unknown, typed = false) {
    if (readOnly || submitting) return;
    const st = storeRef.current!;
    const prev = st.answers[questionId];
    st.answers[questionId] = { a: answer, r: nextRev(prev?.r ?? 0), s: prev?.s ?? 0 };
    if (!writeStore(attemptId, st)) setSync((s) => (s === "idle" ? "full" : s));
    setVersion((n) => n + 1);
    // Choices go almost at once; typing waits for a pause so a sentence goes as one save.
    scheduleFlush(typed ? 1500 : 400);
  }

  async function submitExam() {
    setSubmitting(true);
    setSubmitError(null);
    try {
      const res = await fetch("/portal/exams/submit", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ attemptId, answers: pendingItems() })
      });
      const data = (await res.json().catch(() => null)) as { ok: boolean; state?: string; error?: string } | null;
      if (data?.ok) {
        clearStore(attemptId);
        window.location.reload();
        return;
      }
      if (data?.state === "locked") {
        window.location.reload();
        return;
      }
      setSubmitError(
        data?.state === "closed"
          ? "The exam is closed just now, so it couldn't be handed in. Your answers are safe on this device. Tell the exam supervisor."
          : data?.state === "time_up"
            ? "Time is up. Your saved answers are being handed in."
            : "Your exam couldn't be handed in. Check the connection and press Submit again. Your answers are safe on this device."
      );
    } catch {
      setSubmitError("No connection, so your exam couldn't be handed in yet. Your answers are safe on this device. Press Submit again when the connection is back.");
    } finally {
      setSubmitting(false);
    }
  }

  const answeredCount = questions.filter((q) => hasValue(answers[q.id])).length;
  const total = questions.length;
  const progressPct = total ? Math.round((answeredCount / total) * 100) : 0;
  const waiting = pendingIds.length;
  const pendingSet = new Set(pendingIds);
  const waitingText = `${waiting} answer${waiting === 1 ? "" : "s"}`;

  return (
    <div className="space-y-5">
      {!readOnly ? (
        <div className="sticky top-16 z-20 -mx-1 rounded-2xl border border-slate-200/80 bg-white/95 px-4 py-3 shadow-card backdrop-blur sm:px-5">
          {timer}
          <div className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1">
            <div className="text-sm font-semibold text-slate-900" aria-live="polite">
              {answeredCount} of {total} answered
            </div>
            <div
              className={cn(
                "inline-flex items-center gap-1.5 text-xs font-medium",
                sync === "closed" || sync === "timeup"
                  ? "text-red-700"
                  : sync === "offline" || sync === "full"
                    ? "text-amber-800"
                    : waiting
                      ? "text-slate-600"
                      : "text-brand-green-700"
              )}
              role="status"
              aria-live="polite"
            >
              {sync === "timeup" ? (
                <>
                  <AlertCircle className="h-4 w-4" aria-hidden="true" />
                  Time is up. Your answers are being handed in.
                </>
              ) : sync === "closed" ? (
                <>
                  <AlertCircle className="h-4 w-4" aria-hidden="true" />
                  The exam is closed just now. Your answers are kept on this device.
                </>
              ) : sync === "offline" && waiting ? (
                <>
                  <CloudOff className="h-4 w-4" aria-hidden="true" />
                  {waitingText} kept on this device, not sent yet
                </>
              ) : sync === "full" && waiting ? (
                <>
                  <AlertCircle className="h-4 w-4" aria-hidden="true" />
                  Sending {waitingText}… this device can&apos;t keep a copy
                </>
              ) : waiting ? (
                <>
                  <CloudUpload className="h-4 w-4 animate-pulse motion-reduce:animate-none" aria-hidden="true" />
                  Sending {waitingText}…
                </>
              ) : (
                <>
                  <CheckCircle2 className="h-4 w-4" aria-hidden="true" />
                  {answeredCount ? "All answers saved" : "Answers save as you go"}
                </>
              )}
            </div>
          </div>
          {sync === "offline" && waiting ? (
            <div className="mt-2 flex flex-wrap items-center justify-between gap-2 rounded-xl bg-amber-50 px-3 py-2 text-xs text-amber-900">
              <span>No connection. Keep answering: your answers are safe here and will send by themselves.</span>
              <button
                type="button"
                onClick={() => {
                  failures.current = 0;
                  void flush();
                }}
                className="inline-flex min-h-[36px] items-center gap-1 rounded-lg border border-amber-300 bg-white px-2.5 font-semibold text-amber-900 hover:bg-amber-100"
              >
                <RefreshCw className="h-3.5 w-3.5" aria-hidden="true" />
                Try now
              </button>
            </div>
          ) : null}
          <div
            className="mt-2.5 h-2 overflow-hidden rounded-full bg-slate-100"
            role="progressbar"
            aria-label="Questions answered"
            aria-valuemin={0}
            aria-valuemax={total}
            aria-valuenow={answeredCount}
          >
            <div className="h-full rounded-full bg-brand-green-500 transition-[width] duration-500" style={{ width: `${progressPct}%` }} />
          </div>
        </div>
      ) : (
        <h2 className="text-base font-semibold text-slate-900">Your answers</h2>
      )}

      {questions.map((q, idx) => {
        const val = asValueAnswer(answers[q.id]);
        const mcqOptions = q.question_type === "mcq_single" ? parseMcqOptions(q.options) : [];
        const shuffledOptions =
          mcqOptions.length > 1
            ? seededShuffle(mcqOptions, hashStringToInt(`${attemptId}:${q.id}`))
            : mcqOptions;
        const answered = hasValue(answers[q.id]);
        const fieldId = `q-${q.id}`;

        return (
          <section
            key={q.id}
            aria-labelledby={`${fieldId}-prompt`}
            className="rounded-2xl border border-slate-200/80 bg-white p-5 shadow-card sm:p-6"
          >
            <div className="flex items-center justify-between gap-3">
              <div className="flex items-center gap-3">
                <span
                  className={cn(
                    "inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full text-sm font-bold",
                    answered ? "bg-brand-green text-white" : "bg-slate-100 text-slate-700"
                  )}
                >
                  {idx + 1}
                </span>
                <span className="text-xs font-medium text-slate-500">
                  {questionTypeLabel(q.question_type)} · {marksLabel(q.marks)}
                </span>
              </div>
              {answered && !readOnly && pendingSet.has(q.id) ? (
                <span className="inline-flex items-center gap-1 text-xs font-medium text-amber-800">
                  <CloudOff className="h-3.5 w-3.5" aria-hidden="true" />
                  Answered · not sent yet
                </span>
              ) : answered ? (
                <span className="inline-flex items-center gap-1 text-xs font-medium text-brand-green-700">
                  <Check className="h-3.5 w-3.5" aria-hidden="true" />
                  {readOnly ? "Answered" : "Answered · saved"}
                </span>
              ) : null}
            </div>

            <p id={`${fieldId}-prompt`} className="mt-4 whitespace-pre-wrap text-lg font-semibold leading-relaxed text-slate-900">
              {q.prompt}
            </p>
            <QuestionImage src={q.image_url} className="mt-4" />

            <div className="mt-5">
              {q.question_type === "true_false" ? (
                <div className="grid gap-3 sm:grid-cols-2" role="group" aria-labelledby={`${fieldId}-prompt`}>
                  {[
                    { value: "true", label: "True", marker: "T" },
                    { value: "false", label: "False", marker: "F" }
                  ].map((opt) => {
                    const selected = (val?.value ?? "") === opt.value;
                    return (
                      <OptionTile
                        key={opt.value}
                        marker={opt.marker}
                        label={opt.label}
                        selected={selected}
                        disabled={!!readOnly || submitting}
                        // Tapping the chosen tile again clears it, like the old blank "Select" option ({ value: "" }).
                        onSelect={() => setAnswer(q.id, { value: selected ? "" : opt.value })}
                      />
                    );
                  })}
                  {!readOnly && (val?.value ?? "") !== "" ? (
                    <button
                      type="button"
                      onClick={() => setAnswer(q.id, { value: "" })}
                      className="justify-self-start rounded-lg px-1 py-1 text-sm font-medium text-slate-500 underline-offset-4 hover:text-slate-800 hover:underline sm:col-span-2"
                    >
                      Clear answer
                    </button>
                  ) : null}
                </div>
              ) : q.question_type === "fill_blank" ? (
                <input
                  id={fieldId}
                  aria-labelledby={`${fieldId}-prompt`}
                  className="gf-input h-12 text-base"
                  value={val?.value ?? ""}
                  onChange={(e) => setAnswer(q.id, { value: e.target.value }, true)}
                  placeholder="Type your answer"
                  disabled={!!readOnly || submitting}
                />
              ) : q.question_type === "mcq_single" ? (
                shuffledOptions.length ? (
                  <div className="grid gap-3 sm:grid-cols-2" role="group" aria-labelledby={`${fieldId}-prompt`}>
                    {shuffledOptions.map((opt) => (
                      <OptionTile
                        key={opt.key}
                        marker={opt.key}
                        label={opt.label}
                        selected={(val?.value ?? "") === opt.key}
                        disabled={!!readOnly || submitting}
                        onSelect={() => setAnswer(q.id, { value: opt.key })}
                      />
                    ))}
                  </div>
                ) : (
                  <input
                    id={fieldId}
                    aria-labelledby={`${fieldId}-prompt`}
                    className="gf-input h-12 text-base"
                    value={val?.value ?? ""}
                    onChange={(e) => setAnswer(q.id, { value: e.target.value }, true)}
                    placeholder="Enter the letter or number of your answer"
                    disabled={!!readOnly || submitting}
                  />
                )
              ) : (
                <textarea
                  id={fieldId}
                  aria-labelledby={`${fieldId}-prompt`}
                  className="gf-input text-base leading-relaxed"
                  rows={5}
                  value={val?.value ?? ""}
                  onChange={(e) => setAnswer(q.id, { value: e.target.value }, true)}
                  placeholder="Type your answer"
                  disabled={!!readOnly || submitting}
                />
              )}
            </div>
          </section>
        );
      })}

      {!questions.length ? (
        <div className="rounded-2xl border border-slate-200/80 bg-white shadow-card">
          <div className="flex flex-col items-center px-6 py-10 text-center">
            <span className="inline-flex h-12 w-12 items-center justify-center rounded-2xl bg-slate-100 text-slate-500">
              <FileQuestion className="h-6 w-6" aria-hidden="true" />
            </span>
            <div className="mt-3 text-sm font-semibold text-slate-900">No questions yet</div>
            <p className="mt-1 max-w-sm text-sm text-slate-500">Your teacher hasn&apos;t added questions to this exam.</p>
          </div>
        </div>
      ) : null}

      {!readOnly && questions.length ? (
        <div className="rounded-2xl border border-brand-green-200 bg-white shadow-card">
          <div className="flex flex-col gap-4 px-5 py-5 sm:flex-row sm:items-center sm:justify-between sm:px-6">
            <div className="flex items-start gap-3">
              <span className="inline-flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-brand-green-50 text-brand-green-600">
                <Hourglass className="h-5 w-5" aria-hidden="true" />
              </span>
              <div>
                <div className="font-semibold text-slate-900">Finished?</div>
                <div className="mt-0.5 text-sm text-slate-600">
                  {answeredCount < total
                    ? `${total - answeredCount} question${total - answeredCount === 1 ? "" : "s"} not answered yet. Check, then submit when you're ready.`
                    : "Check your answers, then submit when you're ready."}
                  {waiting ? ` Submitting also sends the ${waitingText} not sent yet.` : ""}
                </div>
              </div>
            </div>
            <SubmitExamButton onSubmit={submitExam} busy={submitting} />
          </div>
          {submitError ? (
            <p role="alert" className="mx-5 mb-5 flex items-start gap-2 rounded-xl border border-red-200 bg-red-50 px-3 py-2 text-sm text-red-800 sm:mx-6">
              <AlertCircle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
              {submitError}
            </p>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}

import { redirect } from "next/navigation";
import { HELP } from "@/lib/portal-help";
import { CheckCircle2, Clock, EyeOff, FileQuestion, Lock, PlayCircle, Save, Wifi } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import ExamGuardClient from "./ExamGuardClient";
import LockedWatcher from "./LockedWatcher";
import ExamAnswersClient from "./ExamAnswersClient";
import { firstOrNull } from "@/lib/relations";
import { Card, CardBody } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { Field } from "@/components/ui/form-section";
import { StatCard } from "@/components/ui/stat-card";
import SubmitButton from "@/components/submit-button";
import { ButtonLink } from "@/components/ui/button";
import { PortalNotice, PortalPageHeader, portalMessages } from "../../_components/portal-ui";

type SessionRow = {
  id: string;
  test_id: string;
  requires_secret_code: boolean;
  results_released_at: string | null;
  exam_tests: Array<{ id: string; name: string; duration_minutes: number }>;
};

type AttemptRow = {
  id: string;
  locked_at: string | null;
  status: string;
  lock_count: number;
  secret_code_verified: boolean;
  submitted_at: string | null;
  obtained_marks: number;
  max_marks: number;
  percent: number;
};

type StudentLinkRow = { student_id: string };

type QuestionRow = {
  id: string;
  question_type: string;
  prompt: string;
  marks: number;
  options: unknown | null;
  image_url?: string | null;
};

type AnswerRow = { question_id: string; answer: unknown; client_rev?: number | string | null };

export default async function PortalExamRunnerPage({
  params,
  searchParams
}: {
  params: Promise<{ id: string }>;
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { id } = await params;
  const sp = (await searchParams) ?? {};
  const startErrorRaw = Array.isArray(sp.e) ? sp.e[0] : sp.e;
  const startError = typeof startErrorRaw === "string" && startErrorRaw.trim().length ? startErrorRaw.trim().slice(0, 300) : null;
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const {
    data: { user }
  } = await supabase.auth.getUser();

  if (!user) return null;

  const { data: studentLink } = await supabase
    .from("student_user_links")
    .select("student_id")
    .eq("user_id", user.id)
    .maybeSingle();

  const studentId = (studentLink as StudentLinkRow | null)?.student_id ?? null;
  if (!studentId)
    return <PortalNotice back={{ href: "/portal/exams", label: "Exams" }} title="Exam" message={portalMessages.noStudent} />;

  const { data: sessionData } = await supabase
    .from("exam_test_sessions")
    .select("id, test_id, requires_secret_code, results_released_at, exam_tests(id, name, duration_minutes)")
    .eq("id", id)
    .maybeSingle();

  const session = (sessionData ?? null) as unknown as SessionRow | null;
  if (!session)
    return (
      <PortalNotice
        back={{ href: "/portal/exams", label: "Exams" }}
        title="Exam"
        heading="This exam isn't available"
        message="It may have closed, not opened yet, or not be set for your class. Check the exams list or ask your teacher."
        icon={FileQuestion}
        action={
          <ButtonLink href="/portal/exams" variant="secondary">
            Back to exams
          </ButtonLink>
        }
      />
    );

  const test = firstOrNull(session.exam_tests);

  // Lock settings for this exam (20261130). Before that update the columns don't exist: the usual rule applies.
  const { data: lockData, error: lockError } = await supabase
    .from("exam_test_sessions")
    .select("lock_away_seconds, lock_on_cutoff")
    .eq("id", id)
    .maybeSingle();
  const lock = (lockError ? null : (lockData as { lock_away_seconds: number | null; lock_on_cutoff: boolean } | null)) ?? {
    lock_away_seconds: 10,
    lock_on_cutoff: true
  };
  const awaySeconds = lock.lock_away_seconds;
  const awayWords = awaySeconds === null ? null : awaySeconds % 60 === 0 ? (awaySeconds === 60 ? "1 minute" : `${awaySeconds / 60} minutes`) : `${awaySeconds} seconds`;

  const { data: attemptData } = await supabase
    .from("exam_attempts")
    .select(
      "id, locked_at, status, lock_count, secret_code_verified, submitted_at, obtained_marks, max_marks, percent"
    )
    .eq("session_id", id)
    .eq("student_id", studentId)
    .maybeSingle();

  const attempt = (attemptData ?? null) as AttemptRow | null;

  const attemptId = typeof attempt?.id === "string" && attempt.id.length ? attempt.id : null;

  async function startAttempt(formData: FormData) {
    "use server";

    const secretCode = String(formData.get("secret_code") ?? "").trim();

    const supabase = getSupabaseServerClient();
    if (!supabase) return;

    const { data, error } = await supabase.rpc("start_exam_attempt", {
      session_uuid: id,
      secret_code_input: secretCode.length ? secretCode : null
    });

    if (error || !data) {
      redirect(`/portal/exams/${id}?e=${encodeURIComponent(error?.message ?? "Could not start")}`);
    }

    redirect(`/portal/exams/${id}`);
  }

  const { data: questionsData, error: questionsError } = await supabase
    .from("exam_questions")
    // "*" so exams still load before the image_url column migration has been run.
    .select("*")
    .eq("test_id", session.test_id)
    .eq("active", true)
    .order("created_at", { ascending: true })
    .limit(500);

  // Only the fields the exam screen needs are passed on to the browser.
  const questions: QuestionRow[] = ((questionsData ?? []) as QuestionRow[]).map((q) => ({
    id: q.id,
    question_type: q.question_type,
    prompt: q.prompt,
    marks: q.marks,
    options: q.options,
    image_url: q.image_url ?? null
  }));

  const canRenderExam =
    !!attemptId && (!session.requires_secret_code || attempt?.secret_code_verified === true);

  // Check in on every load: this notices a power cut or lost connection (the exam then locks and the clock stops at
  // the last check-in), restarts the clock after an unlock, and hands the answers in if time has run out.
  // Before the 24 Nov 2026 database update the call fails and the attempt row is used as it is.
  type CheckIn = { seconds_left: number | null; locked: boolean; submitted: boolean; locked_reason: string | null };
  let check: CheckIn | null = null;
  if (canRenderExam && attemptId && !attempt?.submitted_at) {
    const { data } = await supabase.rpc("exam_checkin", { p_attempt: attemptId, p_event: "load", p_hidden_seconds: null });
    check = ((Array.isArray(data) ? data[0] : data) as CheckIn | null) ?? null;
  }

  const isSubmitted = check?.submitted || !!attempt?.submitted_at || attempt?.status === "submitted" || attempt?.status === "graded";

  const isLocked = !isSubmitted && (check ? check.locked : !!attempt?.locked_at || attempt?.status === "locked");
  const lockedReason = check?.locked_reason ?? null;

  // "*" so the answers' version numbers (client_rev, 20261130) come when they exist; only three fields go to the page.
  const { data: answersData } = canRenderExam
    ? await supabase.from("exam_attempt_answers").select("*").eq("attempt_id", attemptId)
    : { data: [] as unknown[] };

  const initialAnswers = ((answersData ?? []) as AnswerRow[]).map((a) => ({
    question_id: a.question_id,
    answer: a.answer,
    client_rev: a.client_rev ?? null
  }));

  return (
    <div className="mx-auto max-w-3xl space-y-6">
      <PortalPageHeader
        help={HELP.exams}
        back={{ href: "/portal/exams", label: "Exams" }}
        title={test?.name ?? "Exam"}
        description={
          <span className="inline-flex flex-wrap items-center gap-x-4 gap-y-1">
            <span className="inline-flex items-center gap-1.5">
              <Clock className="h-4 w-4 text-slate-400" aria-hidden="true" />
              {test?.duration_minutes ?? "—"} minutes
            </span>
            {questions.length ? (
              <span>
                {questions.length} question{questions.length === 1 ? "" : "s"}
              </span>
            ) : null}
          </span>
        }
      />

      {questionsError ? (
        <Alert tone="danger" title="The questions couldn't be loaded">
          Please tell the exam supervisor. ({questionsError.message})
        </Alert>
      ) : null}

      {isLocked ? (
        <Card className="border-red-200">
          <div className="flex flex-col items-center px-6 py-10 text-center">
            <span className="inline-flex h-16 w-16 items-center justify-center rounded-2xl bg-red-50 text-red-600">
              <Lock className="h-8 w-8" aria-hidden="true" />
            </span>
            {attemptId ? <LockedWatcher attemptId={attemptId} /> : null}
            <h2 className="mt-4 font-display text-2xl font-semibold text-slate-900">Your exam is locked</h2>
            <p className="mt-2 max-w-md text-sm leading-relaxed text-slate-600">
              {lockedReason === "rescheduled"
                ? "This exam has been moved to another time, so it is paused. You carry on where you stopped, with the time you had left, when it opens again."
                : lockedReason === "interrupted"
                  ? "Your exam was cut off (for example by a power cut or lost connection), so it was locked to keep things fair."
                  : `You were away from the exam page for ${awayWords ?? "too long"} or more, so it was locked to keep things fair.`}{" "}
              {lockedReason === "rescheduled"
                ? "Check Exams for the new time, then ask the exam supervisor to unlock it."
                : "Please raise your hand and ask the exam supervisor to unlock it."}
            </p>
            <p className="mt-2 max-w-md text-sm leading-relaxed text-slate-600">
              Your answers are kept (any not sent yet are safe on this device) and your clock is paused. This page opens
              again by itself once you are unlocked.
            </p>
            <p className="mt-3 text-xs text-slate-400">Times locked: {attempt?.lock_count ?? 0}</p>
          </div>
        </Card>
      ) : !canRenderExam ? (
        <Card>
          <CardBody className="space-y-6">
            <div>
              <h2 className="font-display text-2xl font-semibold text-slate-900">Ready to begin?</h2>
              <p className="mt-1 text-sm text-slate-600">Read these before you start.</p>
            </div>
            <ul className="space-y-3 text-sm text-slate-700">
              <li className="flex gap-3">
                <span className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-red-50 text-red-600">
                  <EyeOff className="h-5 w-5" aria-hidden="true" />
                </span>
                <span className="pt-2">
                  <span className="font-semibold text-slate-900">Stay on this page.</span>{" "}
                  {awayWords
                    ? `Switching apps, tabs or windows for ${awayWords} or more locks your exam until the supervisor unlocks it.`
                    : "Leaving it is recorded, and your clock keeps running while you are away."}
                </span>
              </li>
              <li className="flex gap-3">
                <span className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-brand-green-50 text-brand-green-600">
                  <Save className="h-5 w-5" aria-hidden="true" />
                </span>
                <span className="pt-2">
                  Your answers are kept on this device the moment you choose them and sent to the school as you go, so a
                  power cut or lost connection doesn&apos;t lose them. The clock starts when you press Start and pauses if
                  you are cut off; your answers are handed in when time runs out.
                </span>
              </li>
              <li className="flex gap-3">
                <span className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-xl bg-sky-50 text-sky-600">
                  <Wifi className="h-5 w-5" aria-hidden="true" />
                </span>
                <span className="pt-2">Make sure you have a good connection and enough time.</span>
              </li>
            </ul>

            <form action={startAttempt} className="space-y-4 border-t border-slate-100 pt-6">
              {startError ? (
                <Alert tone="danger" title="We couldn't start your exam">
                  {startError}
                </Alert>
              ) : null}
              <Field
                label={session.requires_secret_code ? "Exam code" : "Exam code (optional)"}
                htmlFor="exam-secret-code"
                hint={session.requires_secret_code ? "Your supervisor will give you this code." : undefined}
              >
                <input
                  id="exam-secret-code"
                  className="gf-input h-12 text-base tracking-widest"
                  name="secret_code"
                  autoComplete="off"
                  autoCapitalize="characters"
                  spellCheck={false}
                  placeholder={session.requires_secret_code ? "Enter the code" : "Leave blank if you have none"}
                />
              </Field>
              <SubmitButton variant="primary" size="lg" pendingText="Starting…">
                <span className="inline-flex items-center gap-2">
                  <PlayCircle className="h-5 w-5" aria-hidden="true" />
                  Start exam
                </span>
              </SubmitButton>
            </form>
          </CardBody>
        </Card>
      ) : isSubmitted ? (
        <div className="space-y-6">
          <Alert tone="success" title="Submission received">
            Well done for finishing! Your answers are saved and can no longer be changed.
          </Alert>

          {session.results_released_at ? (
            <div className="grid gap-4 sm:grid-cols-3">
              <StatCard label="Marks obtained" value={Number(attempt?.obtained_marks ?? 0).toFixed(2)} icon={CheckCircle2} tone="green" />
              <StatCard label="Out of" value={Number(attempt?.max_marks ?? 0).toFixed(2)} tone="slate" />
              <StatCard label="Score" value={`${Number(attempt?.percent ?? 0).toFixed(2)}%`} tone="gold" />
            </div>
          ) : (
            <Alert tone="info" title="Results coming soon">
              Your teacher will release the results once marking is done.
            </Alert>
          )}

          {attemptId ? (
            <ExamAnswersClient attemptId={attemptId} questions={questions} initialAnswers={initialAnswers} readOnly />
          ) : null}
        </div>
      ) : (
        <>

          <Alert tone="warning">
            <span className="font-semibold">Stay on this page</span> until you submit.{" "}
            {awayWords ? `Leaving it for ${awayWords} or more locks your exam.` : "Leaving it is recorded."} Your answers are handed in
            automatically when time runs out.
          </Alert>

          {attemptId ? (
            <ExamAnswersClient
              attemptId={attemptId}
              questions={questions}
              initialAnswers={initialAnswers}
              timer={<ExamGuardClient attemptId={attemptId} initialSecondsLeft={check?.seconds_left ?? null} awaySeconds={awaySeconds} />}
            />
          ) : null}

        </>
      )}
    </div>
  );
}

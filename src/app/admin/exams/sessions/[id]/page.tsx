import Link from "next/link";
import { getTeacherAccess, teacherTestFilter } from "@/lib/teacher-access";
import { redirect } from "next/navigation";
import { revalidatePath } from "next/cache";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { CalendarX, ClipboardList, ListChecks, Pencil, Users } from "lucide-react";
import SubmitButton from "@/components/submit-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card } from "@/components/ui/card";
import { FormSection, Field } from "@/components/ui/form-section";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { buttonClasses } from "@/components/ui/button";
import { lagosEndIso, lagosStartIso, sessionVisibility, toLagosDateInput, toLagosTimeInput } from "@/lib/lagos-dates";
import { SessionSchedulePanels, type SessionEvent } from "@/components/exams/session-schedule-panels";
import type { LockSettings } from "@/lib/exam-resilience";
import UrlToast from "@/components/url-toast";
import { failWithToast, NO_DB_MESSAGE } from "../../_components/feedback";
import {
  countByType,
  formatDescriptionWithTargets,
  groupCounts,
  hasTargets,
  parseDescriptionAndTargets,
  targetProgress
} from "@/lib/exam-targets";
import { LEARN } from "@/lib/learn-guides";

type SessionRow = {
  id: string;
  test_id: string;
  class_id: string | null;
  academic_year_id: string | null;
  academic_term_id: string | null;
  starts_at: string | null;
  ends_at: string | null;
  status: string;
  requires_secret_code: boolean;
  secret_code: string | null;
  active: boolean;
};

type TestRow = { id: string; name: string; approval_status?: string | null };

type ClassRow = { id: string; level: string; name: string };

type YearRow = { id: string; name: string };

type TermRow = { id: string; name: string };

function asString(v: unknown) {
  return typeof v === "string" ? v : "";
}

function withTimeout<T>(promise: Promise<T>, ms: number) {
  return Promise.race([
    promise,
    new Promise<T>((_, reject) => setTimeout(() => reject(new Error("DatabaseTimeout")), ms))
  ]);
}


export default async function AdminExamSessionEditPage({
  params
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  // Teachers only get the tests of the subjects they teach.
  const testLimit = teacherTestFilter(await getTeacherAccess(supabase));

  let loadErrorMsg: string | null = null;
  let sessionData: unknown = null;
  let tests: unknown = null;
  let classes: unknown = null;
  let years: unknown = null;
  let terms: unknown = null;

  try {
    const result = await withTimeout(
      Promise.all([
        supabase
          .from("exam_test_sessions")
          .select(
            "id, test_id, class_id, academic_year_id, academic_term_id, starts_at, ends_at, status, requires_secret_code, active"
          )
          .eq("id", id)
          .maybeSingle(),
        (() => {
          const q = supabase.from("exam_tests").select("*").eq("active", true);
          return (testLimit ? q.or(testLimit) : q).order("created_at", { ascending: false });
        })(),
        supabase.from("classes").select("id, level, name").eq("active", true).order("level").order("name"),
        supabase.from("academic_years").select("id, name").order("name", { ascending: false }),
        supabase.from("academic_terms").select("id, name").order("starts_on", { ascending: false })
      ]),
      6000
    );

    sessionData = (result[0] as { data?: unknown })?.data ?? null;
    tests = (result[1] as { data?: unknown })?.data ?? null;
    classes = (result[2] as { data?: unknown })?.data ?? null;
    years = (result[3] as { data?: unknown })?.data ?? null;
    terms = (result[4] as { data?: unknown })?.data ?? null;
  } catch (e) {
    loadErrorMsg = e instanceof Error ? e.message : String(e);
  }

  if (loadErrorMsg) {
    return (
      <div className="space-y-6">
        <PageHeader
          learn={LEARN.sessions} back={{ href: "/admin/exams/sessions", label: "Back to sessions" }} eyebrow="Exams" title="Edit session" />
        <Alert tone="warning" title="Session editor temporarily unavailable">
          {loadErrorMsg}
        </Alert>
      </div>
    );
  }

  const session = (sessionData ?? null) as unknown as SessionRow | null;
  // The secret code can't be read from the table (20261127b): it comes from exam_session_details, only for admins,
  // the paper's teacher and the room's conductors. Before that update, read it the old way.
  let canChange = true;
  let detailName: { test: string | null; level: string | null; cls: string | null } | null = null;
  if (session) {
    session.secret_code = null;
    const { data: det, error: detError } = await supabase.rpc("exam_session_details", { p_sessions: [session.id] });
    if (!detError) {
      const d = ((det ?? []) as Array<{
        secret_code: string | null;
        can_change: boolean;
        test_name: string | null;
        class_level: string | null;
        class_name: string | null;
      }>)[0];
      session.secret_code = d?.secret_code ?? null;
      canChange = !!d?.can_change;
      if (d) detailName = { test: d.test_name, level: d.class_level, cls: d.class_name };
    } else {
      const { data: old } = await supabase.from("exam_test_sessions").select("secret_code").eq("id", session.id).maybeSingle();
      session.secret_code = (old as { secret_code: string | null } | null)?.secret_code ?? null;
    }
  }
  if (!session) {
    return (
      <div className="space-y-6">
        <PageHeader
          learn={LEARN.sessions} back={{ href: "/admin/exams/sessions", label: "Back to sessions" }} eyebrow="Exams" title="Session not found" />
        <Card>
          <EmptyState
            icon={CalendarX}
            title="Session not found"
            description="It may have been deleted. Go back to the sessions list to pick another one."
          />
        </Card>
      </div>
    );
  }

  const testRows = (tests ?? []) as Array<TestRow & { inactive?: boolean }>;
  const classRows = (classes ?? []) as Array<ClassRow & { inactive?: boolean }>;
  const yearRows = (years ?? []) as YearRow[];
  const termRows = (terms ?? []) as TermRow[];

  // The lists above only hold active tests/classes. Keep the session's current ones selectable
  // (marked inactive) so saving never silently switches them.
  if (session.test_id && !testRows.some((t) => t.id === session.test_id)) {
    const { data: currentTest } = await supabase.from("exam_tests").select("id, name").eq("id", session.test_id).maybeSingle();
    testRows.unshift({
      id: session.test_id,
      name: (currentTest as TestRow | null)?.name ?? detailName?.test ?? "Current test",
      // Another teacher's paper isn't "inactive", the viewer just can't open it.
      inactive: !detailName?.test || !!(currentTest as TestRow | null)
    });
  }
  if (session.class_id && !classRows.some((c) => c.id === session.class_id)) {
    const { data: currentClass } = await supabase.from("classes").select("id, level, name").eq("id", session.class_id).maybeSingle();
    const cls = currentClass as ClassRow | null;
    classRows.unshift({
      id: session.class_id,
      level: cls?.level ?? detailName?.level ?? "",
      name: cls?.name ?? detailName?.cls ?? "Current class",
      inactive: !detailName?.cls || !!cls
    });
  }
  if (session.academic_year_id && !yearRows.some((y) => y.id === session.academic_year_id)) {
    yearRows.unshift({ id: session.academic_year_id, name: "Current year" });
  }
  if (session.academic_term_id && !termRows.some((t) => t.id === session.academic_term_id)) {
    termRows.unshift({ id: session.academic_term_id, name: "Current term" });
  }

  // Number of questions planned for the session's test (stored as the test's targets), next to how
  // many are already set, so it can be changed for sessions that were created before targets existed.
  const [{ data: sessionTestData }, { data: sessionQuestionsData }] = await Promise.all([
    supabase.from("exam_tests").select("*").eq("id", session.test_id).maybeSingle(),
    supabase.from("exam_questions").select("question_type").eq("test_id", session.test_id)
  ]);
  const sessionTest = sessionTestData as { id: string; name: string; description: string | null; approval_status?: string | null } | null;
  const { targets } = parseDescriptionAndTargets(sessionTest?.description ?? null);
  const setCounts = countByType(((sessionQuestionsData ?? []) as Array<{ question_type: string }>).map((q) => q.question_type));
  const setGroups = groupCounts(setCounts);
  const progress = targetProgress(targets, setCounts);
  const perTypeMode = hasTargets(targets) && !(targets.objective > 0 || targets.theory > 0);
  const plannedGroups = perTypeMode ? groupCounts(targets) : { objective: targets.objective ?? 0, theory: targets.theory ?? 0 };

  // Started? Writing now? Lock settings and history (20261130; null before that update).
  const [{ data: startedData, error: startedError }, { count: writingCount }, { data: lockData, error: lockError }, { data: eventData, error: eventError }, { data: me }] =
    await Promise.all([
      supabase.rpc("exam_session_has_attempts", { p_session: id }),
      supabase.from("exam_attempts").select("id", { count: "exact", head: true }).eq("session_id", id).is("submitted_at", null),
      supabase.from("exam_test_sessions").select("lock_away_seconds, lock_on_cutoff").eq("id", id).maybeSingle(),
      supabase
        .from("exam_session_events")
        .select("id, action, detail, reason, note, done_by_name, created_at")
        .eq("session_id", id)
        .order("created_at", { ascending: false })
        .limit(50),
      supabase.auth.getUser().then(async ({ data: { user } }) =>
        user ? supabase.from("profiles").select("role").eq("id", user.id).maybeSingle() : { data: null }
      )
    ]);
  let started = !startedError && startedData === true;
  if (startedError) {
    const { count } = await supabase.from("exam_attempts").select("id", { count: "exact", head: true }).eq("session_id", id);
    started = (count ?? 0) > 0;
  }
  const lock = lockError ? null : ((lockData ?? null) as LockSettings | null);
  const events = eventError ? null : ((eventData ?? []) as SessionEvent[]);
  const role = (me as { role?: string } | null)?.role ?? "";
  const isAdmin = role === "admin" || role === "super_admin";
  // Once learners have started, the dates change only with "Move this exam" (with a reason) and the paper never.
  const datesLocked = started && lock !== null;

  async function updateQuestionNumbers(formData: FormData) {
    "use server";

    const path = `/admin/exams/sessions/${id}`;
    const supabase = getSupabaseServerClient();
    if (!supabase) failWithToast(path, NO_DB_MESSAGE);

    // Use the session's saved test, not the (possibly changed, unsaved) select in the other form.
    const { data: current } = await supabase.from("exam_test_sessions").select("test_id").eq("id", id).maybeSingle();
    const testId = (current as { test_id: string } | null)?.test_id;
    if (!testId) failWithToast(path, "Session not found.");

    const objective = Math.max(0, Math.floor(Number(formData.get("target_objective") ?? "0") || 0));
    const theory = Math.max(0, Math.floor(Number(formData.get("target_theory") ?? "0") || 0));

    const { data: test } = await supabase.from("exam_tests").select("description").eq("id", testId).maybeSingle();
    if (!test) failWithToast(path, "Test not found.");

    const newTargets: Record<string, number> = {};
    if (objective > 0) newTargets.objective = objective;
    if (theory > 0) newTargets.theory = theory;
    const { description: cleanDesc } = parseDescriptionAndTargets((test as { description: string | null }).description);

    const { error: updateError } = await supabase
      .from("exam_tests")
      .update({ description: formatDescriptionWithTargets(cleanDesc, newTargets) })
      .eq("id", testId);
    if (updateError) failWithToast(path, `Could not save the number of questions: ${updateError.message}`);

    revalidatePath(path);
    revalidatePath(`/admin/exams/tests/${testId}`);
    revalidatePath("/admin/exams/tests");
    redirect(`${path}?toast=${encodeURIComponent("Number of questions saved")}&toast_type=success`);
  }

  async function updateSession(formData: FormData) {
    "use server";

    const testId = asString(formData.get("test_id")).trim();
    const classIdRaw = asString(formData.get("class_id")).trim();
    const yearIdRaw = asString(formData.get("academic_year_id")).trim();
    const termIdRaw = asString(formData.get("academic_term_id")).trim();
    const startDate = asString(formData.get("start_date")).trim();
    const endDate = asString(formData.get("end_date")).trim();
    const startTime = asString(formData.get("start_time")).trim();
    const endTime = asString(formData.get("end_time")).trim();
    const keepDates = asString(formData.get("dates_locked")) === "1";
    const status = asString(formData.get("status")).trim() || "draft";
    const isActive = asString(formData.get("active")).trim() === "on";
    const requiresSecretCode = asString(formData.get("requires_secret_code")).trim() === "on";
    const secretCode = asString(formData.get("secret_code")).trim();
    // A code that is required but empty locks every learner out (nothing they type can match).
    if (requiresSecretCode && !secretCode) failWithToast(`/admin/exams/sessions/${id}`, "Type the secret code learners will use, or untick 'Require secret code to start'.");

    if (!testId) failWithToast(`/admin/exams/sessions/${id}`, "Select a test.");
    if (!classIdRaw) failWithToast(`/admin/exams/sessions/${id}`, "Choose the class that sits this exam.");
    const startsAt = startDate.length ? lagosStartIso(startDate, startTime) : null;
    const endsAt = endDate.length ? lagosEndIso(endDate, endTime) : null;
    if (startsAt && endsAt && endsAt <= startsAt) {
      redirect(`/admin/exams/sessions/${id}?toast=${encodeURIComponent("The end must be after the start")}&toast_type=error`);
    }

    const supabase = getSupabaseServerClient();
    if (!supabase) failWithToast(`/admin/exams/sessions/${id}`, NO_DB_MESSAGE);

    const { error: saveError, data: saved } = await supabase
      .from("exam_test_sessions")
      .update({
        test_id: testId,
        class_id: classIdRaw,
        academic_year_id: yearIdRaw.length ? yearIdRaw : null,
        academic_term_id: termIdRaw.length ? termIdRaw : null,
        ...(keepDates ? {} : { starts_at: startsAt, ends_at: endsAt }),
        status,
        active: isActive,
        requires_secret_code: requiresSecretCode,
        secret_code: requiresSecretCode && secretCode.length ? secretCode : null
      })
      .eq("id", id)
      .select("id");
    if (saveError) failWithToast(`/admin/exams/sessions/${id}`, saveError.message);
    if (!saved?.length) failWithToast(`/admin/exams/sessions/${id}`, "Only admins, or a teacher of this subject and class, can change this session.");

    revalidatePath("/admin/exams/sessions");
    revalidatePath(`/admin/exams/sessions/${id}`);
    revalidatePath(`/admin/exams/sessions/${id}/attempts`);
    revalidatePath(`/admin/exams/sessions/${id}/conductors`);
    revalidatePath("/portal/exams");
    redirect(`/admin/exams/sessions/${id}?toast=${encodeURIComponent("Session saved")}&toast_type=success`);
  }

  const visibility = sessionVisibility({
    ...session,
    approved: sessionTest?.approval_status === undefined || sessionTest?.approval_status === null ? null : sessionTest.approval_status === "approved"
  });

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.sessions}
        back={{ href: "/admin/exams/sessions", label: "Back to sessions" }}
        eyebrow="Exams"
        title={canChange ? "Edit session" : "Session"}
        description={canChange ? "Update the class, dates, and access settings for this session." : "The class, dates and access settings for this session."}
        actions={
          <>
            <Link className={buttonClasses({ variant: "secondary" })} href={`/admin/exams/sessions/${id}/attempts`}>
              <ClipboardList className="h-4 w-4" aria-hidden="true" />
              Exam room &amp; results
            </Link>
            <Link className={buttonClasses({ variant: "secondary" })} href={`/admin/exams/sessions/${id}/conductors`}>
              <Users className="h-4 w-4" aria-hidden="true" />
              Conductors
            </Link>
          </>
        }
      />

      <Alert tone={visibility.visible ? "success" : "warning"} title={<>Learners: {visibility.reason}</>}>
        {visibility.visible
          ? "Only learners in the selected class can see it."
          : "Learners can't see this session right now."}
      </Alert>

      {session.requires_secret_code && !session.secret_code && canChange ? (
        <Alert tone="danger" title="No secret code set: learners can't start this exam">
          Type the code learners will use in &lsquo;Secret code&rsquo; below, or untick &lsquo;Require secret code to start&rsquo;, then save.
        </Alert>
      ) : null}

      {!canChange ? (
        <Alert tone="info" title="You can look but not change this session">
          Only admins and the teacher who set this paper can change it. The secret code is shown to them and to this room&apos;s conductors.
        </Alert>
      ) : null}

      <form action={updateSession}>
        <FormSection
          title="Session settings"
          description="Which test, who sits it, and when."
          footer={
            canChange ? (
              <SubmitButton variant="primary" pendingText="Saving…">
                Save changes
              </SubmitButton>
            ) : null
          }
        >
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Test" htmlFor="session-test" required>
              {datesLocked ? <input type="hidden" name="test_id" value={session.test_id} /> : null}
              <select
                id="session-test"
                className="gf-select"
                name={datesLocked ? undefined : "test_id"}
                defaultValue={session.test_id}
                required
                disabled={datesLocked}
              >
                {testRows.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                    {t.inactive ? " (inactive)" : ""}
                    {t.approval_status && t.approval_status !== "approved" ? " (not approved yet)" : ""}
                  </option>
                ))}
              </select>
              <p className="gf-hint">
                {datesLocked
                  ? "Learners have sat this paper here, so it can't be swapped. Create a new session for another paper."
                  : "You can set it open now: learners see it as soon as an admin approves the test."}
              </p>
            </Field>

            <Field label="Class" htmlFor="session-class" required>
              <select id="session-class" className="gf-select" name="class_id" defaultValue={session.class_id ?? ""} required>
                <option value="" disabled>
                  Choose the class
                </option>
                {classRows.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.level} - {c.name}
                    {c.inactive ? " (inactive)" : ""}
                  </option>
                ))}
              </select>
            </Field>

            <Field label="Academic year (optional)" htmlFor="session-year">
              <select id="session-year" className="gf-select" name="academic_year_id" defaultValue={session.academic_year_id ?? ""}>
                <option value="">—</option>
                {yearRows.map((y) => (
                  <option key={y.id} value={y.id}>
                    {y.name}
                  </option>
                ))}
              </select>
            </Field>

            <Field label="Academic term (optional)" htmlFor="session-term">
              <select id="session-term" className="gf-select" name="academic_term_id" defaultValue={session.academic_term_id ?? ""}>
                <option value="">—</option>
                {termRows.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                  </option>
                ))}
              </select>
            </Field>

            {datesLocked ? (
              <div className="sm:col-span-2">
                <input type="hidden" name="dates_locked" value="1" />
                <Alert tone="info" title="Learners have started this exam">
                  To change its date or time, use <a className="gf-link" href="#move">Move this exam</a> below. It keeps everyone&apos;s
                  work, asks for a reason and tells the class.
                </Alert>
              </div>
            ) : (
              <>
                <Field label="Start date (optional)" htmlFor="session-start" hint="Learners can see the exam from this day.">
                  <input id="session-start" className="gf-input" name="start_date" type="date" defaultValue={toLagosDateInput(session.starts_at)} />
                </Field>
                <Field label="Start time (optional)" htmlFor="session-start-time" hint="Blank = from the start of the day.">
                  <input id="session-start-time" className="gf-input" name="start_time" type="time" defaultValue={toLagosTimeInput(session.starts_at)} />
                </Field>
                <Field
                  label="End date (optional)"
                  htmlFor="session-end"
                  hint={<>The time each learner gets comes from the test&apos;s duration.</>}
                >
                  <input id="session-end" className="gf-input" name="end_date" type="date" defaultValue={toLagosDateInput(session.ends_at)} />
                </Field>
                <Field label="End time (optional)" htmlFor="session-end-time" hint="Blank = until the end of the day.">
                  <input id="session-end-time" className="gf-input" name="end_time" type="time" defaultValue={toLagosTimeInput(session.ends_at)} />
                </Field>
              </>
            )}

            <Field label="Status" htmlFor="session-status">
              <select id="session-status" className="gf-select" name="status" defaultValue={session.status}>
                <option value="active">Open to learners (between the dates)</option>
                <option value="draft">Draft (hidden from learners)</option>
                <option value="closed">closed</option>
              </select>
              <label className="mt-3 flex items-center gap-2 text-sm text-slate-700">
                <input className="gf-checkbox" name="active" type="checkbox" defaultChecked={session.active} />
                Active
              </label>
            </Field>

            <Field label="Secret code (optional)" htmlFor="session-secret">
              <input
                id="session-secret"
                className="gf-input"
                name="secret_code"
                placeholder={!canChange && session.requires_secret_code ? "Hidden" : "Only if required"}
                defaultValue={session.secret_code ?? ""}
                disabled={!canChange}
              />
              <label className="mt-3 flex items-center gap-2 text-sm text-slate-700">
                <input
                  className="gf-checkbox"
                  name="requires_secret_code"
                  type="checkbox"
                  defaultChecked={session.requires_secret_code}
                />
                Require secret code to start
              </label>
            </Field>
          </div>
        </FormSection>
      </form>

      <SessionSchedulePanels
        sessionId={id}
        back={`/admin/exams/sessions/${id}`}
        canChange={canChange}
        isAdmin={isAdmin}
        startsAt={session.starts_at}
        endsAt={session.ends_at}
        writing={writingCount ?? 0}
        lock={lock}
        events={events}
      />

      {canChange ? (
      <form action={updateQuestionNumbers}>
        <FormSection
          title="Number of questions"
          description={
            <>
              How many questions <strong className="font-semibold text-slate-700">{sessionTest?.name ?? "this test"}</strong> should
              have. This is saved on the test, so every session using it shows the same numbers.
            </>
          }
          footer={
            <>
              <Link className={buttonClasses({ variant: "ghost", size: "sm" })} href={`/admin/exams/tests/${session.test_id}`}>
                <Pencil className="h-4 w-4" aria-hidden="true" />
                Open test questions
              </Link>
              <SubmitButton variant="primary" pendingText="Saving…">
                Save number of questions
              </SubmitButton>
            </>
          }
        >
          <div className="space-y-4">
            <Alert
              tone={progress.totalTarget > 0 ? (progress.met ? "success" : "warning") : "info"}
              title={
                <>
                  <ListChecks className="mr-1 inline h-4 w-4 align-[-2px]" aria-hidden="true" />
                  {progress.totalTarget > 0
                    ? `${progress.totalSet} / ${progress.totalTarget} questions set`
                    : `${setGroups.objective + setGroups.theory} question${setGroups.objective + setGroups.theory === 1 ? "" : "s"} set, no number planned yet`}
                </>
              }
            >
              Already set: {setGroups.objective} objective and {setGroups.theory} theory.
              {progress.totalTarget > 0 && !progress.met ? ` ${progress.remaining} still to set.` : ""}
            </Alert>

            <div className="grid gap-4 sm:grid-cols-2">
              <Field
                label="Objective questions"
                htmlFor="session-target-objective"
                hint="Multiple choice, true / false and fill in the blank."
              >
                <input
                  id="session-target-objective"
                  className="gf-input"
                  name="target_objective"
                  type="number"
                  min={0}
                  defaultValue={hasTargets(targets) ? plannedGroups.objective : setGroups.objective}
                />
              </Field>
              <Field label="Theory questions" htmlFor="session-target-theory" hint="Short answer and essay questions.">
                <input
                  id="session-target-theory"
                  className="gf-input"
                  name="target_theory"
                  type="number"
                  min={0}
                  defaultValue={hasTargets(targets) ? plannedGroups.theory : setGroups.theory}
                />
              </Field>
            </div>
            {perTypeMode ? (
              <p className="text-xs text-slate-500">
                This test currently plans its questions by type. Saving here replaces that with the two totals above.
              </p>
            ) : null}
          </div>
        </FormSection>
      </form>
      ) : null}
    </div>
  );
}

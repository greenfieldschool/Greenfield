import Link from "next/link";
import { getTeacherAccess, teacherTestFilter } from "@/lib/teacher-access";
import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import {
  CalendarDays,
  CircleCheck,
  ClipboardList,
  Eye,
  EyeOff,
  Info,
  KeyRound,
  Lock,
  Pencil,
  PencilLine,
  Plus,
  Search,
  Users,
  X
} from "lucide-react";
import SubmitButton from "@/components/submit-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { FormSection, Field } from "@/components/ui/form-section";
import { StatCard } from "@/components/ui/stat-card";
import { Badge } from "@/components/ui/badge";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { buttonClasses } from "@/components/ui/button";
import { Pagination, SessionStatusBadge } from "../_components/exam-ui";
import AdminSessionsDebugLogger from "./AdminSessionsDebugLogger";
import UrlToast from "@/components/url-toast";
import { safeFilterTerm } from "@/lib/postgrest";
import { formatLagosWhen, lagosEndIso, lagosStartIso, sessionVisibility } from "@/lib/lagos-dates";
import { failWithToast, NO_DB_MESSAGE } from "../_components/feedback";
import { LEARN } from "@/lib/learn-guides";

type TestRow = { id: string; name: string; approval_status?: string | null };
type ClassRow = { id: string; level: string; name: string };
type YearRow = { id: string; name: string };
type TermRow = { id: string; name: string };

// From exam_session_details(): the paper's name and class for every session the viewer can see (teachers can't
// read other teachers' papers or classes directly), and the secret code only for admins, the paper's teacher and
// the room's conductors (20261127b).
type SessionDetail = {
  session_id: string;
  test_name: string | null;
  subject_name: string | null;
  class_level: string | null;
  class_name: string | null;
  secret_code: string | null;
  can_change: boolean;
  approved: boolean | null;
  /** From 20261127c; undefined before it is run. */
  code_set?: boolean;
};

type SessionRow = {
  id: string;
  test_id: string;
  class_id: string | null;
  starts_at: string | null;
  ends_at: string | null;
  status: string;
  requires_secret_code: boolean;
  active: boolean;
};

function withTimeout<T>(promise: Promise<T>, ms: number) {
  return Promise.race([
    promise,
    new Promise<T>((_, reject) => setTimeout(() => reject(new Error("DatabaseTimeout")), ms))
  ]);
}

export default async function AdminExamSessionsPage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const sp = (await searchParams) ?? {};
  const debugRaw = sp.debug;
  const debugValue = Array.isArray(debugRaw) ? (debugRaw[0] ?? "") : (debugRaw ?? "");
  const debug = debugValue === "1" || debugValue === "true";

  const search = typeof sp.search === "string" ? sp.search.trim() : "";
  const classFilter = typeof sp.class_id === "string" ? sp.class_id.trim() : "";
  const statusFilter = typeof sp.status === "string" ? sp.status.trim() : "";
  const page = Number(sp.page ?? "1") || 1;
  const pageSize = 15;
  const offset = (page - 1) * pageSize;

  let totalCount = 0;
  let loadErrorMsg: string | null = null;

  let sessionRows: SessionRow[] = [];
  let testRows: TestRow[] = [];
  let classRows: ClassRow[] = [];
  let yearRows: YearRow[] = [];
  let termRows: TermRow[] = [];
  const details = new Map<string, SessionDetail>();
  let detailsLoaded = false;

  // Compute metrics (all sessions count)
  let totalSessionsCount = 0;
  let activeSessionsCount = 0;
  let draftSessionsCount = 0;
  let closedSessionsCount = 0;

  try {
    // 1. Get all tests & classes for mapping names and filter lists
    // Teachers only get the tests of the subjects they teach (their sessions are limited the same way by the database).
    const testLimit = teacherTestFilter(await getTeacherAccess(supabase));
    let testsQuery = supabase
      .from("exam_tests")
      // "*" so the list still loads before the 24 Nov 2026 approval column exists.
      .select("*")
      .eq("active", true);
    if (testLimit) testsQuery = testsQuery.or(testLimit);
    testsQuery = testsQuery
      .order("created_at", { ascending: false })
      .limit(500);
    const { data: testsData, error: testsError } = await withTimeout(Promise.resolve(testsQuery), 12000);
    if (testsError && !loadErrorMsg) {
      loadErrorMsg = String(testsError.message ?? "");
    }
    testRows = (testsData ?? []) as TestRow[];

    const classesQuery = supabase
      .from("classes")
      .select("id, level, name")
      .eq("active", true)
      .order("level")
      .order("name")
      .limit(500);
    const { data: classesData, error: classesError } = await withTimeout(Promise.resolve(classesQuery), 12000);
    if (classesError && !loadErrorMsg) {
      loadErrorMsg = String(classesError.message ?? "");
    }
    classRows = (classesData ?? []) as ClassRow[];

    const yearsQuery = supabase
      .from("academic_years")
      .select("id, name")
      .order("name", { ascending: false })
      .limit(50);
    const { data: yearsData, error: yearsError } = await withTimeout(Promise.resolve(yearsQuery), 12000);
    if (yearsError && !loadErrorMsg) {
      loadErrorMsg = String(yearsError.message ?? "");
    }
    yearRows = (yearsData ?? []) as YearRow[];

    const termsQuery = supabase
      .from("academic_terms")
      .select("id, name")
      .order("starts_on", { ascending: false })
      .limit(50);
    const { data: termsData, error: termsError } = await withTimeout(Promise.resolve(termsQuery), 12000);
    if (termsError && !loadErrorMsg) {
      loadErrorMsg = String(termsError.message ?? "");
    }
    termRows = (termsData ?? []) as TermRow[];

    // 2. Compute metrics (no filters applied)
    const { data: allSessions } = await supabase
      .from("exam_test_sessions")
      .select("id, status");
    if (allSessions) {
      totalSessionsCount = allSessions.length;
      activeSessionsCount = allSessions.filter((s) => s.status === "active").length;
      draftSessionsCount = allSessions.filter((s) => s.status === "draft").length;
      closedSessionsCount = allSessions.filter((s) => s.status === "closed").length;
    }

    // 3. Build paginated & filtered sessions query
    let matchTestIds: string[] = [];
    const isSearchActive = search.length > 0;

    if (isSearchActive) {
      const { data: matchedTests } = await supabase
        .from("exam_tests")
        .select("id")
        .ilike("name", `%${safeFilterTerm(search)}%`);
      matchTestIds = matchedTests?.map((t) => t.id) ?? [];
    }

    let sessionsQuery = supabase
      .from("exam_test_sessions")
      .select("id, test_id, class_id, starts_at, ends_at, status, requires_secret_code, active", { count: "exact" });

    if (isSearchActive) {
      if (matchTestIds.length > 0) {
        sessionsQuery = sessionsQuery.in("test_id", matchTestIds);
      } else {
        // Match nothing if query doesn't find tests
        sessionsQuery = sessionsQuery.eq("id", "00000000-0000-0000-0000-000000000000");
      }
    }

    if (classFilter.length > 0) {
      sessionsQuery = classFilter === "none" ? sessionsQuery.is("class_id", null) : sessionsQuery.eq("class_id", classFilter);
    }

    if (statusFilter.length > 0) {
      sessionsQuery = sessionsQuery.eq("status", statusFilter);
    }

    const { data: sessionsData, count, error: sessionsError } = await withTimeout(
      Promise.resolve(
        sessionsQuery
          .order("created_at", { ascending: false })
          .range(offset, offset + pageSize - 1)
      ),
      12000
    );

    if (sessionsError) {
      loadErrorMsg = String(sessionsError.message ?? "");
    }
    sessionRows = ((sessionsData ?? []) as unknown as SessionRow[]) ?? [];
    totalCount = count ?? 0;

    if (sessionRows.length) {
      const { data: detailRows, error: detailsError } = await supabase.rpc("exam_session_details", {
        p_sessions: sessionRows.map((s) => s.id)
      });
      // Before the 27 Nov 2026 database update the function doesn't exist: fall back to the names we can read.
      if (!detailsError) {
        detailsLoaded = true;
        for (const d of (detailRows ?? []) as SessionDetail[]) details.set(d.session_id, d);
      }
    }

  } catch (e) {
    if (!loadErrorMsg) {
      loadErrorMsg = e instanceof Error ? e.message : String(e);
    }
  }

  const testsById = new Map<string, TestRow>();
  for (const t of testRows) {
    if (t?.id) testsById.set(t.id, t);
  }
  const classesById = new Map<string, ClassRow>();
  for (const c of classRows) {
    if (c?.id) classesById.set(c.id, c);
  }

  const isFiltered = search.length > 0 || classFilter.length > 0 || statusFilter.length > 0;

  async function createSession(formData: FormData) {
    "use server";

    const testId = String(formData.get("test_id") ?? "").trim();
    const classIdRaw = String(formData.get("class_id") ?? "").trim();
    const yearIdRaw = String(formData.get("academic_year_id") ?? "").trim();
    const termIdRaw = String(formData.get("academic_term_id") ?? "").trim();
    const startDate = String(formData.get("start_date") ?? "").trim();
    const endDate = String(formData.get("end_date") ?? "").trim();
    const startsAt = startDate.length ? lagosStartIso(startDate, String(formData.get("start_time") ?? "").trim()) : null;
    const endsAt = endDate.length ? lagosEndIso(endDate, String(formData.get("end_time") ?? "").trim()) : null;
    const status = String(formData.get("status") ?? "active").trim() || "active";
    const requiresSecretCode = String(formData.get("requires_secret_code") ?? "").trim() === "on";
    const secretCode = String(formData.get("secret_code") ?? "").trim();

    if (!testId) failWithToast("/admin/exams/sessions", "Select a test.");
    if (!classIdRaw) failWithToast("/admin/exams/sessions", "Choose the class that sits this exam.");
    // A code that is required but empty locks every learner out (nothing they type can match).
    if (requiresSecretCode && !secretCode) failWithToast("/admin/exams/sessions", "Type the secret code learners will use, or untick 'Require secret code to start'.");
    if (startsAt && endsAt && endsAt <= startsAt) {
      redirect(`/admin/exams/sessions?toast=${encodeURIComponent("The end must be after the start")}&toast_type=error`);
    }

    const supabase = getSupabaseServerClient();
    if (!supabase) failWithToast("/admin/exams/sessions", NO_DB_MESSAGE);

    const { error: insertError } = await supabase.from("exam_test_sessions").insert({
      test_id: testId,
      class_id: classIdRaw,
      academic_year_id: yearIdRaw.length ? yearIdRaw : null,
      academic_term_id: termIdRaw.length ? termIdRaw : null,
      starts_at: startsAt,
      ends_at: endsAt,
      status,
      requires_secret_code: requiresSecretCode,
      secret_code: requiresSecretCode && secretCode.length ? secretCode : null
    });

    if (insertError) {
      redirect(
        `/admin/exams/sessions?toast=${encodeURIComponent(`Could not schedule the session: ${insertError.message}`)}&toast_type=error`
      );
    }

    revalidatePath("/admin/exams/sessions");
    redirect(`/admin/exams/sessions?toast=${encodeURIComponent("Session scheduled")}&toast_type=success`);
  }

  async function filterSessions(formData: FormData) {
    "use server";

    const q = String(formData.get("search") ?? "").trim();
    const classId = String(formData.get("class_id") ?? "").trim();
    const status = String(formData.get("status") ?? "").trim();

    const params = new URLSearchParams();
    if (q.length) params.set("search", q);
    if (classId.length) params.set("class_id", classId);
    if (status.length) params.set("status", status);

    const queryString = params.toString();
    redirect(queryString.length ? `/admin/exams/sessions?${queryString}` : "/admin/exams/sessions");
  }

  const pageSuffix = `${search ? `&search=${encodeURIComponent(search)}` : ""}${classFilter ? `&class_id=${classFilter}` : ""}${statusFilter ? `&status=${statusFilter}` : ""}`;

  return (
    <div className="space-y-6">
      {debug ? <AdminSessionsDebugLogger enabled={debug} loadErrorMsg={loadErrorMsg} sessions={sessionRows} /> : null}
      <UrlToast />

      <PageHeader

        learn={LEARN.sessions}
        back={{ href: "/admin/exams", label: "Back to exams" }}
        eyebrow="Exams"
        title="Sessions"
        description={`${totalSessionsCount} session${totalSessionsCount !== 1 ? "s" : ""} scheduled total · ${activeSessionsCount} active`}
        actions={
          <a href="#new-session" className={buttonClasses({ variant: "primary" })}>
            <Plus className="h-4 w-4" aria-hidden="true" />
            New session
          </a>
        }
      />

      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <StatCard label="Total sessions" value={totalSessionsCount} hint="All scheduled exam instances" icon={CalendarDays} tone="slate" />
        <StatCard label="Active" value={activeSessionsCount} hint="Open to learners now or within their dates" icon={CircleCheck} tone="green" />
        <StatCard label="Draft" value={draftSessionsCount} hint="Not open to learners" icon={PencilLine} tone="gold" />
        <StatCard label="Closed" value={closedSessionsCount} hint="Concluded exam papers" icon={Lock} tone="slate" />
      </div>

      <Card>
        <CardBody>
          <form action={filterSessions} className="flex flex-col gap-3 xl:flex-row xl:items-end">
            <div className="grid flex-1 gap-3 sm:grid-cols-3">
              <Field label="Search" htmlFor="filter-search">
                <div className="relative">
                  <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" aria-hidden="true" />
                  <input
                    id="filter-search"
                    className="gf-input pl-9"
                    name="search"
                    placeholder="Search by test name..."
                    defaultValue={search}
                  />
                </div>
              </Field>
              <Field label="Class" htmlFor="filter-class">
                <select id="filter-class" className="gf-select" name="class_id" defaultValue={classFilter}>
                  <option value="">All classes</option>
                  <option value="none">No class (hidden from learners)</option>
                  {classRows.map((c) => (
                    <option key={c.id} value={c.id}>
                      {c.level} - {c.name}
                    </option>
                  ))}
                </select>
              </Field>
              <Field label="Status" htmlFor="filter-status">
                <select id="filter-status" className="gf-select" name="status" defaultValue={statusFilter}>
                  <option value="">All statuses</option>
                  <option value="draft">Draft</option>
                  <option value="active">Active</option>
                  <option value="closed">Closed</option>
                </select>
              </Field>
            </div>

            <div className="flex shrink-0 gap-2">
              <SubmitButton variant="primary" pendingText="Filtering…">
                Filter
              </SubmitButton>
              {isFiltered ? (
                <a href="/admin/exams/sessions" className={buttonClasses({ variant: "secondary" })}>
                  <X className="h-4 w-4" aria-hidden="true" />
                  Clear
                </a>
              ) : null}
            </div>
          </form>

          {isFiltered ? (
            <div className="mt-3 flex items-center gap-2 text-xs text-slate-500">
              <Info className="h-3.5 w-3.5" aria-hidden="true" />
              Showing {totalCount} result{totalCount !== 1 ? "s" : ""}
              {search ? <span>for &ldquo;<strong>{search}</strong>&rdquo;</span> : null}
            </div>
          ) : null}
        </CardBody>
      </Card>

      <form action={createSession}>
        <FormSection
          id="new-session"
          title="New session"
          description="Schedule an approved test for a class. Learners see it between the start and end dates while it is open."
          footer={
            <SubmitButton variant="primary" pendingText="Creating…">
              Create session
            </SubmitButton>
          }
        >
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Test" htmlFor="new-test" required>
              <select id="new-test" className="gf-select" name="test_id" defaultValue="" required>
                <option value="">Select test</option>
                {testRows.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                    {t.approval_status && t.approval_status !== "approved" ? " (not approved yet)" : ""}
                  </option>
                ))}
              </select>
              <p className="gf-hint">You can set it open now: learners see it as soon as an admin approves the test.</p>
            </Field>
            <Field label="Class" htmlFor="new-class" required>
              <select id="new-class" className="gf-select" name="class_id" defaultValue="" required>
                <option value="" disabled>
                  Choose the class
                </option>
                {classRows.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.level} - {c.name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Academic year (optional)" htmlFor="new-year">
              <select id="new-year" className="gf-select" name="academic_year_id" defaultValue="">
                <option value="">—</option>
                {yearRows.map((y) => (
                  <option key={y.id} value={y.id}>
                    {y.name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Academic term (optional)" htmlFor="new-term">
              <select id="new-term" className="gf-select" name="academic_term_id" defaultValue="">
                <option value="">—</option>
                {termRows.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Start date (optional)" htmlFor="new-start" hint="Learners can see the exam from this day.">
              <input id="new-start" className="gf-input" name="start_date" type="date" />
            </Field>
            <Field label="Start time (optional)" htmlFor="new-start-time" hint="Blank = from the start of the day.">
              <input id="new-start-time" className="gf-input" name="start_time" type="time" />
            </Field>
            <Field
              label="End date (optional)"
              htmlFor="new-end"
              hint={<>The time each learner gets comes from the test&apos;s duration.</>}
            >
              <input id="new-end" className="gf-input" name="end_date" type="date" />
            </Field>
            <Field label="End time (optional)" htmlFor="new-end-time" hint="Blank = until the end of the day.">
              <input id="new-end-time" className="gf-input" name="end_time" type="time" />
            </Field>
            <Field label="Status" htmlFor="new-status">
              <select id="new-status" className="gf-select" name="status" defaultValue="active">
                <option value="active">Open to learners (between the dates)</option>
                <option value="draft">Draft (hidden from learners)</option>
                <option value="closed">closed</option>
              </select>
            </Field>
            <Field label="Secret code (optional)" htmlFor="new-secret">
              <input id="new-secret" className="gf-input" name="secret_code" placeholder="Only if required" />
              <label className="mt-2 flex items-center gap-2 text-sm text-slate-700">
                <input className="gf-checkbox" name="requires_secret_code" type="checkbox" />
                Require secret code to start
              </label>
            </Field>
          </div>
        </FormSection>
      </form>

      {loadErrorMsg ? (
        <Alert tone="warning" title="Sessions temporarily unavailable">
          {loadErrorMsg}
        </Alert>
      ) : null}

      <Card>
        <CardHeader title="Scheduled sessions" description={`${totalCount} session${totalCount !== 1 ? "s" : ""}${isFiltered ? " match your filters" : ""}`} />
        {sessionRows.length ? (
          <div className="gf-table-wrap">
            <table className="gf-table min-w-[820px]">
              <thead>
                <tr>
                  <th>Test</th>
                  <th>Class</th>
                  <th>Dates / who can see it</th>
                  <th>Status</th>
                  <th className="text-right">Actions</th>
                </tr>
              </thead>
              <tbody>
                {sessionRows.map((s) => {
                  const test = testsById.get(s.test_id) ?? null;
                  const d = details.get(s.id) ?? null;
                  const cls = d?.class_name
                    ? { level: d.class_level ?? "", name: d.class_name }
                    : s.class_id
                      ? (classesById.get(s.class_id) ?? null)
                      : null;
                  const testName = d?.test_name ?? test?.name ?? null;
                  const canChange = detailsLoaded ? !!d?.can_change : true;
                  // Required but never set: nothing a learner types can match, so nobody can start.
                  const codeMissing = s.requires_secret_code && !!d && !d.secret_code && (d.code_set === false || (d.code_set === undefined && d.can_change));
                  const windowLabel =
                    s.starts_at || s.ends_at
                      ? `${s.starts_at ? formatLagosWhen(s.starts_at) : "Any time"} → ${s.ends_at ? formatLagosWhen(s.ends_at) : "no end"}`
                      : "No date limit";
                  const visibility = sessionVisibility({
                    ...s,
                    approved:
                      test?.approval_status === undefined || test?.approval_status === null
                        ? (d?.approved ?? null)
                        : test.approval_status === "approved"
                  });
                  return (
                    <tr key={s.id}>
                      <td>
                        <Link href={`/admin/exams/sessions/${s.id}`} className="font-semibold text-slate-900 hover:text-brand-green hover:underline">
                          {testName ?? "Paper you can't open"}
                        </Link>
                        {d?.subject_name ? <div className="text-xs text-slate-500">{d.subject_name}</div> : null}
                      </td>
                      <td>
                        {!s.class_id ? (
                          <Badge tone="red">No class: learners can&apos;t see it</Badge>
                        ) : cls ? (
                          `${cls.level} - ${cls.name}`
                        ) : (
                          "Another class"
                        )}
                      </td>
                      <td>
                        <div className="text-slate-700">{windowLabel}</div>
                        <div
                          className={`mt-1 inline-flex items-center gap-1.5 text-xs font-semibold ${
                            visibility.visible ? "text-brand-green-700" : "text-brand-gold-800"
                          }`}
                        >
                          {visibility.visible ? (
                            <Eye className="h-3.5 w-3.5" aria-hidden="true" />
                          ) : (
                            <EyeOff className="h-3.5 w-3.5" aria-hidden="true" />
                          )}
                          {visibility.reason}
                        </div>
                      </td>
                      <td>
                        <div className="flex flex-wrap items-center gap-1.5">
                          <SessionStatusBadge status={s.status} />
                          {s.requires_secret_code ? (
                            codeMissing ? (
                              <Badge tone="red">
                                <KeyRound className="h-3 w-3" aria-hidden="true" />
                                No code set: learners can&apos;t start
                              </Badge>
                            ) : d?.secret_code ? (
                              <Badge tone="violet">
                                <KeyRound className="h-3 w-3" aria-hidden="true" />
                                Code: <span className="font-mono tracking-wider">{d.secret_code}</span>
                              </Badge>
                            ) : (
                              <span title="Admins, the paper's teacher and this room's conductors can see the code.">
                                <Badge tone="slate">
                                  <KeyRound className="h-3 w-3" aria-hidden="true" />
                                  {detailsLoaded ? "Code: ask the paper's teacher" : "Needs a code"}
                                </Badge>
                              </span>
                            )
                          ) : null}
                        </div>
                      </td>
                      <td>
                        <div className="flex flex-wrap justify-end gap-1">
                          <Link className={buttonClasses({ variant: "ghost", size: "sm" })} href={`/admin/exams/sessions/${s.id}`}>
                            {canChange ? <Pencil className="h-3.5 w-3.5" aria-hidden="true" /> : <Eye className="h-3.5 w-3.5" aria-hidden="true" />}
                            {canChange ? "Edit" : "View"}
                          </Link>
                          <Link className={buttonClasses({ variant: "ghost", size: "sm" })} href={`/admin/exams/sessions/${s.id}/attempts`}>
                            <ClipboardList className="h-3.5 w-3.5" aria-hidden="true" />
                            Exam room
                          </Link>
                          <Link className={buttonClasses({ variant: "ghost", size: "sm" })} href={`/admin/exams/sessions/${s.id}/conductors`}>
                            <Users className="h-3.5 w-3.5" aria-hidden="true" />
                            Conductors
                          </Link>
                        </div>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        ) : (
          <EmptyState
            icon={CalendarDays}
            title="No sessions match query."
            description={isFiltered ? "Try a different search or clear the filters." : "Schedule your first session using the form above."}
          />
        )}

        <Pagination
          basePath="/admin/exams/sessions"
          suffix={pageSuffix}
          page={page}
          pageSize={pageSize}
          totalCount={totalCount}
          hasNext={offset + sessionRows.length < totalCount}
        />
      </Card>
    </div>
  );
}

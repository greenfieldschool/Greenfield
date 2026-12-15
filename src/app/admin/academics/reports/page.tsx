import Link from "next/link";
import { revalidatePath } from "next/cache";
import { Award, CheckCircle2, CircleAlert, EyeOff, FileText, HeartHandshake, MessageSquareText, PenLine, Printer, Send } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { getTeacherAccess } from "@/lib/teacher-access";
import { archivePublishedResults } from "@/lib/published-results";
import { buildClassReport, ordinal } from "@/lib/term-report";
import { displayOf } from "@/lib/result-display";
import { loadSigningStatus } from "@/lib/signatures";
import { formatLagosDateTime } from "@/lib/lagos-dates";
import { feeHolds } from "@/lib/fee-hold";
import UrlToast from "@/components/url-toast";
import ConfirmActionButton from "@/components/confirm-action-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { ButtonLink, buttonClasses } from "@/components/ui/button";
import { cn } from "@/lib/cn";
import { canManageClassReports, ClassTermPicker, loadReportViewPicker, reportClientFor, reportsBack, reportsUrl } from "./_shared";
import { LEARN, learnHref } from "@/lib/learn-guides";

const PATH = "/admin/academics/reports";

function str(v: string | string[] | undefined) {
  return (Array.isArray(v) ? v[0] : v)?.trim() ?? "";
}

function revalidateReports() {
  revalidatePath(PATH);
  revalidatePath("/admin/academics/results");
  revalidatePath("/admin/academics/publications");
  revalidatePath("/admin/academics/published");
  revalidatePath("/portal/academics");
  revalidatePath("/portal");
}

async function publishReports(formData: FormData) {
  "use server";
  const classId = String(formData.get("class_id") ?? "").trim();
  const termId = String(formData.get("term_id") ?? "").trim();
  const params = { class_id: classId, term_id: termId };
  const supabase = getSupabaseServerClient();
  if (!supabase || !classId || !termId) reportsBack(PATH, params, "Choose a class and term first", "error");

  const access = await getTeacherAccess(supabase);
  if (!canManageClassReports(access, classId)) reportsBack(PATH, params, "Only the class teacher or an admin can publish", "error");

  // Compulsory welfare weeks (Welfare → Compulsory weeks) must all be filled: this can't be published "anyway".
  const report = await buildClassReport(supabase, classId, termId);
  if (report?.compulsoryMissing.length) {
    const weeks = report.compulsoryMissing.map((w) => `Week ${w.number}`).join(", ");
    reportsBack(PATH, params, `Fill the compulsory welfare weeks first (${weeks}), or ask an admin to change which weeks are compulsory.`, "error");
  }

  const [{ data: cls }, { data: term }] = await Promise.all([
    supabase.from("classes").select("level").eq("id", classId).maybeSingle(),
    supabase.from("academic_terms").select("academic_year_id").eq("id", termId).maybeSingle()
  ]);
  const {
    data: { user }
  } = await supabase.auth.getUser();

  const { error } = await supabase.from("result_publications").upsert(
    {
      scope: "term_results",
      academic_year_id: (term as { academic_year_id: string } | null)?.academic_year_id ?? null,
      academic_term_id: termId,
      level: (cls as { level: string } | null)?.level ?? null,
      class_id: classId,
      published_at: new Date().toISOString(),
      published_by: user?.id ?? null
    },
    { onConflict: "scope,academic_year_id,academic_term_id,level,class_id" }
  );
  if (error) reportsBack(PATH, params, error.message, "error");
  // Keep a copy for Published results, so this term still shows these pupils after they move up a class.
  const archived = await archivePublishedResults(classId, termId);
  revalidateReports();
  reportsBack(
    PATH,
    params,
    archived.ok
      ? "Report cards published — parents and learners can now see them"
      : "Report cards published — parents and learners can now see them. A copy for Published results couldn't be saved; an admin can save it there.",
    archived.ok ? "success" : "error"
  );
}

// Admin only, with a reason that is kept in the audit log. Unpublishing unlocks the scores for correction.
async function unpublishReports(formData: FormData) {
  "use server";
  const classId = String(formData.get("class_id") ?? "").trim();
  const termId = String(formData.get("term_id") ?? "").trim();
  const reason = String(formData.get("reason") ?? "").trim();
  const params = { class_id: classId, term_id: termId };
  const supabase = getSupabaseServerClient();
  if (!supabase || !classId || !termId) reportsBack(PATH, params, "Choose a class and term first", "error");
  if (reason.length < 5) reportsBack(PATH, params, "Give a reason for unpublishing (it is kept in the audit log)", "error");

  const { error } = await supabase.rpc("unpublish_term_results", { p_class: classId, p_term: termId, p_reason: reason });
  if (error) reportsBack(PATH, params, error.message, "error");
  revalidateReports();
  reportsBack(PATH, params, "Report cards unpublished. Submitted sheets stay locked until an admin unlocks them.");
}

function Check({ ok, label, detail, href, action }: { ok: boolean; label: string; detail: string; href?: string; action?: string }) {
  return (
    <li className="flex items-start gap-3 px-5 py-3 sm:px-6">
      {ok ? (
        <CheckCircle2 className="mt-0.5 h-5 w-5 shrink-0 text-brand-green-600" aria-hidden="true" />
      ) : (
        <CircleAlert className="mt-0.5 h-5 w-5 shrink-0 text-brand-gold-600" aria-hidden="true" />
      )}
      <div className="min-w-0 flex-1">
        <div className="text-sm font-semibold text-slate-900">{label}</div>
        <div className="text-sm text-slate-600">{detail}</div>
      </div>
      {href ? (
        <Link href={href} className="shrink-0 text-sm font-semibold text-brand-green-700 hover:underline">
          {action ?? "Open"}
        </Link>
      ) : null}
    </li>
  );
}

export default async function AdminReportCardsPage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const sp = (await searchParams) ?? {};
  const access = await getTeacherAccess(supabase);
  const picker = await loadReportViewPicker(supabase, access);
  const classId = str(sp.class_id);
  const termId = str(sp.term_id) || (classId ? picker.activeTermId : "");
  // Class teachers and admins prepare and publish; subject teachers and the class's Head Teacher / Principal only view.
  const route = classId ? await reportClientFor(supabase, access, classId) : null;
  const allowed = !classId || Boolean(route?.client);
  const viewOnly = Boolean(route?.viewOnly);

  const report = classId && termId && route?.client ? await buildClassReport(route.client, classId, termId) : null;
  const { data: me } = access.userId
    ? await supabase.from("profiles").select("role").eq("id", access.userId).maybeSingle()
    : { data: null };
  const isAdmin = ["admin", "super_admin"].includes((me as { role?: string } | null)?.role ?? "");
  const n = report?.students.length ?? 0;
  const c = report?.completeness;
  // Parents only see a report card once the fees are paid. Money is admin-only, so only admins see who is held.
  const holds = isAdmin && report ? await feeHolds(supabase, report.students.map((r) => r.student.id), report.term) : null;
  const heldCount = holds ? Array.from(holds.values()).filter((h) => h.status === "held").length : 0;
  const ratingCriteria = report?.welfareCriteria.filter((x) => x.source === "rating").length ?? 0;
  const headTitle = report ? displayOf(report).signatoryTitle : "Head Teacher";
  const signing = report && !viewOnly ? await loadSigningStatus(route!.client!, report) : null;
  const params = { class_id: classId, term_id: termId };

  const missing: string[] = [];
  if (report && c) {
    const incompleteSubjects = report.subjects.filter((s) => !s.columns.length || s.completeCount < n);
    if (incompleteSubjects.length) missing.push(`${incompleteSubjects.length} subject(s) not fully scored`);
    const unsubmitted = report.subjects.filter((s) => !s.submitted).length;
    if (unsubmitted) missing.push(`${unsubmitted} subject(s) not submitted as final`);
    if (ratingCriteria && c.ratingsComplete < n) missing.push(`weekly welfare scores for ${n - c.ratingsComplete} learner(s)`);
    if (!report.daysOpened) missing.push("attendance for the term");
    if (c.classCommentsDone < n) missing.push(`class teacher comments for ${n - c.classCommentsDone} learner(s)`);
  }

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.reportCards}
        eyebrow="Academics"
        title="Report cards"
        description={
          viewOnly
            ? "The termly result sheet for each learner, to read and print. Only the class teacher and admins prepare and publish them."
            : "The termly result sheet for each learner: every subject with its CA and exam scores, welfare, the final score ((academic average + welfare) ÷ 2) with its grade, comments and signatures (positions only where the section shows them). Check everything is complete, sign, then publish."
        }
      />

      <Card>
        <CardHeader title="Choose a class and term" />
        <CardBody>
          <ClassTermPicker action={PATH} classes={picker.classes} terms={picker.terms} classId={classId} termId={termId} viewOnlyIds={picker.viewOnlyIds} />
          {access.isTeacher && !picker.classes.length ? (
            <Alert tone="warning" className="mt-4">
              You can open the report cards of classes you are class teacher of, teach a subject in, or sign for. None are assigned to you yet.
            </Alert>
          ) : null}
        </CardBody>
      </Card>

      {!classId || !termId ? (
        <Card>
          <EmptyState icon={FileText} title="No class open" description="Choose a class and term to see its report cards." />
        </Card>
      ) : !allowed ? (
        <Alert tone="danger">
          {route && "reason" in route && route.reason === "no-service"
            ? "These report cards can't be shown right now (the school's server key isn't set). Please tell an admin."
            : "You can open the report cards of classes you are class teacher of, teach a subject in, or sign for. This isn't one of them."}
        </Alert>
      ) : !report ? (
        <Alert tone="danger">That class or term could not be found.</Alert>
      ) : viewOnly ? (
        <ViewOnlyReports report={report} params={params} />
      ) : (
        <>
          {report.unlistedSubjects?.length ? (
            <Alert tone="warning" title="Some scores aren't on these report cards">
              {report.unlistedSubjects.map((u) => `${u.name} (${u.scores} score${u.scores === 1 ? "" : "s"})`).join(", ")}{" "}
              {report.unlistedSubjects.length === 1 ? "has" : "have"} scores this term but{" "}
              {report.unlistedSubjects.length === 1 ? "isn't" : "aren't"} one of {report.cls.name}&apos;s subjects, so{" "}
              {report.unlistedSubjects.length === 1 ? "it is" : "they are"} left off the report cards. If the class does take{" "}
              {report.unlistedSubjects.length === 1 ? "it" : "them"}, add {report.unlistedSubjects.length === 1 ? "it" : "them"} on{" "}
              {isAdmin ? (
                <Link className="font-semibold underline" href={`/admin/academics/class-subjects?class_id=${report.cls.id}`}>
                  Class subjects
                </Link>
              ) : (
                "Class subjects (ask an admin)"
              )}
              .
            </Alert>
          ) : null}
          <div className="grid gap-6 lg:grid-cols-3">
            <Card className="lg:col-span-2">
              <CardHeader
                title="Checklist"
                description="Everything a report card needs. Subject teachers fill in their result sheets; the class teacher does welfare ratings, attendance and comments."
                action={
                  c?.ready ? (
                    <Badge tone="green" dot>
                      Ready
                    </Badge>
                  ) : (
                    <Badge tone="gold" dot>
                      Incomplete
                    </Badge>
                  )
                }
              />
              <ul className="divide-y divide-slate-100">
                <Check
                  ok={!!report.subjects.length && c!.subjectsComplete === report.subjects.length}
                  label={`Subject scores · ${c!.subjectsComplete} of ${report.subjects.length} subjects complete`}
                  detail={
                    report.subjects.length
                      ? "Every learner needs a score in every column of each subject. See the subject list below."
                      : "No subjects yet. Assign subjects to this class under Class subjects."
                  }
                />
                <Check
                  ok={!!report.subjects.length && c!.subjectsSubmitted === report.subjects.length}
                  label={`Submitted as final · ${c!.subjectsSubmitted} of ${report.subjects.length} subjects`}
                  detail="Each subject teacher submits their sheet as final once the scores match the marked scripts. Submitted sheets are locked."
                />
                <Check
                  ok={!ratingCriteria || c!.ratingsComplete === n}
                  label={
                    report.welfareMode === "weekly"
                      ? `Weekly welfare · ${c!.ratingsComplete} of ${n} learners scored for every week so far`
                      : `Welfare ratings · ${c!.ratingsComplete} of ${n} learners rated`
                  }
                  detail={
                    report.welfareMode === "weekly"
                      ? "The class teacher scores welfare every week out of 100; the term's welfare is the average of the weeks."
                      : `${ratingCriteria} criteria rated 1–5 by the class teacher for the whole term.`
                  }
                  href={reportsUrl("/admin/welfare/scores", params)}
                  action="Score welfare"
                />
                {report.weeks.some((w) => w.compulsory) ? (
                  <Check
                    ok={!report.compulsoryMissing.length}
                    label={
                      report.compulsoryMissing.length
                        ? `Compulsory welfare weeks · still to fill: ${report.compulsoryMissing.map((w) => `Week ${w.number} (${w.pupils} learner${w.pupils === 1 ? "" : "s"})`).join(", ")}`
                        : `Compulsory welfare weeks · all ${report.weeks.filter((w) => w.compulsory).length} filled`
                    }
                    detail="An admin chose these weeks under Welfare → Compulsory weeks. Report cards can't be published until every learner is scored for each of them."
                    href={reportsUrl("/admin/welfare/scores", params)}
                    action="Score welfare"
                  />
                ) : null}
                <Check
                  ok={report.daysOpened > 0}
                  label={`Attendance · taken on ${report.daysOpened} day(s)`}
                  detail="Used for the attendance and punctuality welfare scores and printed on the report card."
                  href="/admin/welfare/attendance"
                  action="Attendance"
                />
                <Check
                  ok={c!.uniformChecks > 0}
                  label={`Uniform checks · ${c!.uniformChecks} recorded`}
                  detail="Optional. If none are recorded, the uniform criterion is left out and welfare is scored on the rest."
                  href="/admin/welfare/uniform"
                  action="Uniform"
                />
                <Check
                  ok={c!.classCommentsDone === n}
                  label={`Comments · Class Teacher ${c!.classCommentsDone}/${n}, ${headTitle} ${c!.headCommentsDone}/${n}`}
                  detail={`The class teacher writes a comment for every learner from their term record; an admin adds the ${headTitle}'s.`}
                  href={reportsUrl(`${PATH}/comments`, params)}
                  action="Write comments"
                />
                {signing?.ready ? (
                  <Check
                    ok={Boolean(signing.classTeacher.signed && signing.head.signed)}
                    label={`Signatures · Class Teacher ${signing.classTeacher.signed ? "signed" : "not yet"}, ${headTitle} ${signing.head.signed ? "signed" : signing.head.name ? "not yet" : "nobody chosen"}`}
                    detail={
                      signing.printSignatures
                        ? "Optional. Signatures given on Sign results print on every report card and certificate. They are removed if results or comments change afterwards."
                        : "Optional. This section prints blank lines to sign by hand (Settings → Results and certificates)."
                    }
                    href={reportsUrl("/admin/academics/signing", { term_id: params.term_id })}
                    action="Sign results"
                  />
                ) : null}
              </ul>
            </Card>

            <Card className={report.publication ? "!border-brand-green-200" : "!border-brand-gold-200"}>
              <CardHeader
                title="Publish"
                action={
                  report.publication ? (
                    <Badge tone="green" dot>
                      Published
                    </Badge>
                  ) : (
                    <Badge tone="gold" dot>
                      Not published
                    </Badge>
                  )
                }
              />
              <CardBody className="space-y-4">
                <p className="text-sm text-slate-700">
                  {report.publication
                    ? `Published ${formatLagosDateTime(report.publication.published_at)}. Parents and learners in ${report.cls.name} can see these report cards.`
                    : "Not published. Parents and learners cannot see these report cards yet."}
                </p>
                <form className="flex flex-wrap gap-2">
                  <input type="hidden" name="class_id" value={classId} />
                  <input type="hidden" name="term_id" value={termId} />
                  {report.publication ? (
                    isAdmin ? (
                      <div className="w-full space-y-2">
                        <label htmlFor="unpublish-reason" className="gf-label">
                          Reason for unpublishing (kept in the audit log)
                        </label>
                        <input id="unpublish-reason" name="reason" className="gf-input" minLength={5} placeholder="e.g. Parent query on Maths CA" />
                        <ConfirmActionButton
                          formAction={unpublishReports}
                          confirmMessage="Hide these report cards from parents and learners so scores can be corrected?"
                          className={buttonClasses({ variant: "secondary" })}
                        >
                          <EyeOff className="h-4 w-4" aria-hidden="true" />
                          Unpublish
                        </ConfirmActionButton>
                      </div>
                    ) : (
                      <p className="text-xs text-slate-500">Published report cards are locked. Only an admin can unpublish them.</p>
                    )
                  ) : report.compulsoryMissing.length ? (
                    // Not "publish anyway": compulsory weeks are a rule an admin set.
                    <div className="space-y-2">
                      <button type="button" disabled className={buttonClasses({ variant: "secondary" })}>
                        <Send className="h-4 w-4" aria-hidden="true" />
                        Publish report cards
                      </button>
                      <p className="text-xs text-slate-600">
                        Fill the compulsory welfare weeks first ({report.compulsoryMissing.map((w) => `Week ${w.number}`).join(", ")}).{" "}
                        <a href={reportsUrl("/admin/welfare/scores", params)} className="font-semibold text-brand-green-700 underline">
                          Open the score sheet
                        </a>
                        {isAdmin ? (
                          <>
                            {" · "}
                            <a href="/admin/welfare/weeks" className="font-semibold text-brand-green-700 underline">
                              Change compulsory weeks
                            </a>
                          </>
                        ) : null}
                      </p>
                    </div>
                  ) : (
                    <ConfirmActionButton
                      formAction={publishReports}
                      confirmMessage={
                        (missing.length
                          ? `These report cards are not complete yet: ${missing.join("; ")}.\n\nPublish anyway?`
                          : `Publish ${report.term.name} report cards for ${report.cls.name}? Parents and learners will be able to see them.`) +
                        "\n\nPublishing locks every score and welfare rating for this class and term."
                      }
                      className={buttonClasses({ variant: missing.length ? "secondary" : "primary" })}
                    >
                      <Send className="h-4 w-4" aria-hidden="true" />
                      {missing.length ? "Publish anyway" : "Publish report cards"}
                    </ConfirmActionButton>
                  )}
                </form>
                {heldCount ? (
                  <p className="rounded-xl bg-brand-gold-50 px-3 py-2 text-sm text-brand-gold-900">
                    {heldCount} learner{heldCount === 1 ? "" : "s"} still owe{heldCount === 1 ? "s" : ""} fees. Their parents will see a &ldquo;pay
                    fees&rdquo; message instead of the report card until it is paid.{" "}
                    <Link href="/admin/finance/debtors" className="font-semibold underline">
                      See debtors
                    </Link>
                    {" · "}
                    <a href={learnHref(LEARN.feeHold)} className="font-semibold underline">
                      How this works
                    </a>
                  </p>
                ) : null}
                <div className="flex flex-wrap gap-2 border-t border-slate-100 pt-4">
                  <ButtonLink href={reportsUrl(`${PATH}/print`, params)} variant="secondary" size="sm">
                    <Printer className="h-4 w-4" aria-hidden="true" />
                    Print all
                  </ButtonLink>
                  <ButtonLink href={reportsUrl(`${PATH}/certificates`, params)} variant="secondary" size="sm">
                    <Award className="h-4 w-4" aria-hidden="true" />
                    Certificates
                  </ButtonLink>
                  <ButtonLink href={reportsUrl("/admin/academics/signing", { term_id: params.term_id })} variant="secondary" size="sm">
                    <PenLine className="h-4 w-4" aria-hidden="true" />
                    Sign results
                  </ButtonLink>
                  <ButtonLink href={reportsUrl(`${PATH}/comments`, params)} variant="secondary" size="sm">
                    <MessageSquareText className="h-4 w-4" aria-hidden="true" />
                    Comments
                  </ButtonLink>
                  <ButtonLink href={reportsUrl("/admin/welfare/scores", params)} variant="secondary" size="sm">
                    <HeartHandshake className="h-4 w-4" aria-hidden="true" />
                    Welfare
                  </ButtonLink>
                </div>
              </CardBody>
            </Card>
          </div>

          <Card>
            <CardHeader title="Subjects" description="How far each subject's result sheet has got. Click a subject to open its sheet." />
            {report.subjects.length ? (
              <div className="gf-table-wrap">
                <table className="gf-table min-w-[640px]">
                  <thead>
                    <tr>
                      <th>Subject</th>
                      <th>Columns</th>
                      <th className="text-right">Complete</th>
                      <th>Status</th>
                      <th className="text-right">Class average</th>
                      <th className="text-right">Highest</th>
                      <th className="text-right">Lowest</th>
                    </tr>
                  </thead>
                  <tbody>
                    {report.subjects.map((s) => (
                      <tr key={s.id}>
                        <td className="font-semibold text-slate-900">
                          <Link
                            className="hover:underline"
                            href={`/admin/academics/results?class_id=${classId}&subject_id=${s.id}&year_id=${report.year?.id ?? ""}&term_id=${termId}`}
                          >
                            {s.name}
                          </Link>
                        </td>
                        <td className="text-xs text-slate-600">
                          {s.columns.length ? s.columns.map((col) => `${col.label} /${col.max}`).join(" · ") : <span className="text-brand-gold-800">Sheet not set up</span>}
                        </td>
                        <td className="text-right">
                          <Badge tone={s.columns.length && s.completeCount === n ? "green" : s.startedCount ? "gold" : "slate"}>
                            {s.completeCount}/{n}
                          </Badge>
                        </td>
                        <td>
                          {s.submitted ? <Badge tone="blue">Final</Badge> : <Badge tone="gold">Draft</Badge>}
                        </td>
                        <td className="text-right tabular-nums">{s.classAverage ?? "—"}</td>
                        <td className="text-right tabular-nums">{s.highest ?? "—"}</td>
                        <td className="text-right tabular-nums">{s.lowest ?? "—"}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ) : (
              <EmptyState icon={FileText} title="No subjects" description="Assign subjects to this class under Academics → Class subjects." />
            )}
          </Card>

          <Card>
            <CardHeader title="Learners" description="Final score = (academic average + welfare) ÷ 2. Welfare is the average of the weekly welfare scores." />
            {n ? (
              <div className="gf-table-wrap">
                <table className="gf-table min-w-[720px]">
                  <thead>
                    <tr>
                      <th>Learner</th>
                      <th className="text-right">Academic</th>
                      <th className="text-right">Welfare</th>
                      <th className="text-right">Final score</th>
                      <th className="text-center">Grade</th>
                      <th className="text-center">Position</th>
                      <th>Status</th>
                      <th className="text-right">Report card</th>
                    </tr>
                  </thead>
                  <tbody>
                    {report.students
                      .slice()
                      .sort((a, b) => (a.position ?? 9999) - (b.position ?? 9999))
                      .map((r) => {
                        const subjectsDone = r.subjects.filter((s) => s.complete).length;
                        const issues = [
                          subjectsDone < r.subjects.length ? `${r.subjects.length - subjectsDone} subject(s)` : null,
                          r.welfare.unrated ? "welfare" : null,
                          r.comments.classTeacher?.trim() ? null : "comment"
                        ].filter(Boolean);
                        return (
                          <tr key={r.student.id}>
                            <td>
                              <div className="font-semibold text-slate-900">
                                {r.student.last_name} {r.student.first_name}
                              </div>
                              {r.student.admission_number ? <div className="text-xs text-slate-500">{r.student.admission_number}</div> : null}
                            </td>
                            <td className="text-right tabular-nums">{r.academicAverage ?? "—"}</td>
                            <td className="text-right tabular-nums">{r.welfare.percent ?? "—"}</td>
                            <td className="text-right font-semibold tabular-nums">{r.termTotal ?? "—"}</td>
                            <td className="text-center">{r.termGrade ?? "—"}</td>
                            <td className="text-center tabular-nums">{r.position ? ordinal(r.position) : "—"}</td>
                            <td>
                              {issues.length ? (
                                <span className={cn("text-xs font-medium text-brand-gold-800")}>Missing: {issues.join(", ")}</span>
                              ) : (
                                <Badge tone="green">Complete</Badge>
                              )}
                              {holds?.get(r.student.id)?.status === "held" ? (
                                <div className="mt-1 text-xs text-slate-500">Held from parents: fees owed</div>
                              ) : null}
                            </td>
                            <td className="text-right">
                              <Link
                                className="text-sm font-semibold text-brand-green-700 hover:underline"
                                href={reportsUrl(`${PATH}/print`, { ...params, student_id: r.student.id })}
                              >
                                View
                              </Link>
                            </td>
                          </tr>
                        );
                      })}
                  </tbody>
                </table>
              </div>
            ) : (
              <EmptyState icon={FileText} title="No learners in this class" />
            )}
          </Card>
        </>
      )}
    </div>
  );
}

// Subject teachers and the class's Head Teacher / Principal: the report cards to read and print, nothing to change.
function ViewOnlyReports({ report, params }: { report: NonNullable<Awaited<ReturnType<typeof buildClassReport>>>; params: { class_id: string; term_id: string } }) {
  const showPositions = displayOf(report).showPositions;
  return (
    <>
      <Alert tone="info" title="View only">
        You can read and print these report cards and certificates because you teach in {report.cls.name} or sign its results. Only the class teacher and
        admins can change comments or welfare, or publish. {report.publication ? "These results are published." : "These results are not published yet, so they can still change."}
      </Alert>
      <div className="flex flex-wrap gap-2">
        <ButtonLink href={reportsUrl(`${PATH}/print`, params)} variant="secondary" size="sm">
          <Printer className="h-4 w-4" aria-hidden="true" />
          View or print all
        </ButtonLink>
        <ButtonLink href={reportsUrl(`${PATH}/certificates`, params)} variant="secondary" size="sm">
          <Award className="h-4 w-4" aria-hidden="true" />
          Certificates
        </ButtonLink>
        <ButtonLink href={reportsUrl("/admin/academics/signing", { term_id: params.term_id })} variant="secondary" size="sm">
          <PenLine className="h-4 w-4" aria-hidden="true" />
          Sign results
        </ButtonLink>
      </div>
      <Card>
        <CardHeader title="Learners" description="Final score = (academic average + welfare) ÷ 2. Welfare is the average of the weekly welfare scores." />
        {report.students.length ? (
          <div className="gf-table-wrap">
            <table className="gf-table min-w-[560px]">
              <thead>
                <tr>
                  <th>Learner</th>
                  <th className="text-right">Academic</th>
                  <th className="text-right">Welfare</th>
                  <th className="text-right">Final score</th>
                  <th className="text-center">Grade</th>
                  {showPositions ? <th className="text-center">Position</th> : null}
                  <th className="text-right">Report card</th>
                </tr>
              </thead>
              <tbody>
                {report.students
                  .slice()
                  .sort((a, b) => a.student.last_name.localeCompare(b.student.last_name) || a.student.first_name.localeCompare(b.student.first_name))
                  .map((r) => (
                    <tr key={r.student.id}>
                      <td>
                        <div className="font-semibold text-slate-900">
                          {r.student.last_name} {r.student.first_name}
                        </div>
                        {r.student.admission_number ? <div className="text-xs text-slate-500">{r.student.admission_number}</div> : null}
                      </td>
                      <td className="text-right tabular-nums">{r.academicAverage ?? "—"}</td>
                      <td className="text-right tabular-nums">{r.welfare.percent ?? "—"}</td>
                      <td className="text-right font-semibold tabular-nums">{r.termTotal ?? "—"}</td>
                      <td className="text-center">{r.termGrade ?? "—"}</td>
                      {showPositions ? <td className="text-center tabular-nums">{r.position ? ordinal(r.position) : "—"}</td> : null}
                      <td className="text-right">
                        <Link className="text-sm font-semibold text-brand-green-700 hover:underline" href={reportsUrl(`${PATH}/print`, { ...params, student_id: r.student.id })}>
                          View
                        </Link>
                      </td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        ) : (
          <EmptyState icon={FileText} title="No learners in this class" />
        )}
      </Card>
    </>
  );
}

import { revalidatePath } from "next/cache";
import { AlertTriangle, MessageSquareText, Save, Wand2 } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { getTeacherAccess } from "@/lib/teacher-access";
import { buildClassReport, ordinal, suggestedComment } from "@/lib/term-report";
import UrlToast from "@/components/url-toast";
import SubmitButton from "@/components/submit-button";
import ConfirmActionButton from "@/components/confirm-action-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { buttonClasses } from "@/components/ui/button";
import { canManageClassReports, ClassTermPicker, loadReportPicker, reportsBack } from "../_shared";
import { LEARN } from "@/lib/learn-guides";
import { displayOf } from "@/lib/result-display";
import { loadCommentEvidence } from "@/lib/comment-evidence";
import { commentWarnings, suggestFromFacts } from "@/lib/comment-checks";
import { loadSigningStatus } from "@/lib/signatures";
import UnsavedChangesGuard from "@/components/unsaved-changes-guard";
import CommentField from "./comment-field";
import TermRecord from "./term-record";

const PATH = "/admin/academics/reports/comments";

function str(v: string | string[] | undefined) {
  return (Array.isArray(v) ? v[0] : v)?.trim() ?? "";
}

type CommentContext = { classId: string; termId: string; yearId: string; params: { class_id: string; term_id: string } };

async function prepare(formData: FormData): Promise<CommentContext & { supabase: NonNullable<ReturnType<typeof getSupabaseServerClient>>; isAdmin: boolean }> {
  const classId = String(formData.get("class_id") ?? "").trim();
  const termId = String(formData.get("term_id") ?? "").trim();
  const params = { class_id: classId, term_id: termId };
  const supabase = getSupabaseServerClient();
  if (!supabase || !classId || !termId) reportsBack(PATH, params, "Choose a class and term first", "error");
  const access = await getTeacherAccess(supabase);
  if (!canManageClassReports(access, classId)) reportsBack(PATH, params, "Only the class teacher or an admin can write comments", "error");
  const { data: profile } = access.userId
    ? await supabase.from("profiles").select("role").eq("id", access.userId).maybeSingle()
    : { data: null };
  const role = (profile as { role?: string } | null)?.role;
  const { data: term } = await supabase.from("academic_terms").select("academic_year_id").eq("id", termId).maybeSingle();
  return {
    supabase,
    classId,
    termId,
    yearId: (term as { academic_year_id: string } | null)?.academic_year_id ?? "",
    params,
    isAdmin: role === "admin" || role === "super_admin"
  };
}

function revalidateComments() {
  revalidatePath(PATH);
  revalidatePath("/admin/academics/reports");
  revalidatePath("/portal/academics");
}

type Prepared = Awaited<ReturnType<typeof prepare>>;

/** Signature lines given for the class and term right now ("class_teacher", "head"). */
async function signedLines(ctx: Prepared) {
  const { data } = await ctx.supabase
    .from("result_signoffs")
    .select("line")
    .eq("class_id", ctx.classId)
    .eq("academic_term_id", ctx.termId)
    .is("ended_at", null);
  return new Set(((data ?? []) as Array<{ line: string }>).map((r) => r.line));
}

/** How many signatures a save ends: a Class Teacher's comment ends both, a head comment only the head's (20261212). */
function signaturesEnded(before: Set<string>, classTeacherChanged: boolean, headChanged: boolean) {
  if (classTeacherChanged) return before.size;
  return headChanged && before.has("head") ? 1 : 0;
}

const signedNote = (n: number) =>
  n ? ` The report cards had been signed, so ${n === 1 ? "that signature was" : "both signatures were"} removed: sign again on Sign results.` : "";

/**
 * Saves the comments that were changed in the form. Class teacher and head comments are saved separately so one
 * never blanks the other. Used by both buttons, so "Suggest for blanks" never loses what was typed.
 */
async function writeChanged(ctx: Prepared, formData: FormData) {
  const { supabase, classId, termId, yearId, params, isAdmin } = ctx;
  const studentIds = String(formData.get("student_ids") ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);
  const {
    data: { user }
  } = await supabase.auth.getUser();
  const base = (studentId: string) => ({
    student_id: studentId,
    academic_term_id: termId,
    academic_year_id: yearId || null,
    class_id: classId,
    updated_by: user?.id ?? null,
    updated_at: new Date().toISOString()
  });

  const teacherRows: Array<ReturnType<typeof base> & { class_teacher_comment: string | null }> = [];
  const headRows: Array<ReturnType<typeof base> & { head_comment: string | null }> = [];
  const blanks: string[] = [];
  for (const id of studentIds) {
    const ct = String(formData.get(`ct:${id}`) ?? "").trim();
    if (formData.has(`ct:${id}`) && !ct) blanks.push(id);
    if (formData.has(`ct:${id}`) && ct !== String(formData.get(`orig_ct:${id}`) ?? "").trim()) {
      teacherRows.push({ ...base(id), class_teacher_comment: ct || null });
    }
    if (isAdmin && formData.has(`head:${id}`)) {
      const head = String(formData.get(`head:${id}`) ?? "").trim();
      if (head !== String(formData.get(`orig_head:${id}`) ?? "").trim()) headRows.push({ ...base(id), head_comment: head || null });
    }
  }

  for (const rows of [teacherRows, headRows]) {
    if (!rows.length) continue;
    const { error } = await supabase.from("report_card_comments").upsert(rows, { onConflict: "student_id,academic_term_id" });
    if (error) reportsBack(PATH, params, error.message, "error");
  }
  return { classTeacher: teacherRows.length, head: headRows.length, blanks };
}

async function saveComments(formData: FormData) {
  "use server";
  const ctx = await prepare(formData);
  const before = await signedLines(ctx);
  const saved = await writeChanged(ctx, formData);
  revalidateComments();
  const changed = saved.classTeacher + saved.head;
  reportsBack(
    PATH,
    ctx.params,
    changed
      ? `Saved ${changed} comment${changed === 1 ? "" : "s"}.${signedNote(signaturesEnded(before, saved.classTeacher > 0, saved.head > 0))}`
      : "Nothing had changed"
  );
}

// Saves anything typed, then writes a starting comment for every learner whose Class Teacher's box is still empty,
// built from their term record (subjects, weekly welfare, attendance, discipline). The teacher reads and edits each.
async function fillSuggestions(formData: FormData) {
  "use server";
  const ctx = await prepare(formData);
  const { supabase, classId, termId, yearId, params } = ctx;
  const before = await signedLines(ctx);
  const saved = await writeChanged(ctx, formData);
  const report = await buildClassReport(supabase, classId, termId);
  if (!report) reportsBack(PATH, params, "That class or term could not be found", "error");
  const evidence = await loadCommentEvidence(supabase, report);
  const {
    data: { user }
  } = await supabase.auth.getUser();
  const blank = new Set(saved.blanks);
  const rows = report.students
    .filter((r) => blank.has(r.student.id) && !r.comments.classTeacher?.trim() && r.termTotal !== null)
    .map((r) => ({
      student_id: r.student.id,
      academic_term_id: termId,
      academic_year_id: yearId || null,
      class_id: classId,
      class_teacher_comment: (() => {
        const facts = evidence.get(r.student.id)?.facts;
        return (facts ? suggestFromFacts(facts) : "") || suggestedComment(r.student.first_name, r.termTotal);
      })(),
      updated_by: user?.id ?? null,
      updated_at: new Date().toISOString()
    }));
  if (rows.length) {
    const { error } = await supabase.from("report_card_comments").upsert(rows, { onConflict: "student_id,academic_term_id" });
    if (error) reportsBack(PATH, params, error.message, "error");
  }
  revalidateComments();
  const typed = saved.classTeacher + saved.head;
  const ended = signedNote(signaturesEnded(before, saved.classTeacher > 0 || rows.length > 0, saved.head > 0));
  if (!rows.length) {
    reportsBack(
      PATH,
      params,
      typed ? `Saved ${typed} comment${typed === 1 ? "" : "s"}. Every learner with scores already has a comment.${ended}` : "Every learner with scores already has a comment",
      typed ? "success" : "error"
    );
  }
  reportsBack(
    PATH,
    params,
    `${typed ? `Saved ${typed} comment${typed === 1 ? "" : "s"} you typed, and added` : "Added"} suggested comments for ${rows.length} learner${rows.length === 1 ? "" : "s"}. Read through and personalise them.${ended}`
  );
}

export default async function ReportCommentsPage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const sp = (await searchParams) ?? {};
  const access = await getTeacherAccess(supabase);
  const picker = await loadReportPicker(supabase, access);
  const classId = str(sp.class_id);
  const termId = str(sp.term_id) || (classId ? picker.activeTermId : "");
  const allowed = classId ? canManageClassReports(access, classId) : true;
  const { data: profile } = access.userId
    ? await supabase.from("profiles").select("role").eq("id", access.userId).maybeSingle()
    : { data: null };
  const role = (profile as { role?: string } | null)?.role ?? "";
  const isAdmin = role === "admin" || role === "super_admin";

  const report = classId && termId && allowed ? await buildClassReport(supabase, classId, termId) : null;
  const evidence = report ? await loadCommentEvidence(supabase, report) : new Map();
  const headTitle = report ? displayOf(report).signatoryTitle : "Head Teacher";
  const signing = report ? await loadSigningStatus(supabase, report) : null;
  const signedBy = signing
    ? [
        signing.classTeacher.signed ? `${signing.classTeacher.signed.name} (Class Teacher)` : null,
        signing.head.signed ? `${signing.head.signed.name} (${headTitle})` : null
      ].filter(Boolean)
    : [];

  // Saved comments that are word for word the same as other learners' (pasted across the class).
  const key = (t: string | null) => (t ?? "").toLowerCase().replace(/\s+/g, " ").trim();
  const countBy = (texts: Array<string | null>) => {
    const m = new Map<string, number>();
    for (const t of texts) if (key(t)) m.set(key(t), (m.get(key(t)) ?? 0) + 1);
    return m;
  };
  const ctCounts = countBy(report?.students.map((r) => r.comments.classTeacher) ?? []);
  const headCounts = countBy(report?.students.map((r) => r.comments.head) ?? []);
  const sameAs = (m: Map<string, number>, t: string | null) => (key(t) ? (m.get(key(t)) ?? 1) - 1 : 0);
  const toCheck = report
    ? report.students.filter((r) => {
        const f = evidence.get(r.student.id)?.facts;
        if (!f) return false;
        return (
          commentWarnings(r.comments.classTeacher ?? "", f, sameAs(ctCounts, r.comments.classTeacher)).length > 0 ||
          commentWarnings(r.comments.head ?? "", f, sameAs(headCounts, r.comments.head), "head").length > 0
        );
      }).length
    : 0;
  const blanks = report ? report.students.filter((r) => !r.comments.classTeacher?.trim()).length : 0;

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.reportCards}
        eyebrow="Report cards"
        title="Comments"
        description="The class teacher writes a comment for every learner; an admin adds the Head Teacher's or Principal's. Each learner's term record sits beside the boxes so the comment matches the term. Only comments you change are saved."
        back={{ href: `/admin/academics/reports?class_id=${classId}&term_id=${termId}`, label: "Report cards" }}
      />

      <Card>
        <div className="px-5 py-5 sm:px-6">
          <ClassTermPicker action={PATH} classes={picker.classes} terms={picker.terms} classId={classId} termId={termId} />
        </div>
      </Card>

      {!classId || !termId ? (
        <Card>
          <EmptyState icon={MessageSquareText} title="No class open" description="Choose a class and term to write comments." />
        </Card>
      ) : !allowed ? (
        <Alert tone="danger">Only the class teacher of this class or an admin can write its comments.</Alert>
      ) : !report ? (
        <Alert tone="danger">That class or term could not be found.</Alert>
      ) : (
        <>
        {signedBy.length ? (
          <Alert tone="warning" title="These report cards are signed">
            Signed by {signedBy.join(" and ")}. Changing a Class Teacher&apos;s comment removes both signatures; changing the {headTitle}&apos;s comment
            removes only theirs. They then sign again on{" "}
            <a href={`/admin/academics/signing?term_id=${termId}`} className="font-semibold underline">
              Sign results
            </a>
            .
          </Alert>
        ) : null}
        <form id="comments-form" action={saveComments}>
          <input type="hidden" name="class_id" value={classId} />
          <input type="hidden" name="term_id" value={termId} />
          <input type="hidden" name="student_ids" value={report.students.map((r) => r.student.id).join(",")} />
          <Card>
            <CardHeader
              title={`${report.cls.name} · ${report.term.name}`}
              description={`Class Teacher's comments ${report.completeness.classCommentsDone}/${report.students.length} · ${headTitle}'s ${report.completeness.headCommentsDone}/${report.students.length}`}
              action={
                <ConfirmActionButton
                  formAction={fillSuggestions}
                  confirmMessage={`Write a suggested comment for every learner who has no Class Teacher's comment yet? Each is built from the learner's subjects, weekly welfare, attendance and discipline this term. Anything you have typed is saved too. Read and edit them afterwards.${
                    signedBy.length ? "\n\nThese report cards are signed: adding comments removes the signatures, and they must be signed again." : ""
                  }`}
                  className={buttonClasses({ variant: "secondary", size: "sm" })}
                >
                  <Wand2 className="h-4 w-4" aria-hidden="true" />
                  Suggest for blanks
                </ConfirmActionButton>
              }
            />
            {report.students.length && (toCheck || blanks) ? (
              <div className="flex items-start gap-2 border-b border-slate-100 bg-brand-gold-50/60 px-5 py-3 text-sm text-brand-gold-900 sm:px-6">
                <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
                <span>
                  {[
                    blanks ? `${blanks} learner${blanks === 1 ? " has" : "s have"} no class teacher comment yet` : null,
                    toCheck ? `${toCheck} comment${toCheck === 1 ? "" : "s"} may not match the term record (see the notes under each box)` : null
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                  . These are only checks: you can still save and sign.
                </span>
              </div>
            ) : null}
            {report.students.length ? (
              <ul className="divide-y divide-slate-100">
                {report.students.map((r) => {
                  const id = r.student.id;
                  const ev = evidence.get(id);
                  return (
                    <li key={id} className="grid gap-4 px-5 py-4 sm:px-6 lg:grid-cols-[17rem_1fr]">
                      <div>
                        <div className="font-semibold text-slate-900">
                          {r.student.last_name} {r.student.first_name}
                        </div>
                        <div className="mb-2 text-xs text-slate-500">
                          Final score {r.termTotal ?? "—"}
                          {r.termGrade ? ` · ${r.termGrade}` : ""}
                          {r.position ? ` · ${ordinal(r.position)}` : ""} · Academic {r.academicAverage ?? "—"} · Welfare {r.welfare.percent ?? "—"}
                        </div>
                        {ev ? (
                          <details open>
                            <summary className="cursor-pointer text-xs font-semibold text-brand-green-700 lg:hidden">Term record</summary>
                            <div className="mt-2 rounded-lg bg-slate-50 px-3 py-2.5">
                              <TermRecord e={ev} />
                            </div>
                          </details>
                        ) : null}
                      </div>
                      <div className="grid content-start gap-4 2xl:grid-cols-2">
                      <div>
                        <input type="hidden" name={`orig_ct:${id}`} value={r.comments.classTeacher ?? ""} />
                        {ev ? (
                          <CommentField
                            name={`ct:${id}`}
                            label="Class Teacher's comment"
                            learner={`${r.student.first_name} ${r.student.last_name}`}
                            defaultValue={r.comments.classTeacher ?? ""}
                            facts={ev.facts}
                            suggestion={suggestFromFacts(ev.facts) || undefined}
                            sameAsOthers={sameAs(ctCounts, r.comments.classTeacher)}
                            line="class_teacher"
                          />
                        ) : null}
                      </div>
                      <div>
                        <input type="hidden" name={`orig_head:${id}`} value={r.comments.head ?? ""} />
                        {ev ? (
                          <CommentField
                            name={`head:${id}`}
                            label={`${headTitle}'s comment${isAdmin ? "" : " (admin only)"}`}
                            learner={`${r.student.first_name} ${r.student.last_name}`}
                            defaultValue={r.comments.head ?? ""}
                            facts={ev.facts}
                            sameAsOthers={sameAs(headCounts, r.comments.head)}
                            line="head"
                            disabled={!isAdmin}
                          />
                        ) : null}
                      </div>
                      </div>
                    </li>
                  );
                })}
              </ul>
            ) : (
              <EmptyState icon={MessageSquareText} title="No learners in this class" />
            )}
            {report.students.length ? (
              <div className="sticky bottom-0 flex items-center justify-end gap-3 rounded-b-2xl border-t border-slate-200 bg-white/95 px-5 py-3 backdrop-blur sm:px-6">
                <UnsavedChangesGuard formId="comments-form" message="Unsaved changes" />
                <SubmitButton pendingText="Saving…" className={buttonClasses({ variant: "primary" })}>
                  <span className="inline-flex items-center gap-2">
                    <Save className="h-4 w-4" aria-hidden="true" />
                    Save comments
                  </span>
                </SubmitButton>
              </div>
            ) : null}
          </Card>
        </form>
        </>
      )}
    </div>
  );
}

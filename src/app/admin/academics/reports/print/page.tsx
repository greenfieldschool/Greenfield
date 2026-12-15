import Link from "next/link";
import { ChevronLeft } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { getTeacherAccess } from "@/lib/teacher-access";
import { buildClassReport } from "@/lib/term-report";
import ReportCard from "@/components/report-card";
import { displayOf } from "@/lib/result-display";
import {
  loadResultSignatures,
  previewLineOf,
  previewMessage,
  withPreviewSignature,
  type SignaturePreview,
} from "@/lib/signatures";
import PrintButton from "@/components/print-button";
import { Alert } from "@/components/ui/alert";
import { reportClientFor, reportsUrl } from "../_shared";
import { LEARN, learnHref } from "@/lib/learn-guides";

function str(v: string | string[] | undefined) {
  return (Array.isArray(v) ? v[0] : v)?.trim() ?? "";
}

// Printable report cards: one pupil (student_id) or the whole class, one A4 page each.
export default async function PrintReportCardsPage({
  searchParams,
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const sp = (await searchParams) ?? {};
  const classId = str(sp.class_id);
  const termId = str(sp.term_id);
  const studentId = str(sp.student_id);
  const positionsParam = str(sp.positions);

  const access = await getTeacherAccess(supabase);
  if (!classId || !termId)
    return (
      <Alert tone="warning">
        Choose a class and term on the Report cards page first.
      </Alert>
    );
  // Class teachers and admins, or (view only) the class's subject teachers and Head Teacher / Principal.
  const route = await reportClientFor(supabase, access, classId);
  if (!route.client) {
    return (
      <Alert tone="danger">
        {"reason" in route && route.reason === "no-service"
          ? "These report cards can't be shown right now (the school's server key isn't set). Please tell an admin."
          : "You can open the report cards of classes you are class teacher of, teach a subject in, or sign for. This isn't one of them."}
      </Alert>
    );
  }

  const report = await buildClassReport(route.client, classId, termId);
  if (!report)
    return <Alert tone="danger">That class or term could not be found.</Alert>;
  // Positions follow the section's setting (Settings → Results and certificates); staff can show or hide them here.
  const showPositions =
    positionsParam === "1"
      ? true
      : positionsParam === "0"
        ? false
        : displayOf(report).showPositions;
  let signatures = await loadResultSignatures(route.client, report);
  // "Preview with my signature" from Sign results: the person's own saved signature, unsigned and marked as a preview.
  const previewLine = previewLineOf(str(sp.preview));
  let preview: SignaturePreview | null = null;
  if (previewLine && displayOf(report).printSignatures)
    ({ sigs: signatures, preview } = await withPreviewSignature(
      supabase,
      report,
      signatures,
      previewLine,
    ));
  const previewing = preview?.state === "showing";
  const students = studentId
    ? report.students.filter((r) => r.student.id === studentId)
    : report.students;
  const base = {
    class_id: classId,
    term_id: termId,
    student_id: studentId || undefined,
    preview: previewLine ?? undefined,
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between print:hidden">
        <Link
          href={reportsUrl("/admin/academics/reports", {
            class_id: classId,
            term_id: termId,
          })}
          className="inline-flex items-center gap-1 text-sm font-medium text-slate-500 hover:text-brand-green"
        >
          <ChevronLeft className="h-4 w-4" aria-hidden="true" />
          Report cards
        </Link>
        <div className="flex flex-wrap items-center gap-3">
          <Link
            href={reportsUrl("/admin/academics/reports/print", {
              ...base,
              positions: showPositions ? "0" : "1",
            })}
            className="text-sm font-semibold text-brand-green-700 hover:underline"
          >
            {showPositions ? "Hide positions" : "Show positions"}
          </Link>
          {previewing ? null : (
            <PrintButton
              label={
                students.length > 1
                  ? `Print ${students.length} report cards`
                  : "Print report card"
              }
            />
          )}
        </div>
      </div>
      {preview ? (
        <Alert
          tone={previewMessage(preview, signatures.headTitle).tone}
          title={previewing ? "Preview, not signed" : undefined}
          className="print:hidden"
        >
          {previewMessage(preview, signatures.headTitle).text}{" "}
          <Link
            href={`/admin/academics/signing?term_id=${termId}#class-${classId}`}
            className="font-semibold underline"
          >
            Back to Sign results
          </Link>{" "}
          ·{" "}
          <Link
            href={learnHref(LEARN.signing)}
            className="font-semibold underline"
          >
            How signing works
          </Link>
        </Alert>
      ) : null}
      {!report.publication ? (
        <Alert tone="warning" className="print:hidden">
          These report cards are not published yet, so parents can&apos;t see
          them online.
        </Alert>
      ) : null}
      {students.length ? (
        <div className="space-y-6 print:space-y-0">
          {students.map((r) => (
            <ReportCard
              key={r.student.id}
              report={report}
              student={r}
              showPositions={showPositions}
              signatures={signatures}
              preview={previewing}
            />
          ))}
        </div>
      ) : (
        <Alert tone="info">No learners to show.</Alert>
      )}
    </div>
  );
}

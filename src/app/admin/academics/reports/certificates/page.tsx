import Link from "next/link";
import { Award as AwardIcon } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { getTeacherAccess } from "@/lib/teacher-access";
import { buildClassReport } from "@/lib/term-report";
import {
  awardKindsFor,
  awardsFor,
  type AwardKind,
  type AwardTier,
} from "@/lib/certificates";
import { displayOf, sectionLabel } from "@/lib/result-display";
import { toLagosDateInput } from "@/lib/lagos-dates";
import {
  loadSigningStatus,
  previewLineOf,
  previewMessage,
  withPreviewSignature,
  type Signature,
  type SignaturePreview,
} from "@/lib/signatures";
import Certificate from "@/components/certificate";
import PrintButton from "@/components/print-button";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { EmptyState } from "@/components/ui/empty-state";
import { LinkTabs } from "@/components/ui/tabs";
import { cn } from "@/lib/cn";
import { reportClientFor, reportsUrl } from "../_shared";
import { LEARN, learnHref } from "@/lib/learn-guides";

const PATH = "/admin/academics/reports/certificates";

function str(v: string | string[] | undefined) {
  return (Array.isArray(v) ? v[0] : v)?.trim() ?? "";
}

const TIER_CHIP: Record<AwardTier, string> = {
  gold: "border-brand-gold-300 bg-brand-gold-50 text-brand-gold-900",
  silver: "border-slate-300 bg-slate-100 text-slate-700",
  bronze: "border-orange-200 bg-orange-50 text-orange-900",
};

// Certificates of achievement for a class and term: class positions, best in each subject and welfare awards,
// worked out from the report cards. A list of who gets what, then the certificates, one per A4 landscape page.
export default async function CertificatesPage({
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
  const kindParam = str(sp.kind);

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
          ? "These certificates can't be shown right now (the school's server key isn't set). Please tell an admin."
          : "You can open the certificates of classes you are class teacher of, teach a subject in, or sign for. This isn't one of them."}
      </Alert>
    );
  }

  const report = await buildClassReport(route.client, classId, termId);
  if (!report)
    return <Alert tone="danger">That class or term could not be found.</Alert>;

  const display = displayOf(report);
  const kinds = awardKindsFor(report);
  const kind = kinds.some((k) => k.key === kindParam)
    ? (kindParam as AwardKind)
    : null;
  const status = await loadSigningStatus(route.client, report);
  let sigs = {
    classTeacher: status.printSignatures ? status.classTeacher.signed : null,
    head: status.printSignatures ? status.head.signed : null,
    headTitle: status.headTitle,
  };
  // "Preview with my signature" from Sign results: the person's own saved signature, unsigned and marked as a preview.
  const previewLine = previewLineOf(str(sp.preview));
  let preview: SignaturePreview | null = null;
  if (previewLine && status.printSignatures)
    ({ sigs, preview } = await withPreviewSignature(
      supabase,
      report,
      sigs,
      previewLine,
    ));
  const previewing = preview?.state === "showing";
  const places =
    display.topPlaces === 1
      ? "the overall best in class"
      : display.topPlaces === 2
        ? "the overall best and second best in class"
        : "the overall best, second and third best in class";
  const given = [
    display.awardTopPlaces ? `${places} on the final score` : null,
    display.awardBestInSubject ? "the best score in each subject" : null,
    display.awardWelfare ? "Gold, Silver or Bronze for welfare" : null,
  ].filter(Boolean) as string[];
  const all = report.students.map((r) => ({ r, awards: awardsFor(report, r) }));
  const pupils = studentId
    ? all.filter((x) => x.r.student.id === studentId)
    : all;
  const count = (k: AwardKind | null) =>
    pupils.reduce(
      (n, x) => n + x.awards.filter((a) => !k || a.kind === k).length,
      0,
    );
  const shown = pupils
    .map((x) => ({
      ...x,
      awards: x.awards.filter((a) => !kind || a.kind === kind),
    }))
    .filter((x) => x.awards.length)
    .sort(
      (a, b) =>
        (a.r.position ?? 9999) - (b.r.position ?? 9999) ||
        a.r.student.last_name.localeCompare(b.r.student.last_name),
    );
  const total = shown.reduce((n, x) => n + x.awards.length, 0);
  const issuedOn = toLagosDateInput(
    report.publication?.published_at ?? new Date().toISOString(),
  );
  const base = {
    class_id: classId,
    term_id: termId,
    student_id: studentId || undefined,
    preview: previewLine ?? undefined,
  };
  const one = studentId ? pupils[0]?.r.student : null;

  return (
    <div className="space-y-6">
      <div className="space-y-6 print:hidden">
        <PageHeader
          learn={LEARN.certificates}
          back={{
            href: reportsUrl("/admin/academics/reports", {
              class_id: classId,
              term_id: termId,
            }),
            label: "Report cards",
          }}
          eyebrow={`${report.cls.name} · ${[report.year?.name, report.term.name].filter(Boolean).join(" · ")}`}
          title={
            one
              ? `Certificates for ${one.first_name} ${one.last_name}`
              : "Certificates"
          }
          description={
            given.length
              ? `Awarded automatically from the report cards (${sectionLabel(display.section)}): ${given.join(", ")}. Each prints on its own A4 landscape page.`
              : `${sectionLabel(display.section)} gives no certificates at the moment. An admin can change this in Settings.`
          }
          actions={
            total && !previewing ? (
              <PrintButton
                label={
                  total > 1
                    ? `Print ${total} certificates`
                    : "Print certificate"
                }
              />
            ) : null
          }
        />

        {preview ? (
          <Alert
            tone={previewMessage(preview, status.headTitle).tone}
            title={previewing ? "Preview, not signed" : undefined}
          >
            {previewMessage(preview, status.headTitle).text}{" "}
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
          <Alert tone="warning" title="Results not published yet">
            {report.completeness.ready
              ? "Everything is in, but scores can still change until the report cards are published. Print after publishing to be safe."
              : "Some scores, welfare ratings or comments are still missing, so positions and awards may change. Print after the report cards are published."}
          </Alert>
        ) : null}

        {status.ready ? (
          <SigningCard status={status} classId={classId} termId={termId} />
        ) : null}

        <LinkTabs
          active={kind ?? "all"}
          tabs={[
            {
              key: "all",
              label: "All",
              href: reportsUrl(PATH, base),
              count: count(null),
            },
            ...kinds.map((k) => ({
              key: k.key,
              label: k.label,
              href: reportsUrl(PATH, { ...base, kind: k.key }),
              count: count(k.key),
            })),
          ]}
        />

        {shown.length ? (
          <Card>
            <CardHeader
              title="Who gets a certificate"
              description={`${total} certificate${total === 1 ? "" : "s"} for ${shown.length} learner${shown.length === 1 ? "" : "s"}. Check the list, then print.`}
            />
            <ul className="divide-y divide-slate-100">
              {shown.map(({ r, awards }) => (
                <li
                  key={r.student.id}
                  className="flex flex-col gap-2 px-5 py-3 sm:flex-row sm:items-center sm:justify-between"
                >
                  <div className="min-w-0">
                    <div className="font-semibold text-slate-900">
                      {r.student.last_name} {r.student.first_name}
                    </div>
                    <div className="text-xs text-slate-500">
                      Final score {r.termTotal ?? "—"} · Welfare{" "}
                      {r.welfare.percent ?? "—"}
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-1.5 sm:justify-end">
                    {awards.map((a) => (
                      <span
                        key={a.key}
                        className={cn(
                          "inline-flex items-center rounded-full border px-2.5 py-0.5 text-xs font-semibold",
                          TIER_CHIP[a.tier],
                        )}
                      >
                        {a.title}
                      </span>
                    ))}
                  </div>
                </li>
              ))}
            </ul>
          </Card>
        ) : (
          <Card>
            <EmptyState
              icon={AwardIcon}
              title="No certificates to print"
              description={
                kind === "welfare" || !kind
                  ? "Certificates come from the report cards. Overall best and best-in-subject need scores for at least two learners; welfare awards need a welfare score of at least the Bronze mark."
                  : "Certificates come from the report cards. Overall best and best-in-subject need scores for at least two learners."
              }
              action={
                <Link
                  href={reportsUrl("/admin/academics/reports", {
                    class_id: classId,
                    term_id: termId,
                  })}
                  className="gf-link text-sm font-semibold"
                >
                  Check the report cards
                </Link>
              }
            />
          </Card>
        )}
      </div>

      {shown.length ? (
        <div className="space-y-6 print:space-y-0">
          {shown.flatMap(({ r, awards }) =>
            awards.map((a) => (
              <Certificate
                key={`${r.student.id}:${a.key}`}
                report={report}
                student={r}
                award={a}
                issuedOn={issuedOn}
                signatures={sigs}
                preview={previewing}
              />
            )),
          )}
        </div>
      ) : null}
    </div>
  );
}

function SignLine({
  label,
  sig,
  who,
  none,
}: {
  label: string;
  sig: Signature | null;
  who: string;
  none: string;
}) {
  return (
    <li className="flex items-start gap-2 text-sm">
      <span
        className={cn(
          "mt-1 h-2 w-2 shrink-0 rounded-full",
          sig ? "bg-brand-green-500" : "bg-brand-gold-500",
        )}
        aria-hidden="true"
      />
      <span>
        <span className="font-semibold text-slate-900">{label}: </span>
        {sig ? `signed by ${sig.name}` : who ? `${who}, not signed yet` : none}
      </span>
    </li>
  );
}

function SigningCard({
  status,
  classId,
  termId,
}: {
  status: Awaited<ReturnType<typeof loadSigningStatus>>;
  classId: string;
  termId: string;
}) {
  return (
    <Card>
      <CardHeader
        title="Signatures"
        description={
          status.printSignatures
            ? "Signatures given on Sign results print on these certificates and the report cards. A line nobody has signed stays blank to sign by hand."
            : "This section prints blank lines to sign by hand (Settings → Results and certificates)."
        }
        action={
          <Link
            href={`/admin/academics/signing?term_id=${termId}#class-${classId}`}
            className="gf-link text-sm font-semibold"
          >
            Sign results
          </Link>
        }
      />
      <ul className="grid gap-2 px-5 py-4 sm:grid-cols-2">
        <SignLine
          label="Class Teacher"
          sig={status.classTeacher.signed}
          who={status.classTeacher.names.join(", ")}
          none="no class teacher assigned"
        />
        <SignLine
          label={status.headTitle}
          sig={status.head.signed}
          who={status.head.name ?? ""}
          none="nobody chosen yet (an admin chooses in Settings)"
        />
      </ul>
    </Card>
  );
}

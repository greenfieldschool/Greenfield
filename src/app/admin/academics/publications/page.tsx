import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { buildClassReport } from "@/lib/term-report";
import { archivePublishedResults } from "@/lib/published-results";
import UrlToast from "@/components/url-toast";
import { firstOrNull } from "@/lib/relations";
import { EyeOff, FileSpreadsheet, Megaphone, Send } from "lucide-react";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardHeader } from "@/components/ui/card";
import { FormSection, Field } from "@/components/ui/form-section";
import { Badge } from "@/components/ui/badge";
import { EmptyState } from "@/components/ui/empty-state";
import { ButtonLink } from "@/components/ui/button";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDate } from "@/lib/lagos-dates";
import ConfirmSubmitButton from "@/components/confirm-submit-button";
import { buttonClasses } from "@/components/ui/button";
import { getTeacherAccess } from "@/lib/teacher-access";
import { loadReportPicker } from "../reports/_shared";

type PublicationRow = {
  id: string;
  scope: string;
  academic_year_id: string | null;
  academic_term_id: string | null;
  level: string | null;
  class_id: string | null;
  published_at: string;
  notes: string | null;
  academic_years: Array<{ id: string; name: string }>;
  academic_terms: Array<{ id: string; name: string }>;
  classes: Array<{ id: string; level: string; name: string }>;
};

function pubBack(message: string, type: "success" | "error" = "success"): never {
  redirect(`/admin/academics/publications?toast=${encodeURIComponent(message)}&toast_type=${type}`);
}

export default async function AdminAcademicsPublicationsPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  // The same class and term choices as Report cards: a class teacher sees only their own classes, and each term is
  // shown with its school year, so a term can't be published under the wrong year.
  const access = await getTeacherAccess(supabase);
  const [picker, { data: pubs }] = await Promise.all([
    loadReportPicker(supabase, access),
    supabase
      .from("result_publications")
      .select(
        "id, scope, academic_year_id, academic_term_id, level, class_id, published_at, notes, academic_years(id, name), academic_terms(id, name), classes(id, level, name)"
      )
      .order("published_at", { ascending: false })
      .limit(200)
  ]);

  const publicationRows = (pubs ?? []) as unknown as PublicationRow[];

  async function publish(formData: FormData) {
    "use server";

    const scope = "term_results";
    const academicTermId = String(formData.get("academic_term_id") ?? "").trim();
    const classId = String(formData.get("class_id") ?? "").trim();
    const notes = String(formData.get("notes") ?? "").trim();

    if (!academicTermId || !classId) pubBack("Choose a class and term", "error");

    const supabase = getSupabaseServerClient();
    if (!supabase) pubBack("Database is not configured", "error");

    // The year always comes from the term.
    const { data: termRow } = await supabase.from("academic_terms").select("academic_year_id").eq("id", academicTermId).maybeSingle();
    const academicYearId = (termRow as { academic_year_id: string } | null)?.academic_year_id ?? null;
    if (!academicYearId) pubBack("That term could not be found", "error");

    const {
      data: { user }
    } = await supabase.auth.getUser();

    // Looked up here rather than via classRows: inline server actions cannot capture array methods.
    const { data: cls } = await supabase.from("classes").select("level").eq("id", classId).maybeSingle();

    // Report cards need every compulsory welfare week filled (Welfare → Compulsory weeks), as on the Report cards page.
    if (scope === "term_results") {
      const report = await buildClassReport(supabase, classId, academicTermId);
      if (report?.compulsoryMissing.length) {
        pubBack(
          `Fill the compulsory welfare weeks first (${report.compulsoryMissing.map((w) => `Week ${w.number}`).join(", ")}), or change which weeks are compulsory.`,
          "error"
        );
      }
    }

    const { error } = await supabase
      .from("result_publications")
      .upsert(
        {
          scope,
          academic_year_id: academicYearId,
          academic_term_id: academicTermId,
          level: cls?.level ?? null,
          class_id: classId,
          published_at: new Date().toISOString(),
          published_by: user?.id ?? null,
          notes: notes.length ? notes : null
        },
        { onConflict: "scope,academic_year_id,academic_term_id,level,class_id" }
      );

    revalidatePath("/admin/academics/publications");
    revalidatePath("/portal/academics");
    if (error) pubBack(error.message, "error");
    // Keep a copy for Published results, so this term still shows these pupils after they move up a class.
    const archived = scope === "term_results" ? await archivePublishedResults(classId, academicTermId) : { ok: true as const };
    revalidatePath("/admin/academics/published");
    if (!archived.ok) pubBack("Results published. A copy for Published results couldn't be saved; an admin can save it there.", "error");
    pubBack("Results published");
  }

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.reportCards}
        eyebrow="Academics"
        title="Result publications"
        description="Publish a class's report cards for a term so parents and learners can see them on the portal."
        actions={
          <ButtonLink href="/admin/academics/results" variant="secondary">
            <FileSpreadsheet className="h-4 w-4" aria-hidden="true" />
            Result sheet
          </ButtonLink>
        }
      />

      <form action={publish}>
        <FormSection
          title="Publish results"
          description="Parents and learners in the chosen class will see that term's report cards on the portal, and every score and welfare rating for the class and term is locked."
          footer={
            <div className="flex flex-wrap items-center justify-end gap-3">
              <span className="text-xs text-slate-500">Check the class on Report cards first: it lists anything still missing.</span>
              <ConfirmSubmitButton
                confirmMessage="Publish this term's report cards for the chosen class? Parents and learners will be able to see them, and every score and welfare rating for the class and term is locked. Only an admin can unpublish."
                className={buttonClasses({ variant: "primary" })}
              >
                <Send className="h-4 w-4" aria-hidden="true" />
                Publish
              </ConfirmSubmitButton>
            </div>
          }
        >
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Class" htmlFor="pub-class" required>
              <select id="pub-class" className="gf-select" name="class_id" defaultValue="" required>
                <option value="">Select class</option>
                {picker.classes.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.level} - {c.name}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Term" htmlFor="pub-term" required>
              <select id="pub-term" className="gf-select" name="academic_term_id" defaultValue={picker.activeTermId} required>
                <option value="">Select term</option>
                {picker.terms.map((t) => (
                  <option key={t.id} value={t.id}>
                    {t.label}
                  </option>
                ))}
              </select>
            </Field>
            <Field label="Note" htmlFor="pub-notes" hint="Optional, for staff" className="sm:col-span-2">
              <input id="pub-notes" className="gf-input" name="notes" maxLength={200} placeholder="e.g. Published after the Maths correction" />
            </Field>
          </div>
          {access.isTeacher && !picker.classes.length ? (
            <p className="mt-3 text-sm text-brand-gold-800">You can publish only the classes you are class teacher of, and none are assigned to you yet.</p>
          ) : null}
        </FormSection>
      </form>

      <Card>
        <CardHeader title="Published results" description={`${publicationRows.length} publication${publicationRows.length === 1 ? "" : "s"}`} />
        {publicationRows.length ? (
          <div className="gf-table-wrap">
            <table className="gf-table min-w-[720px]">
              <thead>
                <tr>
                  <th scope="col">What</th>
                  <th scope="col">Term</th>
                  <th scope="col">Class</th>
                  <th scope="col">Status</th>
                  <th scope="col" className="text-right">
                    <span className="sr-only">Actions</span>
                  </th>
                </tr>
              </thead>
              <tbody>
                {publicationRows.map((p) => {
                  const year = firstOrNull(p.academic_years);
                  const term = firstOrNull(p.academic_terms);
                  const cls = firstOrNull(p.classes);
                  return (
                    <tr key={p.id}>
                      <td>
                        <div className="font-semibold text-slate-900">{p.scope === "term_results" ? "Term report cards" : p.scope}</div>
                        {p.notes ? <div className="mt-0.5 text-xs text-slate-500">{p.notes}</div> : null}
                      </td>
                      <td>{[year?.name, term?.name].filter(Boolean).join(" · ") || "—"}</td>
                      <td>{cls ? `${cls.level} - ${cls.name}` : "—"}</td>
                      <td>
                        <Badge tone="green" dot>
                          Published
                        </Badge>
                        <div className="mt-1 text-xs text-slate-500">
                          {formatLagosDate(p.published_at)}
                        </div>
                      </td>
                      <td className="text-right">
                        {/* Unpublishing needs an admin and a reason (kept in the audit log), on the Report cards page. */}
                        <ButtonLink
                          href={`/admin/academics/reports?class_id=${p.class_id ?? ""}&term_id=${p.academic_term_id ?? ""}`}
                          variant="secondary"
                          size="sm"
                        >
                          <EyeOff className="h-3.5 w-3.5" aria-hidden="true" />
                          Manage
                        </ButtonLink>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        ) : (
          <EmptyState
            icon={Megaphone}
            title="No publications yet"
            description="Published results will appear here. Use the form above or the result sheet to publish."
          />
        )}
      </Card>
    </div>
  );
}

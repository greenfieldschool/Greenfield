import { redirect } from "next/navigation";
import type { getSupabaseServerClient } from "@/lib/supabase/server";
import type { TeacherAccess } from "@/lib/teacher-access";
import { buttonClasses } from "@/components/ui/button";
import type { SupabaseClient } from "@supabase/supabase-js";
import { getSupabaseServiceClient } from "@/lib/supabase/service";

type Supabase = NonNullable<ReturnType<typeof getSupabaseServerClient>>;

export type PickerClass = { id: string; level: string; name: string };
export type PickerTerm = { id: string; label: string };

// Report cards are the class teacher's job (and the admin's). Subject teachers only enter their own scores.
export async function loadReportPicker(supabase: Supabase, access: TeacherAccess) {
  const [{ data: classes }, { data: terms }, { data: years }] = await Promise.all([
    access.isTeacher
      ? Promise.resolve({ data: access.classes.filter((c) => access.classTeacherClassIds.includes(c.id)) })
      : supabase.from("classes").select("id, level, name").eq("active", true).order("level").order("name"),
    supabase.from("academic_terms").select("id, name, academic_year_id, is_active").order("starts_on", { ascending: false }),
    supabase.from("academic_years").select("id, name")
  ]);
  const yearName = new Map(((years ?? []) as Array<{ id: string; name: string }>).map((y) => [y.id, y.name] as const));
  const termRows = (terms ?? []) as Array<{ id: string; name: string; academic_year_id: string; is_active: boolean }>;
  return {
    classes: (classes ?? []) as PickerClass[],
    terms: termRows.map((t) => ({ id: t.id, label: `${yearName.get(t.academic_year_id) ?? ""} · ${t.name}`.replace(/^ · /, "") })),
    activeTermId: termRows.find((t) => t.is_active)?.id ?? termRows[0]?.id ?? ""
  };
}

export function canManageClassReports(access: TeacherAccess, classId: string) {
  return !access.isTeacher || access.classTeacherClassIds.includes(classId);
}

// Viewing (never changing) a class's report cards, certificates and published results (20261211): besides admins and
// the class teacher, the class's Head Teacher / Principal and every teacher who teaches a subject in it. The database
// decides (can_view_class_reports / report_viewer_class_ids).

/** Classes the signed-in teacher may view; empty for everyone else (admins see every class anyway). */
export async function reportViewerClassIds(supabase: Supabase): Promise<string[]> {
  const { data, error } = await supabase.rpc("report_viewer_class_ids");
  return error ? [] : ((data ?? []) as string[]);
}

/**
 * Which client builds this class's report for the signed-in person, or null when they may not see it.
 *  - Admins and the class teacher: their own client (they can already read everything the report needs).
 *  - A subject teacher or the class's Head Teacher / Principal: the database confirms they may view it, then the
 *    school's service key builds it, because their own access only reaches their own subjects. View only.
 */
export async function reportClientFor(
  supabase: Supabase,
  access: TeacherAccess,
  classId: string
): Promise<{ client: SupabaseClient; viewOnly: boolean } | { client: null; viewOnly: true; reason: "denied" | "no-service" }> {
  if (canManageClassReports(access, classId)) return { client: supabase as unknown as SupabaseClient, viewOnly: false };
  const { data, error } = await supabase.rpc("can_view_class_reports", { p_class: classId });
  if (error || data !== true) return { client: null, viewOnly: true, reason: "denied" };
  const service = getSupabaseServiceClient();
  if (!service) return { client: null, viewOnly: true, reason: "no-service" };
  return { client: service as SupabaseClient, viewOnly: true };
}

/** The Report cards picker: classes to prepare (class teacher) plus classes only to view, marked as such. */
export async function loadReportViewPicker(supabase: Supabase, access: TeacherAccess) {
  const picker = await loadReportPicker(supabase, access);
  if (!access.isTeacher) return { ...picker, viewOnlyIds: [] as string[] };
  const have = new Set(picker.classes.map((c) => c.id));
  const extra = (await reportViewerClassIds(supabase)).filter((id) => !have.has(id));
  if (!extra.length) return { ...picker, viewOnlyIds: [] as string[] };
  // Names of the extra classes. A Head Teacher / Principal may not be able to read a class they only sign for, so the
  // names come through the service key; the list of ids itself came from the database's own check above.
  const service = getSupabaseServiceClient() as SupabaseClient | null;
  const { data } = await (service ?? (supabase as unknown as SupabaseClient)).from("classes").select("id, level, name").in("id", extra).eq("active", true);
  const viewOnly = ((data ?? []) as PickerClass[]).sort((a, b) => a.level.localeCompare(b.level) || a.name.localeCompare(b.name));
  return { ...picker, classes: [...picker.classes, ...viewOnly], viewOnlyIds: viewOnly.map((c) => c.id) };
}

export function reportsUrl(path: string, params: Record<string, string | undefined>) {
  const q = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v) q.set(k, v);
  const s = q.toString();
  return s ? `${path}?${s}` : path;
}

export function reportsBack(path: string, params: Record<string, string>, message: string, type: "success" | "error" = "success"): never {
  redirect(reportsUrl(path, { ...params, toast: message, toast_type: type }));
}

export function ClassTermPicker({
  action,
  classes,
  terms,
  classId,
  termId,
  submitLabel = "Open",
  viewOnlyIds = []
}: {
  action: string;
  classes: PickerClass[];
  terms: PickerTerm[];
  classId: string;
  termId: string;
  submitLabel?: string;
  /** Classes listed with "(view only)". */
  viewOnlyIds?: string[];
}) {
  return (
    <form action={action} className="grid gap-4 sm:grid-cols-[1fr_1fr_auto]">
      <div>
        <label htmlFor="pick-class" className="gf-label">
          Class
        </label>
        <select id="pick-class" name="class_id" className="gf-select" defaultValue={classId} required>
          <option value="">Select class</option>
          {classes.map((c) => (
            <option key={c.id} value={c.id}>
              {c.level} - {c.name}
              {viewOnlyIds.includes(c.id) ? " (view only)" : ""}
            </option>
          ))}
        </select>
      </div>
      <div>
        <label htmlFor="pick-term" className="gf-label">
          Term
        </label>
        <select id="pick-term" name="term_id" className="gf-select" defaultValue={termId} required>
          <option value="">Select term</option>
          {terms.map((t) => (
            <option key={t.id} value={t.id}>
              {t.label}
            </option>
          ))}
        </select>
      </div>
      <div className="flex items-end">
        <button type="submit" className={buttonClasses({ variant: "primary", className: "w-full sm:w-auto" })}>
          {submitLabel}
        </button>
      </div>
    </form>
  );
}

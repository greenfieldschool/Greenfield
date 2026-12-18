import Link from "next/link";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import UrlToast from "@/components/url-toast";
import SubmitButton from "@/components/submit-button";
import { PageHeader } from "@/components/ui/page-header";
import { FormSection } from "@/components/ui/form-section";
import { Card, CardHeader } from "@/components/ui/card";
import { Alert } from "@/components/ui/alert";
import { Badge } from "@/components/ui/badge";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDate } from "@/lib/lagos-dates";
import { displayFromRow, SECTIONS, sectionLabel, SETTINGS_COLUMNS, type SchoolSection, type SettingsRow } from "@/lib/result-display";
import { moveClassSection, saveSectionSettings, saveSignatories } from "./actions";

// Admins choose, per section, what report cards and certificates show and who signs them as Head Teacher /
// Principal (migration 20261210_result_signing.sql). Every change is made by a database function that logs it.

type ClassRow = { id: string; name: string; level: string; section: string };
type Person = { id: string; full_name: string | null; email: string | null; role: string };
type LogRow = {
  id: number;
  at: string;
  actor_name: string | null;
  event: string;
  section: string | null;
  class_name: string | null;
  detail: Record<string, unknown> | null;
};

const EVENT_TEXT: Record<string, string> = {
  settings_changed: "changed the settings",
  signatory_set: "chose who signs",
  signatory_removed: "removed the signer",
  section_changed: "moved a class to another section",
  signed: "signed results",
  withdrawn: "took a signature back",
  lapsed: "signature removed: results changed after signing"
};

function logLine(r: LogRow) {
  const d = r.detail ?? {};
  const bits: string[] = [];
  if (r.event === "signatory_set") bits.push(`now ${String(d.to_name ?? "someone")}${d.from_name ? ` (was ${String(d.from_name)})` : ""}`);
  if (r.event === "signatory_removed" && d.from_name) bits.push(`was ${String(d.from_name)}`);
  if ((r.event === "signed" || r.event === "withdrawn" || r.event === "lapsed") && (d.name || d.signed_by_name)) bits.push(String(d.name ?? d.signed_by_name));
  if (r.event === "withdrawn" && d.reason) bits.push(`“${String(d.reason)}”`);
  return bits.join(" · ");
}

const label = (p: { full_name: string | null; email: string | null }) => p.full_name || p.email || "Staff";

export default async function ResultsSettingsPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;

  const [settingsRes, classesRes, signersRes, peopleRes, holdersRes, logRes, classTeachersRes] = await Promise.all([
    supabase.from("result_section_settings").select(SETTINGS_COLUMNS),
    supabase.from("classes").select("id, name, level, section").eq("active", true).order("name"),
    supabase.from("result_signatories").select("class_id, user_id"),
    supabase.from("profiles").select("id, full_name, email, role").in("role", ["super_admin", "admin", "teacher"]).order("full_name"),
    supabase.rpc("staff_signature_holders"),
    supabase
      .from("result_signing_log")
      .select("id, at, actor_name, event, section, class_name, detail")
      .order("at", { ascending: false })
      .limit(20),
    supabase.from("teacher_class_assignments").select("class_id, teacher_id").eq("active", true)
  ]);

  const missing = Boolean(settingsRes.error || classesRes.error);
  const rows = (settingsRes.data ?? []) as SettingsRow[];
  const classes = (classesRes.data ?? []) as ClassRow[];
  const signerOf = new Map(((signersRes.data ?? []) as Array<{ class_id: string; user_id: string }>).map((r) => [r.class_id, r.user_id] as const));
  const people = (peopleRes.data ?? []) as Person[];
  const personById = new Map(people.map((p) => [p.id, p] as const));
  const hasSignature = new Set(((holdersRes.data ?? []) as unknown as Array<string | { staff_signature_holders: string }>).map((v) => (typeof v === "string" ? v : v.staff_signature_holders)));
  const log = (logRes.data ?? []) as LogRow[];

  // Checks before results are signed: one clear person on each line, with a saved signature.
  const teachersOf = new Map<string, string[]>();
  for (const t of (classTeachersRes.data ?? []) as Array<{ class_id: string; teacher_id: string }>) {
    teachersOf.set(t.class_id, [...(teachersOf.get(t.class_id) ?? []), t.teacher_id]);
  }
  const severalTeachers = classes
    .filter((c) => (teachersOf.get(c.id)?.length ?? 0) > 1)
    .map((c) => ({ cls: c, names: (teachersOf.get(c.id) ?? []).map((id) => (personById.get(id) ? label(personById.get(id)!) : "Staff")) }));
  const noTeacher = classes.filter((c) => !teachersOf.get(c.id)?.length);
  const noHead = classes.filter((c) => !signerOf.get(c.id));
  const signerIds = new Set<string>([...Array.from(signerOf.values()), ...classes.flatMap((c) => teachersOf.get(c.id) ?? [])]);
  const withoutSignature = Array.from(signerIds)
    .filter((id) => !hasSignature.has(id) && personById.has(id))
    .map((id) => label(personById.get(id)!))
    .sort((a, b) => a.localeCompare(b));
  const checksToShow = !missing && !classTeachersRes.error && (severalTeachers.length || noTeacher.length || noHead.length || withoutSignature.length);

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        learn={LEARN.signing}
        back={{ href: "/admin/settings", label: "Settings" }}
        eyebrow="Admin · Settings"
        title="Results and certificates"
        description="For each section: what report cards and certificates show, and who signs them. Results already published keep the settings they were published with."
      />

      {missing ? (
        <Alert tone="warning" title="Needs a database update">
          Ask the school&apos;s IT person to run 20261210_result_signing.sql in Supabase, then reload this page.
        </Alert>
      ) : (
        <>
          {checksToShow ? (
            <Alert tone="warning" title="Before results are signed">
              <ul className="mt-1 list-disc space-y-1.5 pl-5">
                {withoutSignature.length ? (
                  <li>
                    {withoutSignature.length === 1 ? "1 person who signs has" : `${withoutSignature.length} people who sign have`} no signature saved yet:{" "}
                    {withoutSignature.join(", ")}. Their lines print blank until they save one on My profile and sign. They get a reminder email each
                    week.
                  </li>
                ) : null}
                {severalTeachers.length ? (
                  <li>
                    {severalTeachers.length === 1 ? "1 class has" : `${severalTeachers.length} classes have`} more than one class teacher, so any of them
                    can sign the Class Teacher line:{" "}
                    {severalTeachers.map((x) => `${x.cls.name} (${x.names.join(", ")})`).join("; ")}. If only one is really the class teacher, remove the
                    others under{" "}
                    <Link href="/admin/academics/teachers" className="font-semibold underline">
                      Teacher assignments
                    </Link>
                    . Their subjects aren&apos;t affected.
                  </li>
                ) : null}
                {noTeacher.length ? (
                  <li>
                    No class teacher: {noTeacher.map((c) => c.name).join(", ")}. The Class Teacher line stays blank.
                  </li>
                ) : null}
                {noHead.length ? (
                  <li>
                    No Head Teacher or Principal chosen: {noHead.map((c) => c.name).join(", ")}. Choose one below for each section.
                  </li>
                ) : null}
              </ul>
            </Alert>
          ) : null}

          <nav aria-label="Sections" className="flex flex-wrap gap-2 text-sm">
            {SECTIONS.map((s) => (
              <a key={s.key} href={`#${s.key}`} className="rounded-full border border-slate-200 bg-white px-3 py-1 font-semibold text-slate-700 hover:border-brand-green-300 hover:text-brand-green-800">
                {s.label}
              </a>
            ))}
          </nav>

          {SECTIONS.map((sec) => {
            const d = displayFromRow(sec.key, rows.find((r) => r.section === sec.key));
            const sectionClasses = classes.filter((c) => c.section === sec.key);
            return (
              <div key={sec.key} className="space-y-4">
                <FormSection id={sec.key} className="scroll-mt-24" title={sec.label} description={`${sec.classes}. ${sectionClasses.length} class${sectionClasses.length === 1 ? "" : "es"}.`}>
                  <form action={saveSectionSettings} className="space-y-5">
                    <input type="hidden" name="section" value={sec.key} />

                    <fieldset className="space-y-2">
                      <legend className="gf-label">Report cards</legend>
                      <Check name="show_positions" checked={d.showPositions} label="Show class positions" hint="The overall position (e.g. 3rd of 25) and each subject's position. When off, report cards show scores, averages and grades only." />
                    </fieldset>

                    <fieldset className="space-y-2">
                      <legend className="gf-label">Certificates given</legend>
                      <div className="flex flex-wrap items-center gap-x-3 gap-y-2">
                        <Check name="award_top_places" checked={d.awardTopPlaces} label="Overall best in class" />
                        <label htmlFor={`top_places_${sec.key}`} className="sr-only">
                          How many places
                        </label>
                        <select id={`top_places_${sec.key}`} name="top_places" defaultValue={String(d.topPlaces)} className="gf-select w-auto py-1.5 text-sm">
                          <option value="1">Best only</option>
                          <option value="2">Best and Second best</option>
                          <option value="3">Best, Second and Third best</option>
                        </select>
                      </div>
                      <p className="gf-hint">On the final score. Learners with the same score share the place (“Joint Overall Best in Class”).</p>
                      <Check name="award_best_in_subject" checked={d.awardBestInSubject} label="Best in each subject" />
                      <Check name="award_welfare" checked={d.awardWelfare} label="Welfare awards (Gold, Silver, Bronze)" />
                    </fieldset>

                    <fieldset className="grid gap-4 sm:grid-cols-2">
                      <legend className="gf-label sm:col-span-2">Signatures</legend>
                      <div>
                        <label htmlFor={`title_${sec.key}`} className="gf-label">
                          Title under the head&apos;s signature
                        </label>
                        <input
                          id={`title_${sec.key}`}
                          name="signatory_title"
                          className="gf-input"
                          defaultValue={d.signatoryTitle}
                          required
                          minLength={2}
                          maxLength={40}
                          placeholder="Head Teacher, Principal, Headmistress …"
                        />
                        <p className="gf-hint">Also names the comment box, e.g. “{d.signatoryTitle}&apos;s comment”.</p>
                      </div>
                      <div className="sm:pt-6">
                        <Check name="print_signatures" checked={d.printSignatures} label="Print signatures given on Sign results" hint="When off, report cards and certificates have blank lines to sign by hand." />
                      </div>
                    </fieldset>

                    <SubmitButton>Save {sec.label}</SubmitButton>
                  </form>
                </FormSection>

                <SignersCard
                  section={sec.key}
                  title={d.signatoryTitle}
                  classes={sectionClasses}
                  signerOf={signerOf}
                  personById={personById}
                  people={people}
                  hasSignature={hasSignature}
                />
              </div>
            );
          })}

          <Card>
            <CardHeader title="Recent changes" description="Settings, who signs, signatures given and taken back. Kept for the record; nobody can edit it." />
            {log.length ? (
              <ul className="divide-y divide-slate-100">
                {log.map((r) => (
                  <li key={r.id} className="px-5 py-2.5 text-sm">
                    <span className="font-semibold text-slate-900">{r.actor_name ?? "System"}</span>{" "}
                    <span className="text-slate-700">{EVENT_TEXT[r.event] ?? r.event}</span>
                    {r.class_name ? <span className="text-slate-700"> · {r.class_name}</span> : r.section ? <span className="text-slate-700"> · {sectionLabel(r.section)}</span> : null}
                    {logLine(r) ? <span className="text-slate-500"> · {logLine(r)}</span> : null}
                    <span className="block text-xs text-slate-500">{formatLagosDate(r.at)}</span>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="px-5 py-4 text-sm text-slate-500">No changes yet.</p>
            )}
          </Card>
        </>
      )}
    </div>
  );
}

function Check({ name, checked, label, hint }: { name: string; checked: boolean; label: string; hint?: string }) {
  return (
    <label className="flex items-start gap-2.5 text-sm text-slate-800">
      <input type="checkbox" name={name} defaultChecked={checked} className="mt-0.5 h-4 w-4 rounded border-slate-300 text-brand-green-700" />
      <span>
        <span className="font-medium">{label}</span>
        {hint ? <span className="block text-xs text-slate-500">{hint}</span> : null}
      </span>
    </label>
  );
}

function SignersCard({
  section,
  title,
  classes,
  signerOf,
  personById,
  people,
  hasSignature
}: {
  section: SchoolSection;
  title: string;
  classes: ClassRow[];
  signerOf: Map<string, string>;
  personById: Map<string, Person>;
  people: Person[];
  hasSignature: Set<string>;
}) {
  const formId = `signers-form-${section}`;
  const secondary = section !== "nursery_primary";
  const other: SchoolSection = section === "junior_secondary" ? "senior_secondary" : "junior_secondary";
  return (
    <FormSection
      id={`signers-${section}`}
      className="scroll-mt-24"
      title={`Who signs as ${title}`}
      description="One person per class. Tick the classes (or choose every class), choose the person, then save. Class teachers sign their own classes; they are set under Teacher assignments."
    >
      {classes.length ? (
        <>
          <label className="mb-2 flex items-center gap-2.5 text-sm font-medium text-slate-800">
            <input type="checkbox" form={formId} name="all_classes" value="1" className="h-4 w-4 rounded border-slate-300 text-brand-green-700" />
            Every class in this section ({classes.length})
          </label>
          <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
            {classes.map((c) => {
              const signer = signerOf.get(c.id);
              const person = signer ? personById.get(signer) : null;
              return (
                <li key={c.id}>
                  <label className="flex items-center gap-3 px-3 py-2 text-sm">
                    <input type="checkbox" form={formId} name="class_id" value={c.id} className="h-4 w-4 rounded border-slate-300 text-brand-green-700" />
                    <span className="min-w-0 flex-1 font-medium text-slate-900">{c.name}</span>
                    {signer ? (
                      <span className="flex flex-wrap items-center justify-end gap-1.5 text-right text-slate-700">
                        {person ? label(person) : "A former member of staff"}
                        {hasSignature.has(signer) ? <Badge tone="green">Signature saved</Badge> : <Badge tone="gold">No signature yet</Badge>}
                      </span>
                    ) : (
                      <span className="text-slate-500">Nobody yet</span>
                    )}
                  </label>
                </li>
              );
            })}
          </ul>
          <form id={formId} action={saveSignatories} className="mt-4 flex flex-col gap-3 sm:flex-row sm:items-end">
            <input type="hidden" name="section" value={section} />
            <input type="hidden" name="section_class_ids" value={classes.map((c) => c.id).join(",")} />
            <div className="flex-1">
              <label htmlFor={`user_${section}`} className="gf-label">
                Signs as {title}
              </label>
              <select id={`user_${section}`} name="user_id" className="gf-select" defaultValue="">
                <option value="">Choose a person…</option>
                {people.map((p) => (
                  <option key={p.id} value={p.id}>
                    {label(p)}
                    {hasSignature.has(p.id) ? "" : " (no signature saved yet)"}
                  </option>
                ))}
              </select>
            </div>
            <div className="flex flex-wrap gap-2">
              <SubmitButton name="intent" value="set">
                Save for ticked classes
              </SubmitButton>
              <SubmitButton name="intent" value="remove" variant="secondary">
                Remove signer
              </SubmitButton>
            </div>
          </form>
          <p className="mt-2 text-xs text-slate-500">
            Only admins and teachers can sign. Each person saves their signature once on My profile; it is reused every time they sign.
          </p>
        </>
      ) : (
        <p className="text-sm text-slate-500">No classes in this section.</p>
      )}

      {secondary && classes.length ? (
        <form action={moveClassSection} className="mt-5 flex flex-col gap-3 border-t border-slate-100 pt-4 sm:flex-row sm:items-end">
          <input type="hidden" name="section" value={other} />
          <div className="flex-1">
            <label htmlFor={`move_${section}`} className="gf-label">
              In the wrong section? Move a class to {sectionLabel(other)}
            </label>
            <select id={`move_${section}`} name="class_id" className="gf-select" defaultValue="">
              <option value="">Choose a class…</option>
              {classes.map((c) => (
                <option key={c.id} value={c.id}>
                  {c.name}
                </option>
              ))}
            </select>
          </div>
          <SubmitButton variant="secondary">Move</SubmitButton>
        </form>
      ) : null}
    </FormSection>
  );
}

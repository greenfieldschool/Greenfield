import type { SupabaseClient } from "@supabase/supabase-js";
import { displayOf } from "@/lib/result-display";
import type { ClassReport } from "@/lib/term-report";

// Signatures printed on report cards and certificates (migration 20261210_result_signing.sql).
//
// Each member of staff saves their signature once on My profile (staff_signatures, private to them). On Sign results
// they sign a whole class and term in one go: result_signoffs keeps a copy of the signature, name and title for that
// class and term, and that copy is what prints on every report card and certificate in the class. Lines:
//   - Class teacher: one of the class's class teachers.
//   - Head: the class's Head Teacher / Principal (result_signatories, chosen by an admin per class), printed with the
//     section's title.
// A line nobody has signed (or whose signature lapsed because results changed) stays blank to sign by hand, and so
// does every line when the section prints no saved signatures.

export type Signature = { image: string; name: string; signedAt: string };

export type ResultSignatures = {
  classTeacher: Signature | null;
  head: Signature | null;
  /** Under the head's line: the section's title (Head Teacher, Principal …). */
  headTitle: string;
};

export const NO_SIGNATURES: ResultSignatures = { classTeacher: null, head: null, headTitle: "Head Teacher" };

type SignoffRow = { line: string; signature: string; signed_name: string; signed_at: string };

/**
 * The signatures to print for a class report. `client` must be allowed to read the class's sign-offs: the signed-in
 * staff member's client, or the service key on portal pages after the portal's own checks.
 */
export async function loadResultSignatures(client: SupabaseClient, report: ClassReport): Promise<ResultSignatures> {
  const display = displayOf(report);
  const empty = { classTeacher: null, head: null, headTitle: display.signatoryTitle };
  if (!display.printSignatures || !report.cls?.id || !report.term?.id) return empty;
  const { data, error } = await client
    .from("result_signoffs")
    .select("line, signature, signed_name, signed_at")
    .eq("class_id", report.cls.id)
    .eq("academic_term_id", report.term.id)
    .is("ended_at", null);
  if (error) return empty;
  const rows = (data ?? []) as SignoffRow[];
  const toSig = (r: SignoffRow | undefined): Signature | null => (r ? { image: r.signature, name: r.signed_name, signedAt: r.signed_at } : null);
  return {
    classTeacher: toSig(rows.find((r) => r.line === "class_teacher")),
    head: toSig(rows.find((r) => r.line === "head")),
    headTitle: display.signatoryTitle
  };
}

export type SigningStatus = {
  /** False until 20261210_result_signing.sql has been run. */
  ready: boolean;
  printSignatures: boolean;
  headTitle: string;
  classTeacher: { signed: Signature | null; names: string[] };
  head: { signed: Signature | null; name: string | null };
};

/** Who should sign a class's results and who has, for the staff Certificates and Report cards pages. */
export async function loadSigningStatus(client: SupabaseClient, report: ClassReport): Promise<SigningStatus> {
  const display = displayOf(report);
  const [{ data: signoffs, error }, { data: assigned }, { data: head }] = await Promise.all([
    client
      .from("result_signoffs")
      .select("line, signature, signed_name, signed_at")
      .eq("class_id", report.cls.id)
      .eq("academic_term_id", report.term.id)
      .is("ended_at", null),
    client.from("teacher_class_assignments").select("teacher_id").eq("class_id", report.cls.id).eq("active", true),
    client.from("result_signatories").select("user_id").eq("class_id", report.cls.id).maybeSingle()
  ]);
  const teacherIds = ((assigned ?? []) as Array<{ teacher_id: string }>).map((a) => a.teacher_id);
  const headId = (head as { user_id: string } | null)?.user_id ?? null;
  const ids = Array.from(new Set([...teacherIds, ...(headId ? [headId] : [])]));
  const { data: profiles } = ids.length ? await client.from("profiles").select("id, full_name, email").in("id", ids) : { data: [] };
  const nameOf = new Map(
    ((profiles ?? []) as Array<{ id: string; full_name: string | null; email: string | null }>).map((p) => [p.id, p.full_name || p.email || "Staff"] as const)
  );
  const rows = (signoffs ?? []) as SignoffRow[];
  const toSig = (r: SignoffRow | undefined): Signature | null => (r ? { image: r.signature, name: r.signed_name, signedAt: r.signed_at } : null);
  return {
    ready: !error,
    printSignatures: display.printSignatures,
    headTitle: display.signatoryTitle,
    classTeacher: { signed: toSig(rows.find((r) => r.line === "class_teacher")), names: teacherIds.map((id) => nameOf.get(id) ?? "A class teacher") },
    head: { signed: toSig(rows.find((r) => r.line === "head")), name: headId ? (nameOf.get(headId) ?? "Staff") : null }
  };
}

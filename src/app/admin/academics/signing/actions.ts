"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";

// Signing a term's results (migration 20261210_result_signing.sql). The database function checks that the person
// holds the line for each class, has a saved signature and that the results are final, and logs every signature.

const PATH = "/admin/academics/signing";

function back(termId: string, message: string, type: "success" | "error" = "success"): never {
  const q = new URLSearchParams({ toast: message, toast_type: type });
  if (/^[0-9a-f-]{36}$/i.test(termId)) q.set("term_id", termId);
  redirect(`${PATH}?${q.toString()}`);
}

function explain(message: string) {
  if (/could not find the function|does not exist|schema cache/i.test(message)) {
    return "Signing needs a database update first. Ask the school's IT person to run 20261210_result_signing.sql.";
  }
  return message;
}

function revalidateSigned() {
  revalidatePath(PATH);
  revalidatePath("/admin/academics/reports", "layout");
  revalidatePath("/admin/academics/published", "layout");
  revalidatePath("/portal/academics", "layout");
}

const plural = (n: number, one: string, many = `${one}es`) => `${n} ${n === 1 ? one : many}`;

export async function signResults(formData: FormData) {
  const supabase = getSupabaseServerClient();
  const termId = String(formData.get("term_id") ?? "").trim();
  if (!supabase) back(termId, "Server error. Please try again later.", "error");
  const line = String(formData.get("line") ?? "");
  const classIds = formData.getAll("class_id").map(String).filter(Boolean);
  if (line !== "class_teacher" && line !== "head") back(termId, "Choose what to sign.", "error");
  if (!termId) back(termId, "Choose a term.", "error");
  if (!classIds.length) back(termId, "Tick at least one class to sign.", "error");

  const { data, error } = await supabase.rpc("sign_class_results", { p_term: termId, p_class_ids: classIds, p_line: line });
  if (error) back(termId, explain(error.message), "error");

  const rows = (data ?? []) as Array<{ class_name: string | null; outcome: string }>;
  const names = (o: string) => rows.filter((r) => r.outcome === o).map((r) => r.class_name ?? "a class");
  const signed = names("signed");
  const notFinal = names("not_final");
  const other = names("signed_by_other");
  const notYours = names("not_yours");
  const parts = [
    signed.length ? `Signed ${plural(signed.length, "class")}.` : "Nothing new was signed.",
    notFinal.length ? `Not final yet: ${notFinal.join(", ")}.` : "",
    other.length ? `Already signed by someone else: ${other.join(", ")}.` : "",
    notYours.length ? `Not yours to sign: ${notYours.join(", ")}.` : ""
  ].filter(Boolean);

  revalidateSigned();
  back(termId, parts.join(" "), signed.length ? "success" : "error");
}

export async function withdrawSignature(formData: FormData) {
  const supabase = getSupabaseServerClient();
  const termId = String(formData.get("term_id") ?? "").trim();
  if (!supabase) back(termId, "Server error. Please try again later.", "error");
  const id = String(formData.get("signoff_id") ?? "").trim();
  const reason = String(formData.get("reason") ?? "").trim();
  if (!id) back(termId, "Choose a signature.", "error");
  if (reason.length < 3) back(termId, "Say why you are taking the signature back.", "error");

  const { error } = await supabase.rpc("withdraw_result_signoff", { p_id: id, p_reason: reason });
  if (error) back(termId, explain(error.message), "error");

  revalidateSigned();
  back(termId, "Signature taken back. The line is blank until it is signed again.");
}

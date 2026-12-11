"use server";

import { revalidatePath } from "next/cache";
import { redirect } from "next/navigation";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { isSection, sectionLabel } from "@/lib/result-display";

// Results and certificates settings (migration 20261210_result_signing.sql). Every change goes through a database
// function that checks the person is an admin and logs it; these actions only turn the form into a call.

const PATH = "/admin/settings/results-and-certificates";

function back(message: string, type: "success" | "error" = "success", anchor = ""): never {
  redirect(`${PATH}?toast=${encodeURIComponent(message)}&toast_type=${type}${anchor ? `#${anchor}` : ""}`);
}

function explain(message: string) {
  if (/could not find the function|does not exist|schema cache/i.test(message)) {
    return "This needs a database update first. Ask the school's IT person to run 20261210_result_signing.sql.";
  }
  return message;
}

function revalidateResults() {
  revalidatePath(PATH);
  revalidatePath("/admin/academics/reports", "layout");
  revalidatePath("/admin/academics/published", "layout");
  revalidatePath("/admin/academics/signing");
  revalidatePath("/portal/academics", "layout");
}

export async function saveSectionSettings(formData: FormData) {
  const supabase = getSupabaseServerClient();
  if (!supabase) back("Server error. Please try again later.", "error");
  const section = String(formData.get("section") ?? "");
  if (!isSection(section)) back("Choose a section.", "error");
  const on = (name: string) => formData.get(name) === "on";
  const places = Number(formData.get("top_places") ?? 2);
  const title = String(formData.get("signatory_title") ?? "").trim().replace(/\s+/g, " ");
  if (title.length < 2 || title.length > 40) back("Type the title printed under the signature, e.g. Head Teacher or Principal.", "error", section);

  const { error } = await supabase.rpc("set_result_section_settings", {
    p_section: section,
    p_show_positions: on("show_positions"),
    p_award_top_places: on("award_top_places"),
    p_top_places: [1, 2, 3].includes(places) ? places : 2,
    p_award_best_in_subject: on("award_best_in_subject"),
    p_award_welfare: on("award_welfare"),
    p_signatory_title: title,
    p_print_signatures: on("print_signatures")
  });
  if (error) back(explain(error.message), "error", section);

  revalidateResults();
  back(`Saved for ${sectionLabel(section)}.`, "success", section);
}

export async function saveSignatories(formData: FormData) {
  const supabase = getSupabaseServerClient();
  if (!supabase) back("Server error. Please try again later.", "error");
  const section = String(formData.get("section") ?? "");
  const anchor = isSection(section) ? `signers-${section}` : "";
  // "Every class in this section" sends the section's class list instead of ticked boxes.
  const classIds =
    formData.get("all_classes") === "1"
      ? String(formData.get("section_class_ids") ?? "").split(",").map((s) => s.trim()).filter(Boolean)
      : formData.getAll("class_id").map(String).filter(Boolean);
  const remove = formData.get("intent") === "remove";
  const userId = String(formData.get("user_id") ?? "").trim();
  if (!classIds.length) back("Tick at least one class, or choose every class in the section.", "error", anchor);
  if (!remove && !userId) back("Choose who signs.", "error", anchor);

  const { data, error } = await supabase.rpc("set_class_signatories", { p_class_ids: classIds, p_user: remove ? null : userId });
  if (error) back(explain(error.message), "error", anchor);

  const n = Number(data ?? 0);
  revalidateResults();
  back(
    n === 0
      ? "Nothing changed: those classes already had that signer."
      : remove
        ? `Removed the signer from ${n} class${n === 1 ? "" : "es"}.`
        : `Saved. ${n} class${n === 1 ? "" : "es"} changed.`,
    "success",
    anchor
  );
}

export async function moveClassSection(formData: FormData) {
  const supabase = getSupabaseServerClient();
  if (!supabase) back("Server error. Please try again later.", "error");
  const classId = String(formData.get("class_id") ?? "").trim();
  const section = String(formData.get("section") ?? "");
  if (!classId) back("Choose a class.", "error");
  if (section !== "junior_secondary" && section !== "senior_secondary") back("Choose Junior or Senior Secondary.", "error");

  const { error } = await supabase.rpc("set_class_section", { p_class: classId, p_section: section });
  if (error) back(explain(error.message), "error", `signers-${section}`);

  revalidateResults();
  back(`Moved to ${sectionLabel(section)}.`, "success", `signers-${section}`);
}

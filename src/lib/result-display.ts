import type { SupabaseClient } from "@supabase/supabase-js";

// What report cards and certificates show, chosen by admins per section (migration 20261210_result_signing.sql):
// class positions on report cards, how many top places get a certificate, which certificates are given, the title
// printed under the head's signature, and whether saved signatures are printed.
//
// buildClassReport() puts the class's settings into the report (report.display), so a published copy keeps the
// settings it was published with. Always read them through displayOf(report): copies saved before this change have
// none and get the school's defaults.

export type SchoolSection = "nursery_primary" | "junior_secondary" | "senior_secondary";

export const SECTIONS: Array<{ key: SchoolSection; label: string; classes: string }> = [
  { key: "nursery_primary", label: "Nursery & Primary", classes: "Creche, Nursery and Primary 1–6" },
  { key: "junior_secondary", label: "Junior Secondary", classes: "JSS 1–3" },
  { key: "senior_secondary", label: "Senior Secondary", classes: "SS 1–3" }
];

export function sectionLabel(section: string | null | undefined) {
  return SECTIONS.find((s) => s.key === section)?.label ?? "Section";
}

export function isSection(v: unknown): v is SchoolSection {
  return v === "nursery_primary" || v === "junior_secondary" || v === "senior_secondary";
}

export type ResultDisplay = {
  section: SchoolSection;
  showPositions: boolean;
  awardTopPlaces: boolean;
  /** 1 = Overall Best only, 2 = Best and Second, 3 = Best, Second and Third. */
  topPlaces: number;
  awardBestInSubject: boolean;
  awardWelfare: boolean;
  /** Printed under the head's signature: Head Teacher, Principal … */
  signatoryTitle: string;
  printSignatures: boolean;
};

/** The section of a class from its level and name; the same rule as class_section_for() in the database. */
export function sectionFor(level: string | null | undefined, name: string | null | undefined): SchoolSection {
  if (level !== "secondary") return "nursery_primary";
  return /^(ss|senior)/.test(String(name ?? "").toLowerCase().replace(/[^a-z0-9]/g, "")) ? "senior_secondary" : "junior_secondary";
}

/** What the school asked for (10 Dec 2026), used until an admin changes a section's settings. */
export function defaultDisplay(section: SchoolSection): ResultDisplay {
  return {
    section,
    showPositions: false,
    awardTopPlaces: true,
    topPlaces: 2,
    awardBestInSubject: true,
    awardWelfare: true,
    signatoryTitle: section === "nursery_primary" ? "Head Teacher" : "Principal",
    printSignatures: true
  };
}

export type SettingsRow = {
  section: string;
  show_positions: boolean;
  award_top_places: boolean;
  top_places: number;
  award_best_in_subject: boolean;
  award_welfare: boolean;
  signatory_title: string;
  print_signatures: boolean;
};

export function displayFromRow(section: SchoolSection, row: SettingsRow | null | undefined): ResultDisplay {
  if (!row) return defaultDisplay(section);
  return {
    section,
    showPositions: Boolean(row.show_positions),
    awardTopPlaces: Boolean(row.award_top_places),
    topPlaces: Math.min(3, Math.max(1, Number(row.top_places) || 2)),
    awardBestInSubject: Boolean(row.award_best_in_subject),
    awardWelfare: Boolean(row.award_welfare),
    signatoryTitle: row.signatory_title?.trim() || defaultDisplay(section).signatoryTitle,
    printSignatures: Boolean(row.print_signatures)
  };
}

export const SETTINGS_COLUMNS =
  "section, show_positions, award_top_places, top_places, award_best_in_subject, award_welfare, signatory_title, print_signatures";

/**
 * A class's settings. Before the database update (or for a reader who can't see the settings) the school's defaults
 * are used, which hide positions: never more than the school asked to show.
 */
export async function loadResultDisplay(client: SupabaseClient, cls: { id: string; level: string; name: string }): Promise<ResultDisplay> {
  const { data: classRow, error: classError } = await client.from("classes").select("section").eq("id", cls.id).maybeSingle();
  const stored = (classRow as { section?: string | null } | null)?.section;
  const section: SchoolSection = !classError && isSection(stored) ? stored : sectionFor(cls.level, cls.name);
  const { data, error } = await client.from("result_section_settings").select(SETTINGS_COLUMNS).eq("section", section).maybeSingle();
  return displayFromRow(section, error ? null : (data as SettingsRow | null));
}

/** The settings a report was built (or published) with. */
export function displayOf(report: { display?: ResultDisplay | null; cls: { level: string; name: string } }): ResultDisplay {
  return report.display ?? defaultDisplay(sectionFor(report.cls.level, report.cls.name));
}

export function placeTitle(place: number, joint: boolean) {
  const word = place === 1 ? "" : place === 2 ? "Second " : "Third ";
  return `${joint ? "Joint " : ""}${word}Overall Best in Class`;
}

import { gradeRemark, round2 } from "@/lib/results";
import { type ClassReport, type StudentReport } from "@/lib/term-report";
import { displayOf, placeTitle } from "@/lib/result-display";

// Certificates of achievement, worked out from the class report so they always match the report cards. Which
// certificates are given is chosen per section by admins (report.display, lib/result-display.ts):
//
//  - Top places: "Overall Best in Class", "Second Overall Best in Class" (and "Third …" if the section gives three),
//    on the final score. Ties share the place ("Joint Overall Best in Class"); after a tie the next place is skipped
//    (two joint best means no second), as positions always have been.
//  - Best in a subject: the highest score in the class for that subject (ties are "joint").
//  - Welfare award: Gold / Silver / Bronze from the level's welfare award thresholds.
// Places and subject awards need at least two pupils with a score, so a class of one never "comes first".

export type AwardKind = "position" | "subject" | "welfare";
export type AwardTier = "gold" | "silver" | "bronze";

export type Award = {
  key: string;
  kind: AwardKind;
  tier: AwardTier;
  /** Big line on the certificate, e.g. "Certificate of Excellence". */
  heading: string;
  /** Short name used in lists and on the seal, e.g. "Overall Best in Class", "Best in Mathematics", "Gold welfare award". */
  title: string;
  /** Why, in a sentence that follows "for …". */
  reason: string;
};

export const AWARD_KINDS: Array<{ key: AwardKind; label: string }> = [
  { key: "position", label: "Overall best" },
  { key: "subject", label: "Best in subject" },
  { key: "welfare", label: "Welfare awards" }
];

const score = (v: number) => String(round2(v));
const tierFor = (place: number): AwardTier => (place === 1 ? "gold" : place === 2 ? "silver" : "bronze");

/** The kinds of certificate this report's section gives. */
export function awardKindsFor(report: ClassReport) {
  const d = displayOf(report);
  return AWARD_KINDS.filter((k) => (k.key === "position" ? d.awardTopPlaces : k.key === "subject" ? d.awardBestInSubject : d.awardWelfare));
}

export function awardsFor(report: ClassReport, r: StudentReport): Award[] {
  const awards: Award[] = [];
  const cls = report.cls.name;
  const display = displayOf(report);

  const ranked = report.students.filter((s) => s.termTotal !== null).length;
  if (display.awardTopPlaces && r.position && r.position <= display.topPlaces && r.termTotal !== null && ranked >= 2) {
    const joint = report.students.filter((s) => s.position === r.position).length > 1;
    const title = placeTitle(r.position, joint);
    const remark = gradeRemark(r.termGrade, report.grades);
    awards.push({
      key: "position",
      kind: "position",
      tier: tierFor(r.position),
      heading: "Certificate of Excellence",
      title,
      reason: `being the ${title.toLowerCase().replace(" in class", "")} in ${cls}, with a final score of ${score(r.termTotal)} out of 100${
        r.termGrade ? ` (grade ${r.termGrade}${remark ? `, ${remark}` : ""})` : ""
      }`
    });
  }

  if (display.awardBestInSubject) report.subjects.forEach((sub, i) => {
    const mine = r.subjects[i];
    if (mine?.position !== 1 || mine.percent === null) return;
    const scored = report.students.filter((s) => s.subjects[i]?.percent !== null).length;
    if (scored < 2) return;
    const joint = report.students.filter((s) => s.subjects[i]?.position === 1).length > 1;
    awards.push({
      key: `subject:${sub.id}`,
      kind: "subject",
      tier: "gold",
      heading: "Certificate of Merit",
      title: `Best in ${sub.name}`,
      reason: `the ${joint ? "joint " : ""}highest score in ${sub.name} in ${cls}: ${score(mine.percent)} out of 100`
    });
  });

  const badge = r.welfareBadge?.toLowerCase();
  if (display.awardWelfare && (badge === "gold" || badge === "silver" || badge === "bronze") && r.welfare.percent !== null) {
    const weeks = r.welfare.mode === "weekly" && r.welfare.weeksCounted > 1 ? `, the average of ${r.welfare.weeksCounted} weeks` : "";
    awards.push({
      key: "welfare",
      kind: "welfare",
      tier: badge,
      heading: "Award for Character & Welfare",
      title: `${r.welfareBadge} welfare award`,
      reason: `a welfare score of ${score(r.welfare.percent)} out of 100${weeks}, for attendance, punctuality, conduct, politeness, honesty and taking part`
    });
  }

  return awards;
}

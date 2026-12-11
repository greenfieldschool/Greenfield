// Report card comments: a suggested wording built from the learner's term record, and checks that a comment
// matches that record. Pure functions with no server imports, so the Comments page can run the checks in the
// browser while the teacher types. The record itself is gathered by lib/comment-evidence.ts.

/** What the term showed for one learner, in a form small enough to send to the browser. */
export type CommentFacts = {
  firstName: string;
  termTotal: number | null;
  termGrade: string | null;
  academicAverage: number | null;
  welfarePercent: number | null;
  /** "Gold", "Silver", "Bronze" or null. */
  welfareAward: string | null;
  /** Counted welfare weeks in order. */
  weeks: Array<{ number: number; percent: number }>;
  welfareTrend: "rising" | "falling" | "steady" | null;
  /** The welfare area with the lowest share of its points (e.g. "Punctuality"), when it is clearly below the rest. */
  welfareWeakest: string | null;
  strongest: { name: string; percent: number } | null;
  weakest: { name: string; percent: number } | null;
  /** Exam marks compared with class work (CA) across subjects, in points out of 100: exam − CA. */
  examVsClassWork: number | null;
  attendance: { present: number; late: number; absent: number };
  disciplineCount: number;
  /** First names of the other learners in the class, to catch a comment pasted onto the wrong learner. */
  otherFirstNames: string[];
};

const norm = (s: string) => s.toLowerCase().replace(/\s+/g, " ").trim();

const POSITIVE = [
  "excellent",
  "outstanding",
  "brilliant",
  "superb",
  "exceptional",
  "impressive",
  "wonderful",
  "fantastic",
  "very good",
  "very well",
  "keep it up",
  "keep up the",
  "great",
  "top of the class"
];
const NEGATIVE = ["poor", "weak", "needs a lot", "struggl", "disappoint", "very low", "lazy", "failing", "not serious", "unserious", "careless"];
const CONDUCT_PRAISE = [
  "well behaved",
  "well-behaved",
  "good conduct",
  "excellent conduct",
  "good behaviour",
  "good behavior",
  "polite",
  "respectful",
  "disciplined",
  "obedient",
  "good character",
  "exemplary"
];

const has = (text: string, words: string[]) => {
  const t = norm(text);
  return words.find((w) => t.includes(w)) ?? null;
};

export type CommentWarning = { key: string; text: string };

/**
 * Things worth a second look before the comment is saved or signed. They never block saving: the teacher knows the
 * learner and may be right. `sameAsOthers` is how many other learners have exactly the same saved comment.
 */
export function commentWarnings(text: string, f: CommentFacts, sameAsOthers = 0, line: "class_teacher" | "head" = "class_teacher"): CommentWarning[] {
  const t = text.trim();
  if (!t) return [];
  const out: CommentWarning[] = [];
  const score = f.termTotal;

  // The head's comment is often one short line; the class teacher's should say more.
  if (line === "class_teacher" && t.length < 25) out.push({ key: "short", text: "Very short. Parents read this closely; a sentence on progress and one on what to work on helps." });

  const praise = has(t, POSITIVE);
  if (praise && score !== null && score < 50) {
    out.push({ key: "too-warm", text: `Says “${praise}”, but the final score is ${score}${f.termGrade ? ` (${f.termGrade})` : ""}.` });
  }
  const concern = has(t, NEGATIVE);
  if (concern && score !== null && score >= 70) {
    out.push({ key: "too-harsh", text: `Says “${concern}”, but the final score is ${score}${f.termGrade ? ` (${f.termGrade})` : ""}.` });
  }

  const conduct = has(t, CONDUCT_PRAISE);
  if (conduct && (f.disciplineCount > 0 || (f.welfarePercent !== null && f.welfarePercent < 60))) {
    const why = [
      f.disciplineCount ? `${f.disciplineCount} discipline case${f.disciplineCount === 1 ? "" : "s"} this term` : null,
      f.welfarePercent !== null && f.welfarePercent < 60 ? `welfare of ${f.welfarePercent}` : null
    ]
      .filter(Boolean)
      .join(" and ");
    out.push({ key: "conduct", text: `Praises conduct (“${conduct}”), but there ${f.disciplineCount === 1 ? "is" : "are"} ${why}.` });
  }

  // A comment that names another learner in the class and not this one was probably pasted onto the wrong learner.
  const mentionsOwn = new RegExp(`\\b${escapeRe(f.firstName)}\\b`).test(t);
  if (!mentionsOwn) {
    const other = f.otherFirstNames.find((n) => n.length > 2 && n !== f.firstName && new RegExp(`\\b${escapeRe(n)}\\b`).test(t));
    if (other) out.push({ key: "name", text: `Mentions ${other}, not ${f.firstName}. Is this the right learner?` });
  }

  if (sameAsOthers >= 2) out.push({ key: "same", text: `Word for word the same as ${sameAsOthers} other learners' comments.` });
  return out;
}

function escapeRe(s: string) {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/**
 * A starting comment from the term's record: how the term went, the strongest subject, the one to work on, and a
 * line on welfare, attendance or exams where the record says something. Always for the teacher to read and edit.
 */
export function suggestFromFacts(f: CommentFacts): string {
  const n = f.firstName;
  const s = f.termTotal;
  if (s === null) return "";
  const parts: string[] = [];

  if (s >= 85) parts.push(`${n} has had an excellent term.`);
  else if (s >= 70) parts.push(`${n} has worked very well this term.`);
  else if (s >= 60) parts.push(`${n} has done well this term.`);
  else if (s >= 50) parts.push(`${n} has made fair progress this term.`);
  else parts.push(`${n} has found this term difficult and needs more support.`);

  // Subjects in words, not numbers: the marks are on the report card already.
  if (f.strongest && f.strongest.percent >= 75) parts.push(`${f.strongest.name} was a real strength.`);
  else if (f.strongest && f.strongest.percent >= 55) parts.push(`${n} did best in ${f.strongest.name}.`);
  if (f.weakest && f.weakest.name !== f.strongest?.name && f.weakest.percent < 65) parts.push(`More practice in ${f.weakest.name} will lift the results.`);

  // One line on conduct, the most important first.
  if (f.disciplineCount > 0) parts.push(`${n} must keep to the school rules next term.`);
  else if (f.welfareTrend === "falling") parts.push("Conduct and attitude slipped in the later weeks; let us work on this together.");
  else if (f.welfareTrend === "rising") parts.push("Conduct and attitude improved through the term.");
  else if (f.welfarePercent !== null && f.welfarePercent >= 85) parts.push(`${n} has been a good example in class.`);
  else if (f.welfareWeakest) parts.push(`${f.welfareWeakest} needs more attention.`);

  // One line on habits: attendance, then lateness, then exams against class work.
  if (f.attendance.absent >= 5) parts.push("Regular attendance will help; too many school days were missed.");
  else if (f.attendance.late >= 5) parts.push("Coming to school on time every day matters.");
  else if (f.examVsClassWork !== null && f.examVsClassWork <= -10) parts.push("Steady revision before exams will help, as exam marks were lower than class work.");
  else if (f.examVsClassWork !== null && f.examVsClassWork >= 10) parts.push("Exam marks were stronger than class work; the same effort in class each week will help.");

  if (s >= 70 && parts.length < 4) parts.push("Keep it up.");
  return parts.join(" ").slice(0, 600);
}

import type { SupabaseClient } from "@supabase/supabase-js";
import { fetchAllRows } from "@/lib/fetch-all";
import { firstOrNull } from "@/lib/relations";
import { termFilter, type ClassReport, type StudentReport } from "@/lib/term-report";
import type { CommentFacts } from "@/lib/comment-checks";

// The term's record for each learner, shown beside the comment boxes so the end-of-term comment matches what
// happened week by week. Everything comes from the report already built (scores, weekly welfare, attendance) plus
// two reads with the teacher's own access: discipline cases this term and the feedback teachers wrote on
// assignments. Nothing here widens access: a class teacher sees only the assignment feedback they could already
// read (database rules decide), and discipline cases are readable by all staff already.

export type DisciplineNote = { date: string; rule: string | null; description: string; severity: number };
export type FeedbackNote = { date: string | null; subject: string | null; title: string; feedback: string };

export type LearnerEvidence = {
  facts: CommentFacts;
  discipline: DisciplineNote[];
  feedback: FeedbackNote[];
};

const round1 = (n: number) => Math.round(n * 10) / 10;
const avg = (v: number[]) => (v.length ? v.reduce((a, b) => a + b, 0) / v.length : null);

/** Rising or falling when the second half of the counted weeks averages 5+ points away from the first half. */
function trendOf(values: number[]): CommentFacts["welfareTrend"] {
  if (values.length < 4) return null;
  const half = Math.floor(values.length / 2);
  const first = avg(values.slice(0, half))!;
  const last = avg(values.slice(values.length - half))!;
  if (last - first >= 5) return "rising";
  if (first - last >= 5) return "falling";
  return "steady";
}

function factsFor(report: ClassReport, r: StudentReport, otherFirstNames: string[]): CommentFacts {
  const weekNumber = new Map(report.weeks.map((w) => [w.start, w.number]));
  const weeks = r.weeklyWelfare.weeks
    .filter((w) => w.counted && w.percent !== null)
    .map((w) => ({ number: weekNumber.get(w.weekStart) ?? 0, percent: w.percent as number }))
    .sort((a, b) => a.number - b.number);

  const subjectById = new Map(report.subjects.map((s) => [s.id, s]));
  // Subjects with a score, best and weakest.
  const scored = r.subjects
    .map((s) => ({ name: subjectById.get(s.subjectId)?.name ?? "", percent: s.percent }))
    .filter((s): s is { name: string; percent: number } => s.percent !== null && !!s.name)
    .sort((a, b) => b.percent - a.percent);
  const strongest = scored.length >= 2 ? scored[0] : null;
  // Only a subject to work on when it is clearly below the best one.
  const lowest = scored.length >= 2 ? scored[scored.length - 1] : null;
  const weakest = strongest && lowest && strongest.percent - lowest.percent >= 5 ? lowest : null;

  // Class work (CA) against exam, as percentages, averaged over subjects that have both.
  const gaps: number[] = [];
  r.subjects.forEach((s) => {
    const cols = subjectById.get(s.subjectId)?.columns ?? [];
    let caGot = 0, caMax = 0, exGot = 0, exMax = 0;
    cols.forEach((c, j) => {
      const v = s.scores[j];
      if (v === null || v === undefined) return;
      if (c.group === "ca") {
        caGot += v;
        caMax += c.max;
      } else if (c.group === "exam") {
        exGot += v;
        exMax += c.max;
      }
    });
    if (caMax > 0 && exMax > 0) gaps.push((exGot / exMax) * 100 - (caGot / caMax) * 100);
  });
  const gap = avg(gaps);

  // The welfare area clearly below the others (teacher-rated and recorded criteria alike).
  const areas = r.welfare.items
    .filter((i) => i.points !== null && Number(i.criterion.max_points) > 0)
    .map((i) => ({ name: i.criterion.name, share: (i.points as number) / Number(i.criterion.max_points) }))
    .sort((a, b) => a.share - b.share);
  const welfareWeakest = areas.length >= 2 && areas[0].share < 0.6 && areas[1].share - areas[0].share >= 0.15 ? areas[0].name : null;

  return {
    firstName: r.student.first_name,
    termTotal: r.termTotal,
    termGrade: r.termGrade,
    academicAverage: r.academicAverage,
    welfarePercent: r.welfare.percent,
    welfareAward: r.welfareBadge,
    weeks,
    welfareTrend: trendOf(weeks.map((w) => w.percent)),
    welfareWeakest,
    strongest: strongest ? { name: strongest.name, percent: round1(strongest.percent) } : null,
    weakest: weakest ? { name: weakest.name, percent: round1(weakest.percent) } : null,
    examVsClassWork: gap === null ? null : round1(gap),
    attendance: r.attendance,
    disciplineCount: 0,
    otherFirstNames
  };
}

export async function loadCommentEvidence(client: SupabaseClient, report: ClassReport): Promise<Map<string, LearnerEvidence>> {
  const ids = report.students.map((r) => r.student.id);
  const out = new Map<string, LearnerEvidence>();
  if (!ids.length) return out;
  const firstNames = Array.from(new Set(report.students.map((r) => r.student.first_name).filter(Boolean)));

  const [discipline, feedback] = await Promise.all([
    fetchAllRows<{ student_id: string; occurred_at: string; description: string; severity: number; discipline_rules: unknown }>(() =>
      client
        .from("welfare_discipline_records")
        .select("student_id, occurred_at, description, severity, discipline_rules(name)")
        .in("student_id", ids)
        .or(termFilter(report.term.id, report.term, "occurred_at"))
        .order("occurred_at", { ascending: false })
    ).catch(() => []),
    fetchAllRows<{ student_id: string; feedback: string | null; marked_at: string | null; assignments: unknown }>(() =>
      client
        .from("assignment_submissions")
        .select("student_id, feedback, marked_at, assignments!inner(title, class_id, academic_term_id, subjects(name))")
        .in("student_id", ids)
        .not("feedback", "is", null)
        .eq("assignments.academic_term_id", report.term.id)
        .order("marked_at", { ascending: false })
    ).catch(() => [])
  ]);

  for (const r of report.students) {
    out.set(r.student.id, {
      facts: factsFor(
        report,
        r,
        firstNames.filter((n) => n !== r.student.first_name)
      ),
      discipline: [],
      feedback: []
    });
  }
  for (const d of discipline) {
    const e = out.get(d.student_id);
    if (!e) continue;
    const rule = firstOrNull(d.discipline_rules as { name: string } | { name: string }[] | null);
    e.discipline.push({ date: d.occurred_at, rule: rule?.name ?? null, description: d.description, severity: Number(d.severity ?? 1) });
    e.facts.disciplineCount += 1;
  }
  for (const f of feedback) {
    const e = out.get(f.student_id);
    const text = f.feedback?.trim();
    if (!e || !text || e.feedback.length >= 3) continue;
    const a = firstOrNull(f.assignments as { title: string; subjects: { name: string } | { name: string }[] | null } | null);
    e.feedback.push({ date: f.marked_at, subject: firstOrNull(a?.subjects ?? null)?.name ?? null, title: a?.title ?? "Assignment", feedback: text });
  }
  return out;
}

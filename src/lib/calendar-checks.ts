// Problems in the academic calendar that quietly break results: a term whose dates run backwards, a term outside its
// session's dates, or a term named for one session but filed under another. Report cards, welfare weeks and "next term
// begins" all read these dates, so admins are warned on the dashboard and on Academic years & terms (where they fix it).

export type CalendarYear = { id: string; name: string; starts_on: string | null; ends_on: string | null };
export type CalendarTerm = { id: string; academic_year_id: string; name: string; starts_on: string | null; ends_on: string | null };
export type CalendarProblem = { id: string; kind: "year" | "term"; label: string; problems: string[] };

const SESSION = /(\d{4})\s*[/-]\s*(\d{4})/;

function day(d: string) {
  return new Date(`${d}T00:00:00Z`).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" });
}

export function calendarProblems(years: CalendarYear[], terms: CalendarTerm[]): CalendarProblem[] {
  const out: CalendarProblem[] = [];
  const yearById = new Map(years.map((y) => [y.id, y] as const));

  for (const y of years) {
    const p: string[] = [];
    if (y.starts_on && y.ends_on && y.ends_on < y.starts_on) p.push(`ends (${day(y.ends_on)}) before it starts (${day(y.starts_on)})`);
    if (y.starts_on && y.ends_on && Date.parse(y.ends_on) - Date.parse(y.starts_on) > 366 * 86400000) {
      p.push(`runs for more than a year (${day(y.starts_on)} to ${day(y.ends_on)})`);
    }
    if (p.length) out.push({ id: y.id, kind: "year", label: `Session “${y.name}”`, problems: p });
  }

  for (const t of terms) {
    const y = yearById.get(t.academic_year_id);
    const p: string[] = [];
    if (!t.starts_on || !t.ends_on) p.push("has no start or end date");
    if (t.starts_on && t.ends_on && t.ends_on < t.starts_on) p.push(`ends (${day(t.ends_on)}) before it starts (${day(t.starts_on)})`);
    if (y?.starts_on && y.ends_on && t.starts_on && t.ends_on && y.starts_on <= y.ends_on && (t.starts_on < y.starts_on || t.ends_on > y.ends_on)) {
      p.push(`runs outside its session's dates (${day(y.starts_on)} to ${day(y.ends_on)})`);
    }
    const tSession = t.name.match(SESSION);
    const ySession = y?.name.match(SESSION);
    if (tSession && ySession && (tSession[1] !== ySession[1] || tSession[2] !== ySession[2])) {
      p.push(`is named for ${tSession[1]}/${tSession[2]} but filed under the ${ySession[1]}/${ySession[2]} session`);
    }
    if (p.length) out.push({ id: t.id, kind: "term", label: `“${t.name}” (${y?.name ?? "no session"})`, problems: p });
  }
  return out;
}

import type { LearnerEvidence } from "@/lib/comment-evidence";
import { cn } from "@/lib/cn";
import { formatLagosDate } from "@/lib/lagos-dates";

// Day and month only: the term is already on the page.
const fmtDate = (iso: string | null) => formatLagosDate(iso).replace(/ \d{4}$/, "");

function barTone(p: number) {
  if (p >= 75) return "bg-brand-green-500";
  if (p >= 60) return "bg-brand-gold-400";
  return "bg-rose-400";
}

/** The learner's term at a glance, beside their comment boxes: welfare week by week, subjects, attendance, discipline, feedback. */
export default function TermRecord({ e }: { e: LearnerEvidence }) {
  const f = e.facts;
  const low = f.weeks.filter((w) => w.percent < 60);
  const trendText =
    f.welfareTrend === "rising" ? "Rising" : f.welfareTrend === "falling" ? "Falling" : f.welfareTrend === "steady" ? "Steady" : null;

  return (
    <div className="space-y-2.5 text-xs text-slate-600">
      <div>
        <div className="flex items-baseline justify-between gap-2">
          <span className="font-semibold text-slate-700">Welfare by week</span>
          <span>
            {f.welfarePercent ?? "—"}
            {f.welfareAward ? ` · ${f.welfareAward}` : ""}
            {trendText ? ` · ${trendText}` : ""}
          </span>
        </div>
        {f.weeks.length ? (
          <div
            className="mt-1 flex h-8 items-end gap-0.5"
            role="img"
            aria-label={`Weekly welfare: ${f.weeks.map((w) => `week ${w.number} ${w.percent}`).join(", ")}`}
          >
            {f.weeks.map((w) => (
              <div key={w.number} className="flex h-full flex-1 items-end" title={`Week ${w.number}: ${w.percent}`}>
                <div className={cn("w-full rounded-sm", barTone(w.percent))} style={{ height: `${Math.max(8, w.percent)}%` }} />
              </div>
            ))}
          </div>
        ) : (
          <div className="text-slate-400">No weeks scored yet</div>
        )}
        {low.length ? <div className="mt-0.5 text-rose-700">Low: {low.map((w) => `wk ${w.number} (${w.percent})`).join(", ")}</div> : null}
        {f.welfareWeakest ? <div>Weakest area: {f.welfareWeakest}</div> : null}
      </div>

      <div>
        <span className="font-semibold text-slate-700">Subjects</span>
        <div>
          {f.strongest ? (
            <>
              Best: {f.strongest.name} {f.strongest.percent}
            </>
          ) : (
            "Not enough scores yet"
          )}
          {f.weakest && f.weakest.name !== f.strongest?.name ? (
            <>
              {" · "}To work on: {f.weakest.name} {f.weakest.percent}
            </>
          ) : null}
        </div>
        {f.examVsClassWork !== null && Math.abs(f.examVsClassWork) >= 10 ? (
          <div className={f.examVsClassWork < 0 ? "text-rose-700" : "text-brand-green-700"}>
            Exams {f.examVsClassWork < 0 ? "below" : "above"} class work by {Math.abs(Math.round(f.examVsClassWork))} points
          </div>
        ) : null}
      </div>

      <div>
        <span className="font-semibold text-slate-700">Attendance</span>{" "}
        {f.attendance.present} present · {f.attendance.late} late · {f.attendance.absent} absent
      </div>

      <div>
        <span className="font-semibold text-slate-700">Discipline</span>{" "}
        {e.discipline.length ? (
          <ul className="mt-0.5 space-y-0.5">
            {e.discipline.slice(0, 3).map((d, i) => (
              <li key={i} className="text-rose-700">
                {fmtDate(d.date)}: {d.rule ?? d.description}
              </li>
            ))}
            {e.discipline.length > 3 ? <li>and {e.discipline.length - 3} more</li> : null}
          </ul>
        ) : (
          "None this term"
        )}
      </div>

      {e.feedback.length ? (
        <div>
          <span className="font-semibold text-slate-700">Teachers&rsquo; feedback</span>
          <ul className="mt-0.5 space-y-1">
            {e.feedback.map((n, i) => (
              <li key={i}>
                <span className="text-slate-500">{n.subject ?? n.title}:</span> &ldquo;{n.feedback.length > 120 ? `${n.feedback.slice(0, 117)}…` : n.feedback}&rdquo;
              </li>
            ))}
          </ul>
        </div>
      ) : null}
    </div>
  );
}

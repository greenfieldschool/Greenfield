// Words for moving exams, lock settings, setting attempts aside, letting learners back in and re-marking
// (docs/migrations/20261130_exam_resilience.sql). The codes match the database's *_reason_label() functions.

export const MOVE_REASONS = {
  power_cut: "Power cut",
  network: "Internet or network problem",
  clash: "Clash with another exam or event",
  not_ready: "Room, computers or paper not ready",
  school_closed: "School closed or the day changed",
  other: "Another reason (say why)"
} as const;
export type MoveReason = keyof typeof MOVE_REASONS;

/** Reasons for setting an attempt aside or letting a learner back in after they handed in. */
export const ATTEMPT_REASONS = {
  technical: "Power, network or device failure",
  answers_lost: "Answers were lost",
  wrong_paper: "Sat the wrong paper or session",
  illness: "Illness or emergency during the exam",
  other: "Another reason (say why)"
} as const;
export type AttemptReason = keyof typeof ATTEMPT_REASONS;

export const LOCK_CHANGE_REASONS = {
  unstable: "Power or network unstable",
  conditions: "Different conditions for this sitting",
  usual: "Back to the school's usual rule",
  other: "Another reason (say why)"
} as const;
export type LockChangeReason = keyof typeof LOCK_CHANGE_REASONS;

export const REMARK_REASONS = {
  answers_lost: "Checking after lost answers",
  answer_key: "A correct answer was fixed",
  manual_marking: "After marking written answers",
  other: "Another reason (say why)"
} as const;
export type RemarkReason = keyof typeof REMARK_REASONS;

/** Choices for "Lock after leaving the page". 10 seconds is the school's usual rule (24 Nov 2026). */
export const AWAY_CHOICES: Array<{ value: string; label: string }> = [
  { value: "off", label: "Never (record it, clock keeps running)" },
  { value: "5", label: "5 seconds" },
  { value: "10", label: "10 seconds (school's usual rule)" },
  { value: "15", label: "15 seconds" },
  { value: "20", label: "20 seconds" },
  { value: "30", label: "30 seconds" },
  { value: "60", label: "1 minute" },
  { value: "120", label: "2 minutes" },
  { value: "300", label: "5 minutes" }
];

export type LockSettings = { lock_away_seconds: number | null; lock_on_cutoff: boolean };
export const USUAL_LOCK: LockSettings = { lock_away_seconds: 10, lock_on_cutoff: true };

function seconds(n: number) {
  if (n % 60 === 0) return n === 60 ? "1 minute" : `${n / 60} minutes`;
  return `${n} seconds`;
}

/** "Locks after 10 seconds away from the page" / "Never locks for leaving the page". */
export function awayRule(away: number | null | undefined) {
  return away === null || away === undefined ? "Leaving the page is recorded but never locks; the clock keeps running" : `Locks after ${seconds(away)} away from the page`;
}

export function cutoffRule(lockOnCutoff: boolean | null | undefined) {
  return lockOnCutoff === false
    ? "A power cut or lost connection is recorded and the learner carries on by themselves; the time cut off isn't counted"
    : "A power cut or lost connection locks the exam until the supervisor unlocks it; the time cut off isn't counted";
}

/** Short form for the exam room line: "Lock: 10 s away · cut-offs lock". */
export function lockSummary(s: LockSettings) {
  const away = s.lock_away_seconds === null ? "leaving never locks" : `locks after ${seconds(s.lock_away_seconds)} away`;
  return `${away} · cut-offs ${s.lock_on_cutoff ? "lock" : "don't lock"}`;
}

/** Plain message for a database error from these functions, or a hint that the 30 Nov 2026 update is missing. */
export function resilienceError(message: string) {
  if (/could not find the function|does not exist|schema cache/i.test(message)) {
    return "This needs the 30 November 2026 database update (20261130_exam_resilience.sql). Ask an admin to run it.";
  }
  return message.replace(/^.*?exception:\s*/i, "");
}

/** Words for the exam record (exam_malpractice_events) on staff pages. */
export function examEventLabel(type: string, data: Record<string, unknown> | null) {
  const d = data ?? {};
  const by = typeof d.by_name === "string" ? ` by ${d.by_name}` : "";
  switch (type) {
    case "start":
      return "Started";
    case "left_page":
      return "Left the exam page";
    case "back":
      return `Came back after ${Number(d.seconds_away ?? 0)} seconds`;
    case "lock":
      return d.reason === "interrupted"
        ? `Locked: cut off for ${Number(d.seconds_away ?? 0)} seconds`
        : d.reason === "rescheduled"
          ? "Paused: the exam was moved"
          : `Locked: away ${Number(d.seconds_away ?? 0)} seconds`;
    case "interrupted":
      return `Cut off for ${Number(d.seconds_away ?? 0)} seconds (carried on, cut-off lock off)`;
    case "unlock":
    case "bulk_unlock":
      return "Unlocked";
    case "extra_time":
      return `${Number(d.minutes ?? 0)} extra minutes`;
    case "submit":
      return "Handed in by the learner";
    case "time_up":
      return "Time ran out";
    case "handed_in_by_school":
      return d.reason === "set_aside" ? "Handed in by the school (set aside)" : "Handed in by the school";
    case "reopened":
      return `Let back in${by}${d.minutes ? ` with ${Number(d.minutes)} extra minutes` : ""}`;
    case "set_aside":
      return `Set aside${by}`;
    case "remarked":
      return `Marked again${by}`;
    case "marks_edited":
      return `Marks typed in${by}`;
    case "answer_marked":
      return `Written answer marked${by}`;
    case "lock_settings_changed":
      return `Lock settings changed${by}`;
    default:
      return type.replace(/_/g, " ");
  }
}

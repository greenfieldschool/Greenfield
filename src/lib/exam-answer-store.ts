// Keeps a learner's exam answers on their device (localStorage) the moment they choose or type them, so a power cut,
// a lost connection or a reload never loses them. ExamAnswersClient sends them to the school in batches in the
// background (exam_save_answers, 20261130_exam_resilience.sql); each answer carries a version number ("rev") and the
// school keeps only the newest version, so a late or repeated batch can't overwrite a newer answer.
//
// Privacy: the key is the attempt's random id (no name or admission number), the copy is deleted once the exam is
// handed in, and copies older than 3 days are deleted when any exam page opens (lab computers are shared).

export type StoredAnswer = {
  /** The answer, as saved to the school: { value: string } or null. */
  a: unknown;
  /** Version of this answer on the device. */
  r: number;
  /** Newest version the school has confirmed (0 = none yet). Saved when s >= r. */
  s: number;
};

type Store = { v: 1; t: number; answers: Record<string, StoredAnswer> };

const PREFIX = "gf-exam:v1:";
const MAX_AGE_MS = 3 * 24 * 60 * 60 * 1000;

function storage(): Storage | null {
  try {
    return typeof window !== "undefined" ? window.localStorage : null;
  } catch {
    return null; // private mode or blocked: answers still live in memory and are sent as usual
  }
}

export function readStore(attemptId: string): Store {
  const empty: Store = { v: 1, t: Date.now(), answers: {} };
  const ls = storage();
  if (!ls) return empty;
  try {
    const raw = ls.getItem(PREFIX + attemptId);
    if (!raw) return empty;
    const parsed = JSON.parse(raw) as Store;
    return parsed && parsed.v === 1 && parsed.answers && typeof parsed.answers === "object" ? parsed : empty;
  } catch {
    return empty;
  }
}

/** Returns false when the device couldn't keep the copy (storage full or blocked). */
export function writeStore(attemptId: string, store: Store): boolean {
  const ls = storage();
  if (!ls) return false;
  try {
    ls.setItem(PREFIX + attemptId, JSON.stringify({ ...store, t: Date.now() }));
    return true;
  } catch {
    return false;
  }
}

export function clearStore(attemptId: string) {
  try {
    storage()?.removeItem(PREFIX + attemptId);
  } catch {
    // nothing to do
  }
}

/** Deletes copies from old exams (handed in elsewhere, or older than 3 days). */
export function purgeOldStores(keepAttemptId?: string) {
  const ls = storage();
  if (!ls) return;
  try {
    const old: string[] = [];
    for (let i = 0; i < ls.length; i += 1) {
      const key = ls.key(i);
      if (!key || !key.startsWith(PREFIX) || key === PREFIX + keepAttemptId) continue;
      try {
        const t = (JSON.parse(ls.getItem(key) ?? "{}") as { t?: number }).t ?? 0;
        if (Date.now() - t > MAX_AGE_MS) old.push(key);
      } catch {
        old.push(key);
      }
    }
    old.forEach((k) => ls.removeItem(k));
  } catch {
    // nothing to do
  }
}

/** A version number that always goes up, even if the device clock is wrong or two changes land in one millisecond. */
export function nextRev(previous: number) {
  return Math.max(Date.now(), previous + 1);
}

export function isPending(x: StoredAnswer | undefined) {
  return !!x && x.r > x.s;
}

// The exam timer (ExamGuardClient) sends any answers still on the device before it checks in, so the school never
// hands an exam in (time up) while answers are waiting to be sent.
const flushers = new Map<string, () => Promise<void>>();

export function registerFlusher(attemptId: string, fn: () => Promise<void>) {
  flushers.set(attemptId, fn);
  return () => {
    if (flushers.get(attemptId) === fn) flushers.delete(attemptId);
  };
}

export async function flushAnswers(attemptId: string, timeoutMs = 4000) {
  const fn = flushers.get(attemptId);
  if (!fn) return;
  await Promise.race([fn().catch(() => undefined), new Promise((r) => setTimeout(r, timeoutMs))]);
}

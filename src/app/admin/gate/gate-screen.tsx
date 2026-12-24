"use client";

import { useCallback, useEffect, useRef, useState, useTransition } from "react";
import { CheckCircle2, LocateFixed, LogIn, LogOut, MapPinOff, RotateCcw, Search, TabletSmartphone, UserRound } from "lucide-react";
import { buttonClasses } from "@/components/ui/button";
import { Badge } from "@/components/ui/badge";
import { cn } from "@/lib/cn";
import { MAX_ACCURACY_M, bestPosition } from "@/lib/best-position";
import {
  COLLECTED_LABEL,
  IN_STATUS,
  OUT_STATUS,
  clockLabel,
  closingFor,
  mustBeCollected,
  timeLabel,
  type ApprovedGateDevice,
  type CollectedKind,
  type GateSettings
} from "@/lib/learner-gate";
import { approveThisDevice, findLearners, recentTaps, signLearner, undoTap, type GateMatch, type GateTap } from "./actions";

// The gate device stays in one place, so one sharp reading is kept and reused for two minutes instead of asking the
// phone again for every learner (which takes a few seconds each time). The database still checks every reading.
const READING_FRESH_MS = 2 * 60 * 1000;

type Reading = { lat: number; lng: number; accuracy: number; at: number };
type LocState = { kind: "checking" } | { kind: "ok"; reading: Reading } | { kind: "problem"; text: string };

function lagosNow(): { date: string; time: string } {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Lagos",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hour12: false
  }).formatToParts(new Date());
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? "";
  return { date: `${get("year")}-${get("month")}-${get("day")}`, time: `${get("hour")}:${get("minute")}` };
}

const t5 = (t: string) => t.slice(0, 5);

function initials(name: string) {
  return name
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((w) => w[0]?.toUpperCase())
    .join("");
}

export function GateScreen({
  settings,
  operatorName,
  device: approved,
  switchedOff = false
}: {
  settings: GateSettings;
  operatorName: string;
  device: ApprovedGateDevice | null;
  switchedOff?: boolean;
}) {
  const [device, setDevice] = useState<ApprovedGateDevice | null>(approved);
  const [loc, setLoc] = useState<LocState>({ kind: "checking" });
  const [code, setCode] = useState("");
  const [matches, setMatches] = useState<GateMatch[] | null>(null);
  const [picked, setPicked] = useState<GateMatch | null>(null);
  const [error, setError] = useState("");
  const [done, setDone] = useState<{ text: string; tone: "green" | "gold" | "red" } | null>(null);
  const [taps, setTaps] = useState<GateTap[]>([]);
  const [pending, startTransition] = useTransition();
  const input = useRef<HTMLInputElement>(null);
  const readingRef = useRef<Reading | null>(null);

  // The approved gate device has its own limit; every other device keeps the school's 50 m.
  const locate = useCallback(async (): Promise<Reading | null> => {
    setLoc({ kind: "checking" });
    try {
      const pos = await bestPosition({ goodEnoughM: device ? MAX_ACCURACY_M : 20, maxWaitMs: 8000 });
      const metres = Math.round(pos.coords.accuracy);
      if (device && metres > device.maxAccuracyM) {
        setLoc({
          kind: "problem",
          text: `This device can only tell where it is to within ${metres} m; its limit is ${device.maxAccuracyM} m. Check Wi-Fi is on, move it near a window and try again. If it keeps happening, tell an admin the ${metres} m.`
        });
        return null;
      }
      if (!device && pos.coords.accuracy > MAX_ACCURACY_M) {
        setLoc({
          kind: "problem",
          text: `This phone can only tell where it is to within ${Math.round(pos.coords.accuracy)} m; the school needs ${MAX_ACCURACY_M} m or better. Turn on precise location (GPS) and try again.`
        });
        return null;
      }
      const r = { lat: pos.coords.latitude, lng: pos.coords.longitude, accuracy: Math.round(pos.coords.accuracy), at: Date.now() };
      readingRef.current = r;
      setLoc({ kind: "ok", reading: r });
      return r;
    } catch (e) {
      const c = (e as { code?: number })?.code;
      setLoc({
        kind: "problem",
        text:
          c === 1
            ? "Location is blocked for this website. Allow location for greenfieldschool.ng in the phone's settings, then try again."
            : "The phone couldn't find its location. Turn on location (GPS) and try again."
      });
      return null;
    }
  }, [device]);

  const freshReading = useCallback(async () => {
    const r = readingRef.current;
    if (r && Date.now() - r.at < READING_FRESH_MS) return r;
    return locate();
  }, [locate]);

  const refreshTaps = useCallback(() => {
    recentTaps().then(setTaps).catch(() => {});
  }, []);

  useEffect(() => {
    locate();
    refreshTaps();
    input.current?.focus();
  }, [locate, refreshTaps]);

  function reset(keepDone = true) {
    setCode("");
    setMatches(null);
    setPicked(null);
    setError("");
    if (!keepDone) setDone(null);
    setTimeout(() => input.current?.focus(), 0);
  }

  function search(e?: React.FormEvent) {
    e?.preventDefault();
    const c = code.trim();
    if (!c) {
      setError("Type the last 3 digits of the admission number.");
      return;
    }
    setError("");
    setDone(null);
    startTransition(async () => {
      const res = await findLearners(c);
      if (!res.ok) {
        setError(res.error);
        setMatches(null);
        setPicked(null);
        return;
      }
      setMatches(res.matches);
      setPicked(res.matches.length === 1 ? res.matches[0] : null);
      if (res.matches.length === 0) setError(`No learner on the roll has a number ending in ${c}. Check the number with the learner.`);
    });
  }

  async function submit(input2: { action: "in" | "out"; reason: string; kind: CollectedKind | ""; by: string }) {
    if (!picked) return;
    setError("");
    const r = await freshReading();
    if (!r) {
      setError("The location must be checked before signing anyone in or out.");
      return;
    }
    startTransition(async () => {
      const res = await signLearner({
        studentId: picked.student_id,
        action: input2.action,
        lat: r.lat,
        lng: r.lng,
        accuracy: r.accuracy,
        reason: input2.reason,
        collectedKind: input2.kind,
        collectedBy: input2.by
      });
      if (!res.ok) {
        setError(res.error);
        return;
      }
      const label = input2.action === "in" ? IN_STATUS[res.status] : OUT_STATUS[res.status];
      setDone({
        text: `${res.name} signed ${input2.action} at ${clockLabel(res.at)}${label ? ` · ${label.label}` : ""}`,
        tone: label?.tone === "red" ? "red" : label?.tone === "gold" ? "gold" : "green"
      });
      reset();
      refreshTaps();
    });
  }

  const now = lagosNow();
  const isFriday = new Date(`${now.date}T12:00:00Z`).getUTCDay() === 5;

  return (
    <div className="mx-auto max-w-xl space-y-4">
      <LocationChip loc={loc} device={device} onRetry={() => locate()} />
      {switchedOff && !device ? (
        <p className="rounded-2xl border border-brand-gold-200 bg-brand-gold-50 px-4 py-2.5 text-sm text-brand-gold-900">
          This is no longer the approved gate device, so it needs a location within {MAX_ACCURACY_M} m like any other. An admin can give you a new code.
        </p>
      ) : null}

      <p className="text-sm text-slate-600">
        On time until <strong>{timeLabel(settings.arrive_by)}</strong> · gate closes <strong>{timeLabel(settings.gate_closes)}</strong> · closing today{" "}
        <strong>
          {isFriday
            ? `${timeLabel(settings.close_friday)} (Friday)`
            : t5(settings.close_primary) === t5(settings.close_secondary)
              ? `creche ${timeLabel(settings.close_creche)}, others ${timeLabel(settings.close_primary)}`
              : `creche ${timeLabel(settings.close_creche)}, primary ${timeLabel(settings.close_primary)}, secondary ${timeLabel(settings.close_secondary)}`}
        </strong>
      </p>

      <form onSubmit={search} className="rounded-2xl border border-slate-200 bg-white p-4 shadow-card">
        <label htmlFor="gate-code" className="gf-label">
          Admission number (last 3 digits)
        </label>
        <div className="mt-1 flex gap-2">
          <input
            ref={input}
            id="gate-code"
            value={code}
            onChange={(e) => setCode(e.target.value.toUpperCase())}
            inputMode="text"
            autoComplete="off"
            autoCapitalize="characters"
            spellCheck={false}
            maxLength={20}
            placeholder="e.g. 123 or GRE123"
            className="gf-input flex-1 text-2xl font-semibold tracking-widest"
          />
          <button type="submit" className={buttonClasses({ size: "lg" })} disabled={pending}>
            <Search className="h-5 w-5" aria-hidden="true" />
            Find
          </button>
        </div>
        <p className="gf-hint mt-1">If two learners share the digits, type the whole number, e.g. GRE/2026/123.</p>
      </form>

      <div aria-live="polite">
        {done ? (
          <div
            className={cn(
              "flex items-center gap-2 rounded-2xl border px-4 py-3 text-base font-semibold",
              done.tone === "green" && "border-brand-green-200 bg-brand-green-50 text-brand-green-800",
              done.tone === "gold" && "border-amber-200 bg-amber-50 text-amber-900",
              done.tone === "red" && "border-rose-200 bg-rose-50 text-rose-900"
            )}
          >
            <CheckCircle2 className="h-5 w-5 shrink-0" aria-hidden="true" />
            {done.text}
          </div>
        ) : null}
        {error ? <div className="rounded-2xl border border-rose-200 bg-rose-50 px-4 py-3 text-sm font-medium text-rose-900">{error}</div> : null}
      </div>

      {matches && matches.length > 1 && !picked ? (
        <div className="space-y-2">
          <p className="text-sm font-semibold text-slate-700">{matches.length} learners match. Tap the one at the gate:</p>
          {matches.map((m) => (
            <button
              key={m.student_id}
              type="button"
              onClick={() => setPicked(m)}
              className="flex w-full items-center gap-3 rounded-2xl border border-slate-200 bg-white p-3 text-left shadow-card hover:border-brand-green-300"
            >
              <Photo m={m} size="sm" />
              <span className="min-w-0">
                <span className="block font-semibold text-slate-900">{m.name}</span>
                <span className="block text-sm text-slate-500">
                  {m.class_name ?? "No class"} · {m.admission_number}
                </span>
              </span>
            </button>
          ))}
        </div>
      ) : null}

      {picked ? (
        <LearnerPanel
          key={picked.student_id}
          m={picked}
          settings={settings}
          today={now.date}
          nowTime={now.time}
          pending={pending}
          onCancel={() => reset(false)}
          onSubmit={submit}
        />
      ) : null}

      <div className="rounded-2xl border border-slate-200 bg-white shadow-card">
        <div className="flex items-center justify-between border-b border-slate-100 px-4 py-3">
          <h2 className="text-sm font-semibold text-slate-900">Your last entries today</h2>
          <span className="text-xs text-slate-500">{operatorName}</span>
        </div>
        {taps.length === 0 ? (
          <p className="px-4 py-4 text-sm text-slate-500">Nothing yet today.</p>
        ) : (
          <ul className="divide-y divide-slate-100">
            {taps.map((t) => (
              <li key={`${t.log_id}-${t.action}`} className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm">
                <span className="min-w-0">
                  <span className="font-medium text-slate-900">{t.name}</span>{" "}
                  <span className="text-slate-500">
                    {t.class_name ? `${t.class_name} · ` : ""}
                    signed {t.action} {clockLabel(t.at)}
                  </span>
                </span>
                {t.can_undo ? (
                  <button
                    type="button"
                    className="gf-link inline-flex shrink-0 items-center gap-1 text-sm"
                    onClick={() =>
                      startTransition(async () => {
                        const res = await undoTap(t.log_id, t.action);
                        if (!res.ok) setError(res.error);
                        else setDone({ text: `Undone: ${t.name} is no longer signed ${t.action}.`, tone: "gold" });
                        refreshTaps();
                      })
                    }
                  >
                    <RotateCcw className="h-3.5 w-3.5" aria-hidden="true" />
                    Undo
                  </button>
                ) : null}
              </li>
            ))}
          </ul>
        )}
        <p className="border-t border-slate-100 px-4 py-2.5 text-xs text-slate-500">
          You can undo your own entry for 10 minutes. After that, an admin corrects it.
        </p>
      </div>

      {device ? null : (
        <ApproveDevice
          onApproved={(d) => {
            readingRef.current = null;
            setError("");
            setDone({ text: `This is now the gate device (${d.name}).`, tone: "green" });
            setDevice(d);
          }}
        />
      )}
    </div>
  );
}

/** Turns this device into the approved gate device with the code an admin made (Times & log). */
export function ApproveDevice({ onApproved }: { onApproved: (d: ApprovedGateDevice) => void }) {
  const [code, setCode] = useState("");
  const [error, setError] = useState("");
  const [pending, startTransition] = useTransition();
  return (
    <details className="rounded-2xl border border-slate-200 bg-white shadow-card">
      <summary className="cursor-pointer px-4 py-3 text-sm font-semibold text-slate-900">
        <TabletSmartphone className="mr-1.5 inline h-4 w-4 text-slate-500" aria-hidden="true" />
        Make this the gate device
      </summary>
      <form
        className="space-y-3 border-t border-slate-100 p-4"
        onSubmit={(e) => {
          e.preventDefault();
          setError("");
          startTransition(async () => {
            const res = await approveThisDevice(code);
            if (res.ok) onApproved(res.device);
            else setError(res.error);
          });
        }}
      >
        <p className="text-sm text-slate-600">
          Only for the device that stays at the security post. Ask an admin for the 8-digit code and type it here. It works for 15 minutes.
        </p>
        <div>
          <label htmlFor="gate-device-code" className="gf-label">
            Code from the admin
          </label>
          <input
            id="gate-device-code"
            value={code}
            onChange={(e) => setCode(e.target.value)}
            inputMode="numeric"
            autoComplete="off"
            maxLength={12}
            required
            placeholder="1234 5678"
            aria-describedby={error ? "gate-device-error" : undefined}
            className="gf-input mt-1 text-xl font-semibold tracking-widest"
          />
          {error ? (
            <p id="gate-device-error" role="alert" className="mt-1 text-sm font-medium text-rose-700">
              {error}
            </p>
          ) : null}
        </div>
        <button type="submit" className={buttonClasses({})} disabled={pending}>
          {pending ? "Checking…" : "Approve this device"}
        </button>
      </form>
    </details>
  );
}

export function LocationChip({ loc, device, onRetry }: { loc: LocState; device: ApprovedGateDevice | null; onRetry: () => void }) {
  if (loc.kind === "checking") {
    return (
      <div className="flex items-center gap-2 rounded-2xl border border-slate-200 bg-white px-4 py-2.5 text-sm text-slate-600">
        <LocateFixed className="h-4 w-4 animate-pulse" aria-hidden="true" />
        Checking this device is at the school (a few seconds)…
      </div>
    );
  }
  if (loc.kind === "ok") {
    return (
      <div className="flex items-center justify-between gap-2 rounded-2xl border border-brand-green-200 bg-brand-green-50 px-4 py-2.5 text-sm text-brand-green-800">
        <span className="flex items-center gap-2">
          <LocateFixed className="h-4 w-4" aria-hidden="true" />
          Location found (to within {loc.reading.accuracy} m)
          {device ? ` · ${device.name}, limit ${device.maxAccuracyM} m` : ""}
        </span>
        <button type="button" className="gf-link text-sm" onClick={onRetry}>
          Check again
        </button>
      </div>
    );
  }
  return (
    <div className="flex items-start justify-between gap-3 rounded-2xl border border-rose-200 bg-rose-50 px-4 py-3 text-sm text-rose-900" role="alert">
      <span className="flex items-start gap-2">
        <MapPinOff className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
        {loc.text}
      </span>
      <button type="button" className={buttonClasses({ variant: "secondary", size: "sm" })} onClick={onRetry}>
        Try again
      </button>
    </div>
  );
}

function Photo({ m, size }: { m: GateMatch; size: "sm" | "lg" }) {
  const cls = size === "lg" ? "h-24 w-24 text-2xl" : "h-12 w-12 text-sm";
  if (m.photo_url) {
    // eslint-disable-next-line @next/next/no-img-element
    return <img src={m.photo_url} alt={`Photo of ${m.name}`} className={cn(cls, "shrink-0 rounded-2xl object-cover ring-1 ring-slate-200")} />;
  }
  return (
    <span className={cn(cls, "inline-flex shrink-0 items-center justify-center rounded-2xl bg-slate-100 font-semibold text-slate-500")} aria-hidden="true">
      {initials(m.name) || <UserRound className="h-6 w-6" />}
    </span>
  );
}

export function LearnerPanel({
  m,
  settings,
  today,
  nowTime,
  pending,
  onCancel,
  onSubmit
}: {
  m: GateMatch;
  settings: GateSettings;
  today: string;
  nowTime: string;
  pending: boolean;
  onCancel: () => void;
  onSubmit: (x: { action: "in" | "out"; reason: string; kind: CollectedKind | ""; by: string }) => void;
}) {
  const signedIn = Boolean(m.signed_in_at);
  const signedOut = Boolean(m.signed_out_at);
  const close = t5(closingFor(settings, m.level, today));
  // Which button comes first: in the morning sign in, after midday sign out (or whichever is still open).
  const defaultAction: "in" | "out" = signedIn ? "out" : nowTime >= "12:00" ? "out" : "in";
  const [action, setAction] = useState<"in" | "out">(defaultAction);
  const [reason, setReason] = useState("");
  const [kind, setKind] = useState<CollectedKind | "">("");
  const [by, setBy] = useState("");
  const [guardianPick, setGuardianPick] = useState<number | null>(null);

  const afterGate = nowTime >= t5(settings.gate_closes);
  const late = nowTime > t5(settings.arrive_by);
  const early = nowTime < close;
  const needsReason = action === "in" ? afterGate : early || !signedIn;
  const mayGoAlone = !mustBeCollected(m.level);

  if (signedIn && signedOut) {
    return (
      <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-card">
        <Header m={m} />
        <p className="mt-3 text-sm text-slate-700">
          Already signed in at {clockLabel(m.signed_in_at)} and out at {clockLabel(m.signed_out_at)} today. If that&apos;s wrong, ask an admin to correct
          it.
        </p>
        <button type="button" className={cn(buttonClasses({ variant: "secondary" }), "mt-3")} onClick={onCancel}>
          Next learner
        </button>
      </div>
    );
  }

  function go(e: React.FormEvent) {
    e.preventDefault();
    onSubmit({ action, reason: reason.trim(), kind: action === "out" ? kind : "", by: by.trim() });
  }

  return (
    <form onSubmit={go} className="space-y-4 rounded-2xl border border-brand-green-200 bg-white p-4 shadow-card">
      <Header m={m} />

      {!signedIn && !signedOut ? (
        <div className="grid grid-cols-2 gap-2" role="radiogroup" aria-label="Sign in or out">
          {(["in", "out"] as const).map((a) => (
            <button
              key={a}
              type="button"
              role="radio"
              aria-checked={action === a}
              onClick={() => setAction(a)}
              className={cn(
                "rounded-xl border px-3 py-2 text-sm font-semibold",
                action === a ? "border-brand-green-600 bg-brand-green-50 text-brand-green-800" : "border-slate-200 text-slate-600"
              )}
            >
              {a === "in" ? "Arriving" : "Leaving"}
            </button>
          ))}
        </div>
      ) : null}

      {action === "in" ? (
        <p className="text-sm text-slate-600">
          {afterGate
            ? `The gate closed at ${timeLabel(settings.gate_closes)}. Write why the learner is late; they go to the front desk.`
            : late
              ? `After ${timeLabel(settings.arrive_by)}, so this is recorded as late.`
              : "On time."}
        </p>
      ) : (
        <fieldset className="space-y-2">
          <legend className="gf-label">Who is collecting {m.name.split(" ")[0]}?</legend>
          {m.guardians.map((g, i) => (
            <Choice
              key={`g-${i}`}
              checked={kind === "guardian" && guardianPick === i}
              onChange={() => {
                setKind("guardian");
                setGuardianPick(i);
                setBy(g.name);
              }}
              label={g.name}
              hint={g.relationship ? g.relationship[0].toUpperCase() + g.relationship.slice(1) : "Parent or guardian"}
            />
          ))}
          {(["named", "staff", ...(mayGoAlone ? (["alone"] as const) : [])] as const).map((k) => (
            <Choice
              key={k}
              checked={kind === k}
              onChange={() => {
                setKind(k);
                setGuardianPick(null);
                setBy("");
              }}
              label={k === "named" ? "Someone else the parent named in writing" : k === "alone" ? "Going home on their own" : COLLECTED_LABEL[k]}
            />
          ))}
          {!mayGoAlone ? <p className="gf-hint">Creche and primary learners must be collected by an adult on the family&apos;s list.</p> : null}
          {kind === "named" || kind === "staff" ? (
            <div>
              <label htmlFor="gate-by" className="gf-label">
                Their name
              </label>
              <input id="gate-by" value={by} onChange={(e) => setBy(e.target.value)} className="gf-input mt-1" maxLength={120} required autoComplete="off" />
              {kind === "named" ? <p className="gf-hint mt-1">Check the name against the list at the front desk before letting the learner go.</p> : null}
            </div>
          ) : null}
          <p className="text-sm text-slate-600">
            {!signedIn
              ? "This learner wasn't signed in this morning. Write why."
              : early
                ? `Closing time today is ${timeLabel(close)}, so this is recorded as leaving early. Write why.`
                : null}
          </p>
        </fieldset>
      )}

      {needsReason ? (
        <div>
          <label htmlFor="gate-reason" className="gf-label">
            Reason
          </label>
          <input
            id="gate-reason"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            className="gf-input mt-1"
            maxLength={300}
            required
            placeholder={action === "in" ? "e.g. hospital appointment" : "e.g. sick, collected by mother"}
            autoComplete="off"
          />
        </div>
      ) : null}

      <div className="flex flex-wrap gap-2">
        <button type="submit" className={buttonClasses({ size: "lg" })} disabled={pending || (action === "out" && !kind)}>
          {action === "in" ? <LogIn className="h-5 w-5" aria-hidden="true" /> : <LogOut className="h-5 w-5" aria-hidden="true" />}
          {pending ? "Saving…" : action === "in" ? "Sign in" : "Sign out"}
        </button>
        <button type="button" className={buttonClasses({ variant: "ghost", size: "lg" })} onClick={onCancel}>
          Cancel
        </button>
      </div>
    </form>
  );
}

function Header({ m }: { m: GateMatch }) {
  return (
    <div className="flex items-center gap-4">
      <Photo m={m} size="lg" />
      <div className="min-w-0">
        <p className="text-xl font-semibold text-slate-900">{m.name}</p>
        <p className="text-sm text-slate-600">
          {m.class_name ?? "No class"} · {m.admission_number}
        </p>
        <div className="mt-1 flex flex-wrap gap-1.5">
          {m.signed_in_at ? <Badge tone="green">In at {clockLabel(m.signed_in_at)}</Badge> : <Badge tone="slate">Not signed in yet</Badge>}
          {m.signed_out_at ? <Badge tone="blue">Out at {clockLabel(m.signed_out_at)}</Badge> : null}
        </div>
        <p className="mt-1 text-xs text-slate-500">
          {m.photo_url ? "Check the face matches the photo before you tap." : "No photo on file: ask the learner their name and class before you tap."}
        </p>
      </div>
    </div>
  );
}

function Choice({ checked, onChange, label, hint }: { checked: boolean; onChange: () => void; label: string; hint?: string }) {
  return (
    <label
      className={cn(
        "flex cursor-pointer items-center gap-3 rounded-xl border px-3 py-2.5 text-sm",
        checked ? "border-brand-green-600 bg-brand-green-50" : "border-slate-200 hover:border-slate-300"
      )}
    >
      <input type="radio" name="collected" checked={checked} onChange={onChange} className="h-4 w-4 accent-brand-green-700" />
      <span>
        <span className="font-medium text-slate-900">{label}</span>
        {hint ? <span className="block text-xs text-slate-500">{hint}</span> : null}
      </span>
    </label>
  );
}

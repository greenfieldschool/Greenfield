"use client";

import { useEffect, useRef, useState } from "react";
import { useFormStatus } from "react-dom";
import { LocateFixed, LogIn, LogOut, MapPinOff } from "lucide-react";
import { buttonClasses } from "@/components/ui/button";
import { cn } from "@/lib/cn";
import { signAction } from "./actions";
import { MAX_ACCURACY_M, bestPosition } from "@/lib/best-position";

type Props = {
  action: "in" | "out";
  /** Where to come back to after signing (the dashboard or the sign-in page). */
  returnTo: string;
  /** The school only accepts sign-ins at school: no "without location" button. */
  requireOnSite: boolean;
  /** "Sign out again" after an earlier sign-out. */
  again?: boolean;
  className?: string;
};

type Stage = "idle" | "locating" | "sending" | "problem";

/** Tells the button when the request it sent has finished (the page may come back with the same button). */
function SentWatcher({ onDone }: { onDone: () => void }) {
  const { pending } = useFormStatus();
  const was = useRef(false);
  useEffect(() => {
    if (was.current && !pending) onDone();
    was.current = pending;
  }, [pending, onDone]);
  return null;
}

// The phone is asked for its location once, when the button is pressed. The browser asks the person the first time.
export function SignButton({ action, returnTo, requireOnSite, again, className }: Props) {
  const form = useRef<HTMLFormElement>(null);
  const lat = useRef<HTMLInputElement>(null);
  const lng = useRef<HTMLInputElement>(null);
  const acc = useRef<HTMLInputElement>(null);
  const [stage, setStage] = useState<Stage>("idle");
  const [problem, setProblem] = useState("");

  const verb = action === "in" ? "Sign in" : again ? "Sign out again" : "Sign out";
  const Icon = action === "in" ? LogIn : LogOut;

  function send(withLocation: GeolocationPosition | null) {
    if (lat.current && lng.current && acc.current) {
      lat.current.value = withLocation ? String(withLocation.coords.latitude) : "";
      lng.current.value = withLocation ? String(withLocation.coords.longitude) : "";
      acc.current.value = withLocation ? String(Math.round(withLocation.coords.accuracy)) : "";
    }
    setStage("sending");
    form.current?.requestSubmit();
  }

  function start() {
    setProblem("");
    if (typeof navigator === "undefined" || !navigator.geolocation) {
      setStage("problem");
      setProblem("This browser can't share its location.");
      return;
    }
    setStage("locating");
    // Wait a few seconds for a sharp reading: the first one is often 100 m out.
    bestPosition()
      .then((pos) => {
        if (pos.coords.accuracy > MAX_ACCURACY_M) {
          setStage("problem");
          setProblem(
            `Your phone can only tell where you are to within ${Math.round(pos.coords.accuracy)} m; the school needs ${MAX_ACCURACY_M} m or better. Turn on "Precise location", step outside the building for a moment and try again.`
          );
          return;
        }
        send(pos);
      })
      .catch((err: { code?: number }) => {
        setStage("problem");
        if (err?.code === 1) {
          setProblem("Location is blocked for this website. Allow location for greenfieldschool.ng in your browser or phone settings, then try again.");
        } else if (err?.code === 3) {
          setProblem("Your location took too long to find. Step outside or near a window and try again.");
        } else {
          setProblem("Your location couldn't be found. Check that location is switched on, then try again.");
        }
      });
  }

  const busy = stage === "locating" || stage === "sending";

  return (
    <div className={cn("space-y-3", className)}>
      <form ref={form} action={signAction}>
        <SentWatcher onDone={() => setStage("idle")} />
        <input type="hidden" name="action" value={action} />
        <input type="hidden" name="return_to" value={returnTo} />
        <input ref={lat} type="hidden" name="lat" />
        <input ref={lng} type="hidden" name="lng" />
        <input ref={acc} type="hidden" name="accuracy" />
        <button
          type="button"
          onClick={start}
          disabled={busy}
          aria-busy={busy}
          className={buttonClasses({ variant: action === "in" ? "primary" : again ? "secondary" : "gold", size: "lg", className: "w-full sm:w-auto" })}
        >
          {stage === "locating" ? (
            <LocateFixed className="h-5 w-5 animate-pulse motion-reduce:animate-none" aria-hidden="true" />
          ) : (
            <Icon className="h-5 w-5" aria-hidden="true" />
          )}
          {stage === "locating" ? "Finding your location (a few seconds)…" : stage === "sending" ? (action === "in" ? "Signing in…" : "Signing out…") : verb}
        </button>
      </form>
      <div role="status" aria-live="polite">
        {stage === "problem" ? (
          <div className="rounded-xl border border-amber-200 bg-amber-50 px-4 py-3 text-sm text-amber-900">
            <p>{problem}</p>
            {requireOnSite ? (
              <p className="mt-1">
                You can only {action === "in" ? "sign in" : "sign out"} inside the school compound, with location switched on. Turn on location (and
                &quot;Precise location&quot; on your phone), step outside a building if you can, and try again. If it still won&apos;t work, ask an admin to
                record your time.
              </p>
            ) : (
              <button
                type="button"
                onClick={() => send(null)}
                className={buttonClasses({ variant: "secondary", size: "sm", className: "mt-2" })}
              >
                <MapPinOff className="h-4 w-4" aria-hidden="true" />
                {verb} without location
              </button>
            )}
            {!requireOnSite ? <p className="mt-2 text-xs text-amber-800">Admins will see that your location wasn&apos;t checked.</p> : null}
          </div>
        ) : null}
      </div>
    </div>
  );
}

"use client";

import { useState } from "react";
import { Footprints } from "lucide-react";
import { buttonClasses } from "@/components/ui/button";
import { MAX_ACCURACY_M, bestPosition, distanceM } from "@/lib/best-position";

type Spot = { distance: number; accuracy: number };

// Walk to the gate, the far corner of the grounds and the street outside, and press it at each: it says how far the
// spot is from the building and whether a sign-in there would be accepted. Nothing is saved.
export function CheckSpot({ latitude, longitude, radiusM }: { latitude: number; longitude: number; radiusM: number }) {
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState("");
  const [spots, setSpots] = useState<Spot[]>([]);

  function check() {
    setBusy(true);
    setMsg("");
    bestPosition()
      .then((pos) => {
        const d = Math.round(distanceM(latitude, longitude, pos.coords.latitude, pos.coords.longitude));
        const acc = Math.round(pos.coords.accuracy);
        setSpots((s) => [{ distance: d, accuracy: acc }, ...s].slice(0, 6));
        if (acc > MAX_ACCURACY_M) {
          setMsg(`This phone only knows where it is to within ${acc} m, so a sign-in here would be refused. Step outside and try again.`);
        } else {
          const inside = d <= radiusM + Math.min(acc, 20);
          setMsg(
            `You are ${d} m from the building (to within ${acc} m). A sign-in here would be ${inside ? "accepted" : "refused"} with the distance set at ${radiusM} m.`
          );
        }
      })
      .catch(() => setMsg("Your location couldn't be found. Allow location for this website and try again."))
      .finally(() => setBusy(false));
  }

  return (
    <div className="space-y-2 rounded-xl border border-slate-200 bg-slate-50 p-3">
      <div className="text-sm font-semibold text-slate-900">Check a spot</div>
      <p className="gf-hint">
        Walk to the gate and the far corner of the grounds and press this at each. Set the distance just beyond the furthest spot that is still inside
        the compound. Then step into the street outside: it should say &quot;refused&quot;. Nothing is saved.
      </p>
      <button type="button" onClick={check} disabled={busy} aria-busy={busy} className={buttonClasses({ variant: "secondary", size: "sm" })}>
        <Footprints className={busy ? "h-4 w-4 animate-pulse motion-reduce:animate-none" : "h-4 w-4"} aria-hidden="true" />
        {busy ? "Finding this spot (a few seconds)…" : "How far is this spot?"}
      </button>
      <p role="status" aria-live="polite" className="text-sm text-slate-700">
        {msg}
      </p>
      {spots.length > 1 ? (
        <p className="text-xs text-slate-500">
          Spots checked: {spots.map((s) => `${s.distance} m (±${s.accuracy})`).join(" · ")}
        </p>
      ) : null}
    </div>
  );
}

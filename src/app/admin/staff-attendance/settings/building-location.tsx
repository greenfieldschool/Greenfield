"use client";

import { useState } from "react";
import { ExternalLink, LocateFixed } from "lucide-react";
import { buttonClasses } from "@/components/ui/button";

/** Reads "6.4301, 3.4702", a Google Maps link with "@6.43,3.47" or "?q=6.43,3.47", or "6.4301 3.4702". */
function parsePlace(text: string): { lat: number; lng: number } | null {
  const m = /(-?\d{1,2}\.\d+)[,\s]+(-?\d{1,3}\.\d+)/.exec(text);
  if (!m) return null;
  const lat = Number(m[1]);
  const lng = Number(m[2]);
  return Math.abs(lat) <= 90 && Math.abs(lng) <= 180 ? { lat, lng } : null;
}

// The school building's position: stand at the building and press the button, or paste it from Google Maps.
export function BuildingLocation({ idPrefix, latitude, longitude }: { idPrefix: string; latitude?: number | null; longitude?: number | null }) {
  const [lat, setLat] = useState(latitude != null ? String(latitude) : "");
  const [lng, setLng] = useState(longitude != null ? String(longitude) : "");
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState(false);

  function locate() {
    if (!navigator.geolocation) {
      setMsg("This browser can't share its location. Paste the location from Google Maps instead.");
      return;
    }
    setBusy(true);
    setMsg("");
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        setBusy(false);
        setLat(pos.coords.latitude.toFixed(6));
        setLng(pos.coords.longitude.toFixed(6));
        const acc = Math.round(pos.coords.accuracy);
        setMsg(
          acc > 50
            ? `Found, but only to within ${acc} m. Step outside near the building's entrance and press it again for a better reading.`
            : `Found, to within ${acc} m. Check it on the map, then save.`
        );
      },
      () => {
        setBusy(false);
        setMsg("Your location couldn't be found. Allow location for this website, or paste it from Google Maps.");
      },
      { enableHighAccuracy: true, timeout: 20000, maximumAge: 0 }
    );
  }

  const ok = lat && lng && parsePlace(`${lat},${lng}`);

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-center gap-2">
        <button type="button" onClick={locate} disabled={busy} className={buttonClasses({ variant: "secondary" })}>
          <LocateFixed className={busy ? "h-4 w-4 animate-pulse motion-reduce:animate-none" : "h-4 w-4"} aria-hidden="true" />
          {busy ? "Finding the building…" : "Use my location here"}
        </button>
        {ok ? (
          <a href={`https://www.google.com/maps?q=${lat},${lng}`} target="_blank" rel="noreferrer" className="gf-link inline-flex items-center gap-1 text-sm">
            Check on the map <ExternalLink className="h-3.5 w-3.5" aria-hidden="true" />
          </a>
        ) : null}
      </div>
      <p className="gf-hint">Stand at the school building (the main entrance is best) when you press it.</p>
      <div>
        <label htmlFor={`${idPrefix}-paste`} className="gf-label">
          Or paste from Google Maps <span className="font-normal text-slate-400">(optional)</span>
        </label>
        <input
          id={`${idPrefix}-paste`}
          className="gf-input"
          placeholder="6.4302, 3.4701 or a Google Maps link"
          onChange={(e) => {
            const p = parsePlace(e.target.value);
            if (p) {
              setLat(p.lat.toFixed(6));
              setLng(p.lng.toFixed(6));
              setMsg("Location filled in from what you pasted.");
            }
          }}
        />
        <p className="gf-hint">In Google Maps, press and hold on the building; the numbers that appear are its location.</p>
      </div>
      <div className="grid grid-cols-2 gap-3">
        <div>
          <label htmlFor={`${idPrefix}-lat`} className="gf-label">
            Latitude
          </label>
          <input id={`${idPrefix}-lat`} name="latitude" value={lat} onChange={(e) => setLat(e.target.value)} inputMode="decimal" required className="gf-input font-mono" />
        </div>
        <div>
          <label htmlFor={`${idPrefix}-lng`} className="gf-label">
            Longitude
          </label>
          <input id={`${idPrefix}-lng`} name="longitude" value={lng} onChange={(e) => setLng(e.target.value)} inputMode="decimal" required className="gf-input font-mono" />
        </div>
      </div>
      <p role="status" aria-live="polite" className="text-sm text-slate-600">
        {msg}
      </p>
    </div>
  );
}

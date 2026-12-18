// A phone's first location reading is often rough (100 m or more), and it sharpens over a few seconds.
// Watch for a short while and keep the sharpest reading, stopping early once it is good enough.
// Used by staff sign-in, the learner gate register and the building "check this spot" tool.

/** The school accepts a reading only when the phone knows where it is to within this many metres. */
export const MAX_ACCURACY_M = 50;

export type BestPositionOptions = {
  /** Stop as soon as a reading is at least this sharp (metres). */
  goodEnoughM?: number;
  /** Give up waiting after this long and use the sharpest reading so far (ms). */
  maxWaitMs?: number;
};

export function bestPosition({ goodEnoughM = 20, maxWaitMs = 8000 }: BestPositionOptions = {}): Promise<GeolocationPosition> {
  return new Promise((resolve, reject) => {
    if (typeof navigator === "undefined" || !navigator.geolocation) {
      reject({ code: 0, message: "no geolocation" });
      return;
    }
    let best: GeolocationPosition | null = null;
    let done = false;
    let watchId: number | null = null;

    const finish = (err?: GeolocationPositionError) => {
      if (done) return;
      done = true;
      if (watchId !== null) navigator.geolocation.clearWatch(watchId);
      clearTimeout(timer);
      if (best) resolve(best);
      else reject(err ?? { code: 3, message: "timeout" });
    };

    const timer = setTimeout(() => finish(), maxWaitMs);

    watchId = navigator.geolocation.watchPosition(
      (pos) => {
        if (!best || pos.coords.accuracy < best.coords.accuracy) best = pos;
        if (pos.coords.accuracy <= goodEnoughM) finish();
      },
      (err) => {
        // Keep waiting on a slow first fix; stop at once when location is blocked.
        if (err.code === err.PERMISSION_DENIED || !best) finish(err);
      },
      { enableHighAccuracy: true, timeout: maxWaitMs, maximumAge: 0 }
    );
  });
}

/** Distance in metres between two points (haversine), the same formula the database uses. */
export function distanceM(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const r = 6371000;
  const toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * r * Math.asin(Math.sqrt(a));
}

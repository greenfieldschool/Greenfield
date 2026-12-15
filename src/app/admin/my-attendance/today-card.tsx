import Link from "next/link";
import { CalendarOff, Clock, MapPin } from "lucide-react";
import { Card, CardBody } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import {
  ABSENCE_REASON_LABEL,
  judgeDay,
  placeLabel,
  settingTimeLabel,
  timeLabel,
  type MyToday
} from "@/lib/staff-attendance";
import { SignButton } from "./sign-button";

// "Today" for the signed-in member of staff: where they stand, the one button they need, and the times that apply.
// Used at the top of the dashboard and on Sign in and out.
export function TodayCard({ t, returnTo, compact = false, isAdmin = false }: { t: MyToday; returnTo: string; compact?: boolean; isAdmin?: boolean }) {
  if (t.missing) {
    return compact ? null : (
      <Card>
        <CardBody className="text-sm text-slate-600">Staff sign-in needs a database update before it can be used. Ask the person who looks after the website to run it.</CardBody>
      </Card>
    );
  }
  const d = t.day;
  const v = d ? judgeDay(d, t.today) : null;
  // Since 15 Dec 2026 staff can only sign in and out inside the school compound (school policy), so there is never a
  // "without location" button. The database refuses it too (staff_sign).
  const requireOnSite = true;

  let headline: string;
  let badge: { tone: "green" | "gold" | "red" | "slate" | "blue"; text: string } | null = null;
  if (!d) {
    headline = t.closedReason
      ? `School is closed today (${t.closedReason}).`
      : t.absence
        ? `You're recorded as away today: ${ABSENCE_REASON_LABEL[t.absence.reason].toLowerCase()}.`
        : t.dueIn
          ? `You haven't signed in yet. Arrive by ${settingTimeLabel(t.dueIn)}.`
          : "Today isn't a school day, but you can still sign in if you're working.";
  } else if (!d.signed_out_at) {
    headline = `Signed in at ${timeLabel(d.signed_in_at)}.`;
    badge = v?.lateBy ? { tone: "gold", text: `Late by ${v.lateBy} min` } : d.due_in ? { tone: "green", text: "On time" } : null;
  } else {
    headline = `Signed out at ${timeLabel(d.signed_out_at)}. Signed in at ${timeLabel(d.signed_in_at)}.`;
    badge = v?.earlyBy ? { tone: "gold", text: `Left ${v.earlyBy} min early` } : { tone: "green", text: "Day complete" };
  }

  return (
    <Card className={d && !d.signed_out_at ? "border-brand-green-200" : undefined}>
      <CardBody className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="min-w-0 space-y-1.5">
          <div className="flex flex-wrap items-center gap-2">
            <h2 className="text-base font-semibold text-slate-900">{compact ? "Your sign-in today" : "Today"}</h2>
            {badge ? (
              <Badge tone={badge.tone} dot>
                {badge.text}
              </Badge>
            ) : null}
            {d?.corrected ? <Badge tone="slate">Changed by an admin</Badge> : null}
          </div>
          <p className="text-sm text-slate-700">{headline}</p>
          {d ? (
            <p className="flex items-start gap-1.5 text-xs text-slate-500">
              <MapPin className="mt-0.5 h-3.5 w-3.5 shrink-0" aria-hidden="true" />
              <span>
                {placeLabel(d.out_place ?? d.in_place, d.out_place ? d.out_distance_m : d.in_distance_m, t.siteName ?? undefined)}
              </span>
            </p>
          ) : null}
          {t.dueOut ? (
            <p className="flex items-center gap-1.5 text-xs text-slate-500">
              <Clock className="h-3.5 w-3.5" aria-hidden="true" />
              Arrive by {settingTimeLabel(t.dueIn)} · closing time today {settingTimeLabel(t.dueOut)}
            </p>
          ) : null}
          {!t.hasSite ? (
            <p className="flex items-start gap-1.5 text-xs text-amber-800">
              <CalendarOff className="mt-0.5 h-3.5 w-3.5 shrink-0" aria-hidden="true" />
              <span>
                The school building&apos;s location hasn&apos;t been set yet, so locations aren&apos;t checked.
                {isAdmin ? (
                  <>
                    {" "}
                    <Link href="/admin/staff-attendance/settings" className="gf-link">
                      Set it now
                    </Link>
                  </>
                ) : null}
              </span>
            </p>
          ) : null}
        </div>
        <div className="shrink-0 sm:w-56 sm:text-right">
          {!d ? (
            <SignButton key="in" action="in" returnTo={returnTo} requireOnSite={requireOnSite} />
          ) : !d.signed_out_at ? (
            <SignButton key="out" action="out" returnTo={returnTo} requireOnSite={requireOnSite} />
          ) : (
            <SignButton key={`again-${d.signed_out_at}`} action="out" again returnTo={returnTo} requireOnSite={requireOnSite} />
          )}
        </div>
      </CardBody>
    </Card>
  );
}

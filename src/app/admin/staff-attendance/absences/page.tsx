import { CalendarOff, FileCheck2 } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { EmptyState } from "@/components/ui/empty-state";
import SubmitButton from "@/components/submit-button";
import UrlToast from "@/components/url-toast";
import { PolicyExcerpt } from "@/components/policies/policy-view";
import { LEARN } from "@/lib/learn-guides";
import { formatLagosDate } from "@/lib/lagos-dates";
import { ABSENCE_REASON_LABEL, addDays, dayLabel, lagosToday, loadAttendanceData, type AbsenceReason } from "@/lib/staff-attendance";
import { recordAbsence, setClosedDay, withdrawAbsence } from "../actions";
import { MissingUpdate, StaffAttendanceTabs } from "../tabs";

const HERE = "/admin/staff-attendance/absences";

export default async function StaffAbsencesPage({
  searchParams
}: {
  searchParams?: Promise<Record<string, string | string[] | undefined>>;
}) {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const sp = (await searchParams) ?? {};
  const today = lagosToday();
  const preUser = typeof sp.user === "string" ? sp.user : "";
  const preFrom = typeof sp.from === "string" && /^\d{4}-\d{2}-\d{2}$/.test(sp.from) ? sp.from : today;
  // Absences from three months back to six months ahead; closed days from a month back.
  const data = await loadAttendanceData(supabase, addDays(today, -92), addDays(today, 183));
  const absences = data.absences;
  const active = absences.filter((a) => !a.withdrawn_at);
  const withdrawn = absences.filter((a) => a.withdrawn_at);
  const closed = data.closedDays.filter((c) => c.day >= addDays(today, -31));

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        eyebrow="Staff"
        title="Absences and closed days"
        description="Record when a member of staff is away with a reason, and the days the school is closed. Neither counts as an absence."
        learn={LEARN.staffAttendance}
      />
      <StaffAttendanceTabs active="absences" />
      {data.missing ? <MissingUpdate /> : null}

      <div className="grid gap-6 xl:grid-cols-2">
        <Card>
          <CardHeader title="Record an absence" description="Sick, permission, official duty, leave or training. Say whether they gave a document (a doctor's note, a letter)." />
          <CardBody>
            <form action={recordAbsence} className="space-y-4">
              <input type="hidden" name="return_to" value={HERE} />
              <div>
                <label htmlFor="abs-user" className="gf-label">
                  Member of staff
                </label>
                <select id="abs-user" name="user_id" required defaultValue={preUser} className="gf-select">
                  <option value="" disabled>
                    Choose…
                  </option>
                  {data.people.map((p) => (
                    <option key={p.id} value={p.id}>
                      {p.name}
                    </option>
                  ))}
                </select>
              </div>
              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label htmlFor="abs-from" className="gf-label">
                    First day
                  </label>
                  <input id="abs-from" type="date" name="from" required defaultValue={preFrom} className="gf-input" />
                </div>
                <div>
                  <label htmlFor="abs-to" className="gf-label">
                    Last day
                  </label>
                  <input id="abs-to" type="date" name="to" defaultValue={preFrom} className="gf-input" />
                </div>
              </div>
              <div>
                <label htmlFor="abs-reason" className="gf-label">
                  Reason
                </label>
                <select id="abs-reason" name="reason" required defaultValue="sick" className="gf-select">
                  {(Object.keys(ABSENCE_REASON_LABEL) as AbsenceReason[]).map((r) => (
                    <option key={r} value={r}>
                      {ABSENCE_REASON_LABEL[r]}
                    </option>
                  ))}
                </select>
              </div>
              <label className="flex items-center gap-2 text-sm text-slate-700">
                <input type="checkbox" name="has_document" className="h-4 w-4 rounded border-slate-300" />
                They gave a document (doctor&apos;s note, letter)
              </label>
              <div>
                <label htmlFor="abs-note" className="gf-label">
                  Note <span className="font-normal text-slate-400">(needed for Other)</span>
                </label>
                <input id="abs-note" name="note" maxLength={500} className="gf-input" />
              </div>
              <SubmitButton pendingText="Saving…">Record absence</SubmitButton>
            </form>
          </CardBody>
        </Card>

        <Card>
          <CardHeader title="Days the school is closed" description="Public holidays, mid-term break or a closure. Nobody is expected to sign in." />
          <CardBody className="space-y-4">
            <form action={setClosedDay} className="flex flex-wrap items-end gap-2">
              <input type="hidden" name="return_to" value={HERE} />
              <div>
                <label htmlFor="cl-day" className="gf-label">
                  Day
                </label>
                <input id="cl-day" type="date" name="day" required className="gf-input w-auto" />
              </div>
              <div className="min-w-40 flex-1">
                <label htmlFor="cl-why" className="gf-label">
                  Why
                </label>
                <input id="cl-why" name="reason" required minLength={2} maxLength={120} placeholder="Public holiday" className="gf-input" />
              </div>
              <SubmitButton variant="secondary">Mark closed</SubmitButton>
            </form>
            {closed.length ? (
              <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
                {closed.map((c) => (
                  <li key={c.day} className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm">
                    <span>
                      <span className="font-semibold text-slate-900">{dayLabel(c.day, true)}</span> · {c.reason}
                    </span>
                    <form action={setClosedDay}>
                      <input type="hidden" name="return_to" value={HERE} />
                      <input type="hidden" name="day" value={c.day} />
                      <input type="hidden" name="open" value="1" />
                      <SubmitButton variant="ghost" size="sm">
                        Open again
                      </SubmitButton>
                    </form>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="text-sm text-slate-500">No closed days marked from the last month onwards.</p>
            )}
          </CardBody>
        </Card>
      </div>

      <Card>
        <CardHeader title={`Absences (${active.length})`} description="From three months ago to six months ahead, newest first." />
        {!active.length ? (
          <EmptyState icon={CalendarOff} title="No absences recorded" description="Use the form above when a member of staff is away for a reason." />
        ) : (
          <ul className="divide-y divide-slate-100">
            {active.map((a) => (
              <li key={a.id} className="flex flex-col gap-2 px-5 py-4 sm:flex-row sm:items-start sm:justify-between sm:px-6">
                <div className="min-w-0">
                  <div className="font-semibold text-slate-900">{a.staff_name}</div>
                  <div className="mt-0.5 flex flex-wrap items-center gap-2 text-sm text-slate-600">
                    <span>
                      {a.starts_on === a.ends_on ? dayLabel(a.starts_on, true) : `${dayLabel(a.starts_on)} – ${dayLabel(a.ends_on, true)}`}
                    </span>
                    <Badge tone="blue">{ABSENCE_REASON_LABEL[a.reason]}</Badge>
                    {a.has_document ? (
                      <Badge tone="green">
                        <FileCheck2 className="h-3 w-3" aria-hidden="true" /> Document given
                      </Badge>
                    ) : (
                      <Badge tone="slate">No document</Badge>
                    )}
                  </div>
                  {a.note ? <p className="mt-1 text-sm text-slate-600">{a.note}</p> : null}
                  <p className="mt-1 text-xs text-slate-500">
                    Recorded by {a.recorded_by_name ?? "an admin"}, {formatLagosDate(a.recorded_at)}
                  </p>
                </div>
                <details className="shrink-0 sm:w-64">
                  <summary className="cursor-pointer list-none text-sm font-semibold text-red-700 hover:underline sm:text-right">Withdraw</summary>
                  <form action={withdrawAbsence} className="mt-2 space-y-2">
                    <input type="hidden" name="return_to" value={HERE} />
                    <input type="hidden" name="absence_id" value={a.id} />
                    <label htmlFor={`wd-${a.id}`} className="gf-label">
                      Why
                    </label>
                    <input id={`wd-${a.id}`} name="reason" required minLength={3} maxLength={300} className="gf-input" placeholder="Recorded by mistake" />
                    <SubmitButton variant="danger" size="sm">
                      Withdraw absence
                    </SubmitButton>
                  </form>
                </details>
              </li>
            ))}
          </ul>
        )}
      </Card>

      {withdrawn.length ? (
        <Card>
          <CardHeader title={`Withdrawn (${withdrawn.length})`} description="Kept for the record." />
          <ul className="divide-y divide-slate-100">
            {withdrawn.map((a) => (
              <li key={a.id} className="px-5 py-3 text-sm text-slate-600 sm:px-6">
                <span className="font-medium text-slate-800">{a.staff_name}</span>, {dayLabel(a.starts_on, true)}, {ABSENCE_REASON_LABEL[a.reason]}. Withdrawn by{" "}
                {a.withdrawn_by_name ?? "an admin"}: {a.withdrawn_reason}
              </li>
            ))}
          </ul>
        </Card>
      ) : null}

      <PolicyExcerpt policy="staff" section="corrective-measures" />
    </div>
  );
}

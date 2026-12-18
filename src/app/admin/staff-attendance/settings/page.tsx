import { Building2 } from "lucide-react";
import { getSupabaseServerClient } from "@/lib/supabase/server";
import { PageHeader } from "@/components/ui/page-header";
import { Card, CardBody, CardHeader } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import SubmitButton from "@/components/submit-button";
import UrlToast from "@/components/url-toast";
import { PolicyExcerpt } from "@/components/policies/policy-view";
import { LEARN } from "@/lib/learn-guides";
import { HOURS_GROUP_LABEL, ROLE_LABEL, lagosToday, loadAttendanceData, settingTimeLabel, type HoursGroup, type StaffSite } from "@/lib/staff-attendance";
import { saveGroupHours, saveSettings, saveSite, setPerson } from "../actions";
import { MissingUpdate, StaffAttendanceTabs } from "../tabs";
import { BuildingLocation } from "./building-location";
import { CheckSpot } from "./check-spot";
import { Alert } from "@/components/ui/alert";
import { distanceM } from "@/lib/best-position";

const HERE = "/admin/staff-attendance/settings";

const hm = (t: string | undefined, fallback: string) => (t ? t.slice(0, 5) : fallback);

function SiteForm({ site, first = false }: { site?: StaffSite; first?: boolean }) {
  const idp = site ? `site-${site.id.slice(0, 8)}` : "site-new";
  return (
    <form action={saveSite} className="space-y-4">
      <input type="hidden" name="return_to" value={HERE} />
      {site ? <input type="hidden" name="site_id" value={site.id} /> : null}
      <div>
        <label htmlFor={`${idp}-name`} className="gf-label">
          Name
        </label>
        <input id={`${idp}-name`} name="name" required minLength={2} maxLength={80} defaultValue={site?.name ?? (first ? "Main school building" : "")}
          placeholder="For example: College building" className="gf-input" />
      </div>
      <BuildingLocation idPrefix={idp} latitude={site?.latitude} longitude={site?.longitude} />
      <div>
        <label htmlFor={`${idp}-radius`} className="gf-label">
          How far from the building still counts as at school (metres)
        </label>
        <input id={`${idp}-radius`} name="radius_m" type="number" inputMode="numeric" min={30} max={2000} step={10} required defaultValue={site?.radius_m ?? 80} className="gf-input w-40" />
        <p className="gf-hint">
          Measured outward from the building. It should take in the gate and the grounds but not the street: use &quot;Check a spot&quot; below
          to find the right number. Most compounds need 40 to 100 m.
        </p>
      </div>
      {site ? <CheckSpot latitude={site.latitude} longitude={site.longitude} radiusM={site.radius_m} /> : null}
      {site ? (
        <div>
          <label htmlFor={`${idp}-active`} className="gf-label">
            In use
          </label>
          <select id={`${idp}-active`} name="active" defaultValue={site.active ? "on" : "off"} className="gf-select w-auto">
            <option value="on">Yes, sign-ins are checked against it</option>
            <option value="off">No, not used any more</option>
          </select>
        </div>
      ) : null}
      <SubmitButton pendingText="Saving…">{site ? "Save changes" : "Save the school building"}</SubmitButton>
    </form>
  );
}

export default async function StaffAttendanceSettingsPage() {
  const supabase = getSupabaseServerClient();
  if (!supabase) return null;
  const today = lagosToday();
  const data = await loadAttendanceData(supabase, today, today);
  const s = data.settings;
  const activeSites = data.sites.filter((x) => x.active);
  const closePairs: string[] = [];
  activeSites.forEach((x, i) =>
    activeSites.slice(i + 1).forEach((y) => {
      const d = Math.round(distanceM(x.latitude, x.longitude, y.latitude, y.longitude));
      if (d < 100) closePairs.push(`"${x.name}" and "${y.name}" are only ${d} m apart.`);
    })
  );
  const timeField = (name: string, label: string, value: string | undefined, fallback: string, idPrefix = "set") => (
    <div>
      <label htmlFor={`${idPrefix}-${name}`} className="gf-label">
        {label}
      </label>
      <input id={`${idPrefix}-${name}`} type="time" name={name} required defaultValue={hm(value, fallback)} className="gf-input" />
    </div>
  );

  return (
    <div className="space-y-6">
      <UrlToast />
      <PageHeader
        eyebrow="Staff"
        title="School building and times"
        description="Where staff sign in, the times from the staff policy, and who is expected to sign in."
        learn={LEARN.staffAttendance}
      />
      <StaffAttendanceTabs active="settings" />
      {data.missing ? <MissingUpdate /> : null}

      <Card>
        <CardHeader
          title="The school building"
          description="Sign-ins are checked against the building's location: the school keeps how far each person was from it, never where they were."
        />
        <CardBody className="space-y-8">
          {closePairs.length ? (
            <Alert tone="warning" title="Two buildings are almost in the same place">
              {closePairs.join(" ")} A second building only helps for a second campus. Switch one off so the distance is judged from one point.
            </Alert>
          ) : null}
          {data.sites.map((site) => (
            <div key={site.id} className="space-y-3 border-b border-slate-100 pb-8 last:border-0 last:pb-0">
              <div className="flex flex-wrap items-center gap-2">
                <Building2 className="h-4 w-4 text-brand-green-700" aria-hidden="true" />
                <span className="font-semibold text-slate-900">{site.name}</span>
                <Badge tone={site.active ? "green" : "slate"}>{site.active ? `In use · ${site.radius_m} m from the building` : "Not in use"}</Badge>
              </div>
              <details>
                <summary className="cursor-pointer text-sm font-semibold text-brand-green-700 hover:underline">Change it</summary>
                <div className="mt-4">
                  <SiteForm site={site} />
                </div>
              </details>
            </div>
          ))}
          {data.sites.length ? (
            <details>
              <summary className="cursor-pointer text-sm font-semibold text-brand-green-700 hover:underline">Add another building (a second campus)</summary>
              <div className="mt-4">
                <SiteForm />
              </div>
            </details>
          ) : (
            <SiteForm first />
          )}
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Times" description="From the staff policy (Starting and closing times). A change applies from the next sign-in; past days keep their times." />
        <CardBody>
          <form action={saveSettings} className="space-y-5">
            <input type="hidden" name="return_to" value={HERE} />
            <div className="max-w-xs">{timeField("arrive_by", "Everyone arrives by", s?.arrive_by, "07:15")}</div>
            <div className="grid gap-4 sm:grid-cols-3">
              <fieldset className="space-y-3 rounded-xl border border-slate-200 p-3">
                <legend className="px-1 text-sm font-semibold text-slate-900">Teaching staff close</legend>
                {timeField("teaching_close", "Monday to Thursday", s?.teaching_close, "15:30")}
                {timeField("teaching_close_friday", "Friday", s?.teaching_close_friday, "13:30")}
              </fieldset>
              <fieldset className="space-y-3 rounded-xl border border-slate-200 p-3">
                <legend className="px-1 text-sm font-semibold text-slate-900">Staff on duty close</legend>
                {timeField("duty_close", "Monday to Thursday", s?.duty_close, "16:00")}
                {timeField("duty_close_friday", "Friday", s?.duty_close_friday, "14:00")}
              </fieldset>
              <fieldset className="space-y-3 rounded-xl border border-slate-200 p-3">
                <legend className="px-1 text-sm font-semibold text-slate-900">Admin staff close</legend>
                {timeField("admin_close", "Monday to Thursday", s?.admin_close, "17:00")}
                {timeField("admin_close_friday", "Friday", s?.admin_close_friday, "15:00")}
              </fieldset>
            </div>
            <p className="rounded-xl border border-slate-200 bg-slate-50 p-3 text-sm text-slate-700">
              <span className="font-semibold text-slate-900">Sign-ins only inside the compound.</span> A sign-in or sign-out away from school,
              without a location, or from a phone that can&apos;t tell where it is to within 50 m, is refused. If someone&apos;s phone can&apos;t find its location, record their time with &quot;Correct this
              day&quot; on the Day register (a reason is required). Make sure the building and distance above cover the whole compound, gate
              included, but not the street outside.
            </p>
            <SubmitButton pendingText="Saving…">Save times</SubmitButton>
          </form>
        </CardBody>
      </Card>

      <Card>
        <CardHeader title="Cleaners and security" description="They keep their own hours. A change applies from the next sign-in; past days keep their times." />
        <CardBody className="grid gap-4 sm:grid-cols-2">
          {(
            [
              { group: "cleaner", title: "Cleaners", arrive: s?.cleaner_arrive, close: s?.cleaner_close, friday: s?.cleaner_close_friday, d: ["06:45", "17:00", "17:00"] },
              { group: "security", title: "Security", arrive: s?.security_arrive, close: s?.security_close, friday: s?.security_close_friday, d: ["06:30", "18:00", "18:00"] }
            ] as const
          ).map((g) => (
            <form key={g.group} action={saveGroupHours} className="space-y-3 rounded-xl border border-slate-200 p-3">
              <input type="hidden" name="return_to" value={HERE} />
              <input type="hidden" name="group" value={g.group} />
              <div className="text-sm font-semibold text-slate-900">{g.title}</div>
              {timeField("arrive", "Arrive by", g.arrive, g.d[0], g.group)}
              {timeField("close", "Close, Monday to Thursday", g.close, g.d[1], g.group)}
              {timeField("close_friday", "Close, Friday", g.friday, g.d[2], g.group)}
              <SubmitButton variant="secondary" size="sm" pendingText="Saving…">
                Save {g.title.toLowerCase()} times
              </SubmitButton>
            </form>
          ))}
        </CardBody>
      </Card>

      <PolicyExcerpt policy="staff" section="hours" />

      <Card>
        <CardHeader
          title="Who signs in"
          description="Each person's times follow their group. Teachers start as teaching staff, cleaners as cleaners, security as security and everyone else (clerks included) as admin staff; super admin accounts don't sign in unless you switch them on."
        />
        <ul className="divide-y divide-slate-100">
          {data.people.map((p) => (
            <li key={p.id}>
              <form action={setPerson} className="flex flex-col gap-3 px-5 py-3 sm:flex-row sm:items-center sm:gap-4 sm:px-6">
                <input type="hidden" name="return_to" value={HERE} />
                <input type="hidden" name="user_id" value={p.id} />
                <div className="min-w-0 flex-1">
                  <div className="font-medium text-slate-900">{p.name}</div>
                  <div className="text-xs text-slate-500">
                    {ROLE_LABEL[p.role] ?? p.role}
                    {p.custom ? "" : " · default"}
                  </div>
                </div>
                <label className="sr-only" htmlFor={`grp-${p.id}`}>
                  Group for {p.name}
                </label>
                <select id={`grp-${p.id}`} name="hours_group" defaultValue={p.hoursGroup} className="gf-select sm:w-48">
                  {(Object.keys(HOURS_GROUP_LABEL) as HoursGroup[]).map((g) => (
                    <option key={g} value={g}>
                      {HOURS_GROUP_LABEL[g]}
                    </option>
                  ))}
                </select>
                <label className="flex items-center gap-2 text-sm text-slate-700">
                  <input type="checkbox" name="expected" defaultChecked={p.expected} className="h-4 w-4 rounded border-slate-300" />
                  Signs in
                </label>
                <SubmitButton variant="secondary" size="sm">
                  Save
                </SubmitButton>
              </form>
            </li>
          ))}
        </ul>
      </Card>
      <p className="text-xs text-slate-500">
        Today: everyone arrives by {settingTimeLabel(s?.arrive_by)}. Every change on this page is saved in the log with your name.
      </p>
    </div>
  );
}

---
name: staff-attendance
description: Use for staff signing in and out with location (the dashboard card and Sign in and out), the school building and radius, arrival and closing times, late / left early / absent, staff absences and closed days, admin corrections and the log, and the staff attendance figures on the dashboard and in the management pack.
---

# Staff attendance (sign in and out with location)

## When to use
Anything about staff arriving and leaving: the sign-in button, location checks, the school building's position and
radius, the times, the day register, the summary, absences, closed days, corrections, the log, and the staff
attendance figures on the dashboard and in the management pack. Learner registers are `welfare` attendance, not
this. Use with school-policies (the times and penalties come from the staff policy), security-and-privacy (location
is personal data), management-pack (figures), ui-ux-design and school-writing.

## Where things live
- Database: `docs/migrations/20261127d_staff_attendance.sql`.
  - `staff_attendance_settings` (one row): `arrive_by` 07:15; closing times for teaching 15:30 / Fri 13:30, duty
    16:00 / Fri 14:00, admin 17:00 / Fri 15:00 (staff policy "Starting and closing times"); `require_on_site`;
    `counting_from` (set by the first sign-in ever: absences count from that day).
  - `staff_attendance_sites`: the school building(s): latitude, longitude, `radius_m` (30–2000, default 150).
  - `staff_attendance_people`: per person `hours_group` (teaching | duty | admin) and `expected`. No row = default:
    teachers teaching, everyone else admin; super_admin not expected.
  - `staff_attendance`: one row per person per Lagos day (unique `user_id, work_date`). In/out time, `*_place`
    (on_site | away | no_location | not_checked | by_admin), `*_distance_m`, `*_accuracy_m`, and snapshots
    `hours_group`, `due_in`, `due_out` (the times that applied that day; null on weekends), `corrected`.
  - `staff_absences` (withdrawn, never deleted), `staff_attendance_closed_days`, `staff_attendance_events` (log).
  - Functions: `staff_sign(action, lat, lng, accuracy)` (every staff member, for themselves);
    admin only: `staff_attendance_correct`, `staff_absence_record`, `staff_absence_withdraw`,
    `staff_attendance_save_settings`, `staff_attendance_save_site`, `staff_attendance_set_person`,
    `staff_attendance_set_closed_day`. Internal: `staff_distance_m` (haversine), `staff_place_of`,
    `staff_due_times`, `staff_hours_group`, `staff_name_of`, `staff_attendance_log`.
- `docs/migrations/20261218b_staff_location_tighter.sql`: `school_place_checked(lat, lng, accuracy)` (internal,
  not callable by users) wraps `staff_place_of` and refuses no location, a reading vaguer than 50 m (or with no
  accuracy) and anything outside the compound. `staff_sign` and the learner gate (`learner_gate_sign`) both use it.
- `src/lib/best-position.ts`: `bestPosition()` watches the phone's location for up to 8 s and keeps the sharpest
  reading (stops early at 20 m); `MAX_ACCURACY_M = 50`; `distanceM()`. Used by the sign button, the gate screen and
  `settings/check-spot.tsx` ("Check this spot": distance and accepted or not, saves nothing).
- Logic (one place): `src/lib/staff-attendance.ts`: `judgeDay` (late / left early / no sign-out / location flag),
  `makeSchoolDayCheck` (weekday, inside a term's dates, not closed), `summarise` (per person over a range),
  `attendanceRate`, `onTimeRate`, `loadAttendanceData`, `loadMyToday`, labels.
- Staff pages: `src/app/admin/my-attendance/` (page, `today-card.tsx` also on the dashboard, `sign-button.tsx`
  client: asks for the location once, then submits; `actions.ts` `signAction`).
- Admin pages (admin only, in `adminOnlyPrefixes`): `src/app/admin/staff-attendance/` day register (`?date=`),
  `summary` (`?from=&to=`, printable), `absences`, `settings` (`building-location.tsx`: "Use my location here" or
  paste from Google Maps), `log`; `actions.ts`, `tabs.tsx`.
- Dashboard: `src/app/admin/page.tsx` (TodayCard for every staff role; "Staff today" for admins).
- Management pack: section `staffAttendance` in `src/lib/mi-pack.ts` (metric ids `staffAttendance`, `staffOnTime`,
  `staffLate`, `staffAbsent`; both rates in the headline; history columns in `history-view.tsx`).
- Help: Learn Centre `LEARN.staffAttendance`; policy excerpt `staff` / `hours` on the pages.
- Previews: `src/app/design-preview/admin` (dashboard card) and `design-preview/management-pack` (sample sign-ins
  in `sample.ts`).

## Rules
- **Distance only, never position.** The browser sends latitude/longitude once; `staff_sign` works out the distance
  to the nearest active building and stores only distance and accuracy. Never add columns or logs that keep the
  coordinates (NDPA 2023: minimum data). The buildings' own positions are stored; staff can read them.
- **The radius is measured outward from the school building.** The admin stands at the building (main entrance) or
  pastes its position; the radius must take in the gate, car park and grounds (default 150 m). A reading counts as
  at school when distance ≤ radius + min(accuracy, 20 m) (was 50 m until 20261215b: people were signing in outside).
- **Inside the compound only (school policy, 15 Dec 2026).** `staff_sign` always refuses `away` and `no_location`,
  whatever `require_on_site` says, and there is no "without location" button. A reading worse than 100 m gets the
  "turn on precise location" advice. Someone whose phone can't find its location asks an admin, who records the
  time with "Correct this day" and a reason. `not_checked` (no building set yet) is still accepted. The settings
  save always sends `require_on_site = true`; don't bring the tickbox back without the user deciding.
- **Groups and times** (staff policy "Starting and closing times"): teaching, duty, admin (clerks too) arrive 7:15;
  `cleaner` arrives 6:45 and closes 17:00; `security` arrives 6:30 and closes 18:00 (Friday the same for both,
  confirmed by the user 16 Dec 2026). Cleaners and security have their own `*_arrive` column; `staff_due_times`
  and `arrivalTime()` in `src/lib/staff-attendance.ts` must agree. Saved with `staff_attendance_save_group_hours`.
- **Support staff** (clerk, security, cleaner) are `is_any_staff()` but NOT `is_staff()`: only staff attendance's
  rules use `is_any_staff()`, so they can't read learners, classes, results, money or messages. In the app they
  open only `supportPrefixes` (`src/lib/route-access.ts`), see the `support: true` menu items and a simple dashboard.
- Late = Lagos sign-in minute after `due_in` ("on or before 7:15": 7:15:59 is on time). Left early = sign-out
  before `due_out`. Judged against the row's snapshot, so changing settings never changes past days.
- Absences count only finished school days (not today), from `counting_from` and the person's account date, minus
  closed days and days with an absence. Weekends are never judged.
- Corrections need a reason and are logged with the admin's name; a corrected time becomes `by_admin` and loses its
  distance. Signing out again keeps the earlier time in the log.
- **No pay deductions.** The staff policy's penalties (leaving before closing time ₦500, absent without documents 2
  days' pay) are management decisions; the system shows the facts only. Ask before automating any penalty (Labour Act).
- Staff see only their own days and absences; admins see all and the log; parents, learners and signed-out visitors
  nothing (RLS). All writes go through the functions.

## Pitfalls we hit
- The sign button kept "Signing out…" after the redirect: the page came back with the same component, so its state
  survived. `SentWatcher` (useFormStatus) resets it, and the buttons are keyed by state.
- `UrlToast` wasn't on the dashboard, so signing in from there showed no confirmation. It is now.
- GPS indoors is often 30–100 m out, and some phones refuse location over http or in-app browsers: the page explains
  each failure. Since 15 Dec 2026 it no longer offers "without location": an admin records the time instead.
- With `require_on_site` off and a 50 m wobble allowance, staff signed in from outside the compound and it only
  showed as "away". Fixed in 20261215b (always refused, 20 m allowance).
- 18 Dec 2026: staff still signed in from outside the gate. Two buildings 15 m apart, each with a 150 m radius,
  plus a 20 m allowance for vague readings, reached the street. Fixed with the 50 m accuracy rule
  (`school_place_checked`), the sharpest-reading wait, a default radius of 80 m (40–100 m for most compounds),
  "Check this spot" and a warning when two buildings are under 100 m apart. The live radius is the admin's to set
  after walking the compound; don't change it in a migration.
- Location can be faked by a determined person (developer tools, mock-location apps). The distance is evidence, not
  proof; the day register and the log are for people to check.

## Expert review
Before calling the work done, answer these as a school HR and operations manager (30+ years running staff rotas and
attendance) would. Where an answer needs a decision the school hasn't made, ask.
- **Does the rule match the signed staff policy** (times per group, Friday, what counts as absent with documents)?
- **Can an honest person always record their day** (no signal, flat phone, location refused) without it looking like
  misconduct, and can an admin fix it with a reason on record?
- **Is anyone's whereabouts kept longer or more precisely than the job needs?**
- **Would a member of staff see exactly what management sees about them,** and could they challenge it?
- **Do the dashboard, the summary and the management pack give the same number** for the same person and period?
- **Holidays, half-term, new starters and leavers:** does none of them show as an absence?
- **Does the radius cover the whole compound and nothing outside it?** Walk to the gate and the far corner and sign in.
- **Does each group (cleaners, security, clerks) see only their own record** and nothing about learners or money?

## Verify
- Support staff, hours, compound-only and subject sections: `node support-staff-pglite-test.mjs <repo>/docs/schema.sql
  <repo>/docs/migrations` (45 checks). The older 20261127d test below still expects `away` / `no_location` to be
  accepted: that was true before 20261215b, so run it against the schema before that migration or read those lines
  as the old behaviour.
- PGlite: `node staff-attendance-pglite-test.mjs <repo>/docs/schema.sql <repo>/docs/migrations/20261127d_staff_attendance.sql`
  (copy it with `pglite-full-schema.mjs` and `pglite-split.mjs` into a scratch folder with `@electric-sql/pglite@0.2.17`).
  58 checks: places and distances, every role refused or allowed, direct writes closed, own-rows only, sign-out
  twice, only-at-school, corrections and the log, times per group and weekday, absences, closed days, run twice.
- `npx tsc --noEmit -p . && npx next lint --dir src && npx next build`.
- Previews: `/design-preview/admin` (card) and `/design-preview/management-pack?view=month&live=1` on greenfield-dev;
  for the admin pages, a scratch copy of the app whose `server.ts` returns `fakeClient(sampleTables(today))` from
  the management pack preview (admin x2; a teacher when a flag file exists), with dummy Supabase env values. Check
  375px, the "location blocked" message (the browser pane blocks location) and the confirmation after signing.

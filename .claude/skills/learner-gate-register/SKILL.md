---
name: learner-gate-register
description: Use for the learner gate register: Security signing learners in and out at the gate (/admin/gate), who collected a learner, late arrivals and early departures, the admin day register, report, corrections and gate times (/admin/gate-register), and the check against the class register.
---

# Learner gate register

## When to use
Learners signed in and out at the security post, the gate screen, collection at home time, the admin day register,
report, download, corrections and gate times. Not for staff signing in (staff-attendance), the teachers' class
register (`student_attendance`, Welfare > Attendance) or online-class attendance (online-classes).

Built 18 Dec 2026 from the school's request, with these changes the school agreed to ("build them, with the suggested
improvements"):
- **Security accounts, not a shared Administrator login.** The request said "only through a device logged into the
  Greenfield Administrator Account". A signed-in admin phone at the gate would open fees, results and every family's
  details to whoever stands there. Security accounts can use the gate screen; only admins see the records. That
  still meets "records visible exclusively under the administrator login".
- **Times label, they don't refuse.** The request's windows (sign-in 6:15–8:00, sign-out 3:15–5:00) clash with the
  policy: Friday closes 1:00 pm, creche 2:00 pm, late learners go to the front desk, sick children leave mid-morning.
  Only "before the register opens" is refused. Late, after the gate closed, left early and late pick-up are
  recorded; after the gate closed and leaving early need a reason.
- **The code finds, a person confirms.** "Last 3 digits" clash across years (admission numbers restart at 001 each
  year). The search returns up to 6 matches with name, class and photo; the guard picks one.
- **Who collected** is recorded (policy: parents, guardians, or people they name in writing). Creche and primary
  must be collected; secondary may leave alone.
- **Check against the class register**: signed in at the gate but absent in class (or the other way round).
- **No parent notifications.** The request says records are admin-only. "Arrived at 7:32" messages are possible later,
  but only if the school decides so (notifications skill).

## Where things live
- `docs/migrations/20261218d_learner_gate_register.sql`: `learner_gate_settings` (one row), `learner_gate_log`
  (one row per learner per Lagos day, snapshots of name/number/class), `learner_gate_events` (append-only log),
  `is_gate_operator()`, `learner_gate_find(code)`, `learner_gate_sign(...)`, `learner_gate_my_recent()`,
  `learner_gate_undo(log, action)`, `learner_gate_correct(...)` (admin), `learner_gate_save_settings(...)` (admin),
  `learner_gate_close_time(level, date)`. Location: `school_place_checked()` from
  `20261218b_staff_location_tighter.sql` (same building and radius as staff sign-in; 50 m accuracy rule).
- `docs/migrations/20261224_gate_device.sql`: **the one approved gate device** (24 Dec 2026). `learner_gate_devices`
  (one approved, one waiting for its code, earlier ones kept with `off_at`), `learner_gate_device_code/limit/off`
  (admin), `learner_gate_device_pair/status` (Security or admin, on the device), `learner_gate_sign_device(secret, …)`.
  The register's rules moved to `learner_gate_record()`, which nobody can call directly; `learner_gate_sign` (50 m)
  and `learner_gate_sign_device` (the device's own limit) check the location, then call it. The device's secret is in
  the httpOnly cookie `gf_gate_device` (path `/admin/gate`, 400 days, renewed on every entry). Card:
  `gate-register/settings/gate-device-card.tsx`; code box: `ApproveDevice` in `gate-screen.tsx`.
- `src/lib/learner-gate.ts`: labels, settings defaults, `closingFor`, `mustBeCollected`, `gateCsv`.
- `/admin/gate` (`src/app/admin/gate/`): the gate screen. `gate-screen.tsx` (client) keeps one sharp location
  reading for 2 minutes (the phone doesn't move) and calls the actions in `actions.ts`, which return results instead
  of redirecting.
- `/admin/gate-register` (`page.tsx` day register, `report/`, `correct/`, `settings/` (times + log), `export/route.ts`).
- Access: `gatePrefixes` in `src/lib/route-access.ts` (admins and security only, checked before the support rules);
  `/admin/gate-register` in `adminOnlyPrefixes`; nav items in `AdminShell` (`support: true, roles: ["security"]`
  for the gate; Management group for the register); the Security dashboard button in `support-dashboard.tsx`.
- Learn Centre guide `LEARN.gateRegister` ("gate-register"), shown to Security as a support guide.
- Test: `dec18-test.mjs` pattern (PGlite, full schema + the four 18 Dec migrations), section "Gate register".

## Rules
- Only `is_gate_operator()` (admin or `security`) can find or sign; only admins read `learner_gate_log` and
  `learner_gate_events` (RLS). Writes go through the functions; table writes are revoked.
- Only the approved gate device may use a reading less exact than 50 m, up to its limit (100 m to start, 200 m at
  most, the school's decision on 24 Dec 2026). It must still read as inside the compound. Staff sign-in keeps 50 m on
  every device, the gate device too. Don't widen `school_place_checked()` instead.
- Approve with a code typed on the device, never by signing an admin in there: that iPad gets no regular updates.
- The gate screen never lists the day's learners. A guard sees one learner at a time and their own last 8 taps.
- One sign-in and one sign-out per learner per Lagos day (`unique (student_id, gate_date)`); a second tap is refused
  with the time of the first.
- Guards undo only their own tap, within 10 minutes; everything else is an admin correction with a reason. Every
  step goes to `learner_gate_events`.
- Only learners with status enrolled/active can be found or signed. Leavers are out of their class (20261218) and
  don't appear.
- Store the least: distance from school, never coordinates; the collector's name only; no photos copied.
- Times come from the school policy (families.ts: in by 7:45, gate closes 8:00, creche 2:00, primary/secondary
  3:00, Friday 1:00). If the policy changes, change the defaults and the policy text together (school-policies).

## Pitfalls we hit
- The first draft read `guardians.first_name`; the table has `full_name` only. Check columns in `docs/schema.sql`.
- Column-level checks get auto-named `<table>_<column>_check`; a named table constraint with the same name fails
  ("already exists"). Name table constraints something else (`finance_cash_entries_amount_kind`).
- A wrong code must be **returned**, not raised: raising rolls back the count of wrong tries, so guesses are free.
- Don't add a parameter to a function an earlier migration creates (`learner_gate_sign`, `school_place_checked`):
  re-running the older file brings back the old version beside it and every call becomes ambiguous. Add a function.
- The website sends the device's secret only when the cookie exists, so it works before the update is run.
- Test classes need a `section` (`nursery_primary`, `junior_secondary`, `senior_secondary`); `level` is
  creche/primary/secondary.

## Expert review
Answer as a school safeguarding lead and head of security with 30+ years would:
- Can a child leave with someone who isn't on the family's list? What does the guard see, and what is recorded?
- If the gate device is lost, who switches it off, and does anyone also change the Security password?
- If the gate phone is lost or left signed in, what can the person holding it see or change?
- A learner was signed in at the gate but marked absent in class: who notices, and how fast?
- Does any rule turn a learner away (late, no phone signal, no photo)? It must not; it must record instead.
- Are records kept no longer and no wider than needed (admins only, no coordinates, no copies of photos)?
- If two learners share the digits, can the guard tell them apart without a photo?

## Verify
- PGlite: run the four 18 Dec migrations on the full schema and the gate checks (roles, matching, times, collection,
  duplicates, undo, correction, RLS, second run).
- `node .claude/skills/learner-gate-register/gate-device-pglite-test.mjs` (81 checks; how to run it is at its top).
- `npx tsc --noEmit -p .`, `npx next lint --dir src`, `npx next build`.
- Preview the gate screen with a fake client at phone width (375 px): search, two matches, sign-out choices.

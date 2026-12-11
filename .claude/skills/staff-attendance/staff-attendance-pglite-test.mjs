// Staff attendance (20261127d_staff_attendance.sql) against the whole schema, as every role.
// Usage (from a scratchpad folder with @electric-sql/pglite@0.2.17 installed and the supabase-migration helpers copied in):
//   node staff-attendance-pglite-test.mjs <repo>/docs/schema.sql <repo>/docs/migrations/20261127d_staff_attendance.sql
import { load, U } from "./pglite-full-schema.mjs";

const migration = process.argv[3];
const db = await load([migration, migration]); // run twice: must be safe
let failures = 0;
const ok = (cond, label) => {
  console.log(`${cond ? "PASS" : "FAIL"}  ${label}`);
  if (!cond) failures++;
};
const as = async (uid, role = "authenticated") => {
  await db.exec(`reset role; set test.uid = '${uid ?? ""}'; set role ${role};`);
};
const root = () => db.exec(`reset role; set test.uid = '';`);
const q = async (sql, params) => (await db.query(sql, params)).rows;
const fails = async (sql, params, match) => {
  try {
    await db.query(sql, params);
    return false;
  } catch (e) {
    return match ? new RegExp(match, "i").test(e.message) : true;
  }
};

const ADMIN = U(1), TEACHER = U(2), DESK = U(3), PARENT = U(4), PUPIL = U(5), SUPER = U(6), NURSE = U(7);
await root();
await db.exec(`set session_replication_role = replica;
insert into public.profiles (id, role, full_name, email) values
 ('${ADMIN}','admin','Mrs Ade Admin','admin@x'), ('${TEACHER}','teacher','Mr Bello','t@x'),
 ('${DESK}','front_desk','Front Desk','d@x'), ('${PARENT}','parent','A Parent','p@x'),
 ('${PUPIL}','student','A Learner','s@x'), ('${SUPER}','super_admin','Dev','dev@x'), ('${NURSE}','nurse','Nurse Joy','n@x');
set session_replication_role = origin;`);

// Before any school building is set: recorded, not checked.
await as(TEACHER);
let r = await q(`select public.staff_sign('in', 6.43, 3.47, 10) as r`);
ok(r[0].r.place === "not_checked", "teacher signs in before a school building is set: not_checked");
ok(await fails(`select public.staff_sign('in', 6.43, 3.47, 10)`, [], "already signed in"), "signing in twice is refused");

// Admin sets the school building.
await as(ADMIN);
const site = (await q(`select public.staff_attendance_save_site(null, 'Main school building', 6.43, 3.47, 150, true) as id`))[0].id;
ok(Boolean(site), "admin adds the school building");
await as(TEACHER);
ok(await fails(`select public.staff_attendance_save_site(null, 'My house', 6.5, 3.5, 2000, true)`, [], "only admins"), "teacher cannot add a sign-in place");

await as(DESK);
r = await q(`select public.staff_sign('in', 6.4305, 3.47, 12) as r`);
ok(r[0].r.place === "on_site" && r[0].r.distance_m > 50 && r[0].r.distance_m < 60, `front desk 55 m from the building: on_site (${r[0].r.distance_m} m)`);
await as(ADMIN);
r = await q(`select public.staff_sign('in', 6.44, 3.47, 8) as r`);
ok(r[0].r.place === "away" && r[0].r.distance_m > 1000, `admin 1.1 km away: away (${r[0].r.distance_m} m)`);
await as(SUPER);
r = await q(`select public.staff_sign('in') as r`);
ok(r[0].r.place === "no_location", "no location shared: no_location");
const stored = (await (async () => { await root(); return q(`select * from public.staff_attendance where user_id = $1`, [DESK]); })())[0];
ok(stored && !("latitude" in stored) && stored.in_distance_m > 0 && stored.in_accuracy_m === 12, "only distance and accuracy are kept, never the position");

// Wrong roles.
await as(PARENT);
ok(await fails(`select public.staff_sign('in', 6.43, 3.47, 5)`, [], "only staff"), "parent cannot sign in");
await as(PUPIL);
ok(await fails(`select public.staff_sign('in', 6.43, 3.47, 5)`, [], "only staff"), "learner cannot sign in");
await as(null, "anon");
ok(await fails(`select public.staff_sign('in', 6.43, 3.47, 5)`), "signed-out visitor cannot call staff_sign");
ok(await fails(`select * from public.staff_attendance`), "signed-out visitor cannot read the register");

// Direct writes are closed.
await as(TEACHER);
ok(await fails(`insert into public.staff_attendance (user_id, staff_name, work_date, signed_in_at, in_place) values ($1, 'x', current_date - 1, now() - interval '1 day', 'on_site')`, [TEACHER]), "teacher cannot insert a day directly");
ok(await fails(`update public.staff_attendance set signed_in_at = signed_in_at - interval '2 hours' where user_id = $1`, [TEACHER]), "teacher cannot change their own sign-in time");
ok(await fails(`delete from public.staff_attendance where user_id = $1`, [TEACHER]), "teacher cannot delete their day");
ok(await fails(`update public.staff_attendance_settings set arrive_by = '09:00'`), "teacher cannot change the settings");

// Who sees what.
ok((await q(`select user_id from public.staff_attendance`)).length === 1, "teacher sees only their own day");
await as(ADMIN);
ok((await q(`select user_id from public.staff_attendance`)).length === 4, "admin sees every day");
await as(PARENT);
ok((await q(`select 1 from public.staff_attendance`)).length === 0, "parent sees no staff days");
ok((await q(`select 1 from public.staff_attendance_sites`)).length === 0, "parent cannot see the school's sign-in places");
await as(PUPIL);
ok((await q(`select 1 from public.staff_attendance_settings`)).length === 0, "learner cannot see the settings");

// Signing out, twice.
await as(TEACHER);
ok(await fails(`select public.staff_sign('out', 6.43, 3.47, 5)`, [], "only staff") === false, "teacher signs out");
await q(`select public.staff_sign('out', 6.4301, 3.47, 5)`);
await as(ADMIN);
ok((await q(`select 1 from public.staff_attendance_events where action = 'signed_out_again' and user_id = $1`, [TEACHER])).length === 1, "signing out again keeps the earlier time in the log");
await as(NURSE);
ok(await fails(`select public.staff_sign('out', 6.43, 3.47, 5)`, [], "haven't signed in"), "signing out without signing in is refused");

// Only at school.
await as(ADMIN);
await q(`select public.staff_attendance_save_settings('07:15','15:30','13:30','16:00','14:00','17:00','15:00', true)`);
await as(NURSE);
ok(await fails(`select public.staff_sign('in', 6.44, 3.47, 5)`, [], "only accepts sign-ins at school"), "only-at-school: away is refused");
ok(await fails(`select public.staff_sign('in')`, [], "location is needed"), "only-at-school: no location is refused");
r = await q(`select public.staff_sign('in', 6.4302, 3.4701, 30) as r`);
ok(r[0].r.place === "on_site", "only-at-school: at the building is accepted");
await as(TEACHER);
ok(await fails(`select public.staff_attendance_save_settings('09:00','15:30','13:30','16:00','14:00','17:00','15:00', false)`, [], "only admins"), "teacher cannot change the settings through the function");
await as(ADMIN);
ok(await fails(`select public.staff_attendance_save_settings('16:00','15:30','13:30','16:00','14:00','17:00','15:00', false)`, [], "after the arrival"), "closing before arriving is refused");

// Corrections.
const today = (await q(`select (now() at time zone 'Africa/Lagos')::date::text as d`))[0].d;
await as(TEACHER);
ok(await fails(`select public.staff_attendance_correct($1, $2::date, now(), null, 'x reason')`, [TEACHER, today], "only admins"), "teacher cannot correct their own day");
await as(ADMIN);
ok(await fails(`select public.staff_attendance_correct($1, $2::date, now(), null, '')`, [TEACHER, today], "say why"), "a correction needs a reason");
ok(await fails(`select public.staff_attendance_correct($1, $2::date, ($2 || ' 15:00+01')::timestamptz, ($2 || ' 07:00+01')::timestamptz, 'Forgot')`, [TEACHER, today], "after the sign-in"), "sign-out before sign-in is refused");
ok(await fails(`select public.staff_attendance_correct($1, $2::date, now(), null, 'Mistake')`, [PARENT, today], "member of staff"), "cannot record a day for a parent");
await q(`select public.staff_attendance_correct($1, $2::date, ($2 || ' 07:05+01')::timestamptz, ($2 || ' 15:40+01')::timestamptz, 'Forgot to sign out')`, [TEACHER, today]);
let day = (await q(`select * from public.staff_attendance where user_id = $1`, [TEACHER]))[0];
ok(day.corrected && day.in_place === "by_admin" && day.out_place === "by_admin", "correction marks the day as changed by an admin");
const ev = (await q(`select * from public.staff_attendance_events where action = 'corrected' and user_id = $1`, [TEACHER]))[0];
ok(ev && ev.done_by_name === "Mrs Ade Admin" && ev.reason === "Forgot to sign out" && ev.details.from_in, "correction is logged with who, why and the old times");
await q(`select public.staff_attendance_correct($1, '2026-11-23'::date, '2026-11-23 07:30+01', null, 'Phone was off')`, [NURSE]);
day = (await q(`select * from public.staff_attendance where user_id = $1 and work_date = '2026-11-23'`, [NURSE]))[0];
ok(day && day.due_in === "07:15:00" && day.due_out === "17:00:00" && day.hours_group === "admin", "an added past day gets that day's times (nurse = admin staff, Monday)");
await q(`select public.staff_attendance_correct($1, '2026-11-23'::date, null, null, 'Entered by mistake')`, [NURSE]);
ok((await q(`select 1 from public.staff_attendance where user_id = $1 and work_date = '2026-11-23'`, [NURSE])).length === 0, "an admin can remove a wrong day, with a reason");

// Times from the policy, per group and weekday.
await root();
const due = async (u, d) => (await q(`select * from public.staff_due_times($1, $2::date)`, [u, d]))[0];
let t = await due(TEACHER, "2026-11-23");
ok(t.hours_group === "teaching" && t.due_in === "07:15:00" && t.due_out === "15:30:00", "teacher, Monday: by 7:15, close 3:30");
t = await due(TEACHER, "2026-11-27");
ok(t.due_out === "13:30:00", "teacher, Friday: close 1:30");
t = await due(DESK, "2026-11-27");
ok(t.hours_group === "admin" && t.due_out === "15:00:00", "front desk, Friday: admin staff close 3:00");
t = await due(TEACHER, "2026-11-28");
ok(t.due_in === null && t.due_out === null, "Saturday: no times");
await as(ADMIN);
await q(`select public.staff_attendance_set_person($1, 'duty', true)`, [TEACHER]);
await root();
t = await due(TEACHER, "2026-11-23");
ok(t.hours_group === "duty" && t.due_out === "16:00:00", "teacher moved to staff on duty: close 4:00");
await as(TEACHER);
ok(await fails(`select public.staff_attendance_set_person($1, 'admin', false)`, [TEACHER], "only admins"), "teacher cannot change their own group");
ok(await fails(`select public.staff_due_times($1, current_date)`, [TEACHER]), "internal helpers are not callable by staff");

// Absences.
await as(ADMIN);
const abs = (await q(`select public.staff_absence_record($1, '2026-11-23', '2026-11-24', 'sick', true, 'Doctor''s note') as id`, [DESK]))[0].id;
ok(Boolean(abs), "admin records a two-day sick absence");
ok(await fails(`select public.staff_absence_record($1, '2026-11-24', '2026-11-25', 'leave', false, null)`, [DESK], "already recorded"), "overlapping absence is refused");
ok(await fails(`select public.staff_absence_record($1, '2026-11-26', '2026-11-26', 'other', false, '')`, [DESK]), "'Other' needs a note");
await as(DESK);
ok((await q(`select 1 from public.staff_absences`)).length === 1, "front desk sees their own absence");
await as(TEACHER);
ok((await q(`select 1 from public.staff_absences`)).length === 0, "teacher cannot see a colleague's absence");
ok(await fails(`select public.staff_absence_record($1, '2026-11-26', '2026-11-26', 'leave', false, null)`, [TEACHER], "only admins"), "teacher cannot record an absence");
await as(ADMIN);
ok(await fails(`select public.staff_absence_withdraw($1, '')`, [abs], "say why"), "withdrawing needs a reason");
await q(`select public.staff_absence_withdraw($1, 'Recorded for the wrong person')`, [abs]);
ok((await q(`select withdrawn_by_name from public.staff_absences where id = $1`, [abs]))[0].withdrawn_by_name === "Mrs Ade Admin", "withdrawn, not deleted, with who did it");

// Closed days.
await q(`select public.staff_attendance_set_closed_day('2026-12-25', 'Christmas Day')`);
await as(TEACHER);
ok((await q(`select 1 from public.staff_attendance_closed_days`)).length === 1, "staff can see closed days");
ok(await fails(`select public.staff_attendance_set_closed_day('2026-12-01', 'Day off')`, [], "only admins"), "teacher cannot close the school");
ok((await q(`select 1 from public.staff_attendance_events`)).length === 0, "teacher cannot read the log");
await as(ADMIN);
await q(`select public.staff_attendance_set_closed_day('2026-12-25', null)`);
ok((await q(`select 1 from public.staff_attendance_closed_days`)).length === 0, "admin can open a closed day again");
ok((await q(`select action from public.staff_attendance_events`)).length >= 8, "admin reads the log");

// counting_from is set by the first sign-in.
await root();
ok((await q(`select counting_from::text as d from public.staff_attendance_settings`))[0].d === today, "absences count from the first sign-in day");

console.log(failures ? `\n${failures} FAILED` : "\nAll passed");
process.exit(failures ? 1 : 0);

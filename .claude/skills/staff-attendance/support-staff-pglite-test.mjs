// Support staff roles, their hours, compound-only signing (20261215, 20261215b) and subject sections (20261215c),
// against the whole schema. Usage (scratch folder with @electric-sql/pglite@0.2.17 and the supabase-migration helpers):
//   node support-staff-pglite-test.mjs <repo>/docs/schema.sql <repo>/docs/migrations
import { load, U } from "./pglite-full-schema.mjs";

const dir = process.argv[3];
const files = ["20261215_support_staff_roles.sql", "20261215b_support_staff_and_hours.sql", "20261215c_subject_sections.sql"].map((f) => `${dir}/${f}`);
const db = await load([...files, ...files]); // run twice: must be safe
let failures = 0;
const ok = (cond, label) => {
  console.log(`${cond ? "PASS" : "FAIL"}  ${label}`);
  if (!cond) failures++;
};
const as = async (uid, role = "authenticated") => db.exec(`reset role; set test.uid = '${uid ?? ""}'; set role ${role};`);
const root = () => db.exec(`reset role; set test.uid = '';`);
const q = async (sql, params) => (await db.query(sql, params)).rows;
const fails = async (sql, params, match) => {
  try {
    await db.query(sql, params);
    return false;
  } catch (e) {
    if (match && !new RegExp(match, "i").test(e.message)) console.log("      (other error:", e.message, ")");
    return match ? new RegExp(match, "i").test(e.message) : true;
  }
};

const ADMIN = U(1), TEACHER = U(2), CLEANER = U(3), SECURITY = U(4), CLERK = U(5), PARENT = U(6), DESK = U(7);
await root();
await db.exec(`set session_replication_role = replica;
insert into auth.users (id) values ('${ADMIN}'),('${TEACHER}'),('${CLEANER}'),('${SECURITY}'),('${CLERK}'),('${PARENT}'),('${DESK}');
insert into public.profiles (id, role, full_name, email) values
 ('${ADMIN}','admin','Mrs Admin','a@x'), ('${TEACHER}','teacher','Mr Bello','t@x'), ('${CLEANER}','cleaner','Mama Cleaner','c@x'),
 ('${SECURITY}','security','Mr Gate','s@x'), ('${CLERK}','clerk','Miss Clerk','k@x'), ('${PARENT}','parent','A Parent','p@x'),
 ('${DESK}','front_desk','Front Desk','d@x');
insert into public.students (id, first_name, last_name, level) values ('${U(90)}','Ada','Learner','primary');
set session_replication_role = origin;`);

// ---------- Roles ----------
for (const [who, label] of [[CLEANER, "cleaner"], [SECURITY, "security"], [CLERK, "clerk"]]) {
  await as(who);
  const r = (await q(`select public.is_staff() s, public.is_support_staff() sup, public.is_any_staff() anyst`))[0];
  ok(r.s === false && r.sup === true && r.anyst === true, `${label}: not in is_staff(), is support staff`);
  ok((await q(`select id from public.students`)).length === 0, `${label} sees no learners`);
  ok((await q(`select id from public.profiles where id <> $1`, [who])).length === 0, `${label} sees no one else's profile`);
}
await as(TEACHER);
ok((await q(`select public.is_support_staff() v`))[0].v === false, "teacher is not support staff");
await as(PARENT);
ok((await q(`select public.is_any_staff() v`))[0].v === false, "parent is not any staff");

// ---------- Hours ----------
await as(ADMIN);
await q(`select public.staff_attendance_save_site(null, 'Compound', 6.43, 3.47, 150, true)`);
await root();
const set = (await q(`select * from public.staff_attendance_settings where id`))[0];
ok(String(set.cleaner_arrive).startsWith("06:45") && String(set.cleaner_close).startsWith("17:00"), "cleaners: 6:45 to 5:00 pm");
ok(String(set.security_arrive).startsWith("06:30") && String(set.security_close).startsWith("18:00"), "security: 6:30 am to 6:00 pm");
ok(set.require_on_site === true, "compound-only is switched on");

const due = async (uid) => (await q(`select * from public.staff_due_times($1, '2026-12-14')`, [uid]))[0]; // a Monday
await root();
let d = await due(CLEANER);
ok(d && String(d.due_in).startsWith("06:45") && String(d.due_out).startsWith("17:00"), `cleaner due 06:45–17:00 (${d?.due_in}–${d?.due_out})`);
d = await due(SECURITY);
ok(d && String(d.due_in).startsWith("06:30") && String(d.due_out).startsWith("18:00"), `security due 06:30–18:00 (${d?.due_in}–${d?.due_out})`);
d = await due(CLERK);
ok(d && String(d.due_in).startsWith("07:15") && String(d.due_out).startsWith("17:00"), `clerk on admin hours 07:15–17:00 (${d?.due_in}–${d?.due_out})`);
d = await due(TEACHER);
ok(d && String(d.due_in).startsWith("07:15") && String(d.due_out).startsWith("15:30"), `teacher unchanged 07:15–15:30 (${d?.due_in}–${d?.due_out})`);

await as(CLEANER);
ok(await fails(`select public.staff_attendance_save_group_hours('cleaner', '05:00', '20:00', '20:00')`, [], "only admins"), "cleaner cannot change their own hours");
await as(ADMIN);
ok(await fails(`select public.staff_attendance_save_group_hours('teaching', '06:00', '17:00', '17:00')`, [], "cleaners or security"), "group hours only for cleaners and security");
ok(await fails(`select public.staff_attendance_save_group_hours('security', '18:00', '06:30', '06:30')`, [], "after the arrival"), "closing before arriving is refused");
await q(`select public.staff_attendance_save_group_hours('security', '06:30', '18:00', '17:00')`);
await root();
ok(String((await q(`select security_close_friday v from public.staff_attendance_settings where id`))[0].v).startsWith("17:00"), "admin changes security's Friday time");
ok((await q(`select count(*)::int n from public.staff_attendance_events where action = 'settings_changed'`))[0].n >= 1, "the change is in the log");
await as(ADMIN);
await q(`select public.staff_attendance_save_group_hours('security', '06:30', '18:00', '18:00')`);

// ---------- Compound only ----------
await as(CLEANER);
let r = await q(`select public.staff_sign('in', 6.4305, 3.47, 10) as r`);
ok(r[0].r.place === "on_site", `cleaner inside the compound signs in (${r[0].r.distance_m} m)`);
await root();
const day = (await q(`select hours_group, due_in, due_out from public.staff_attendance where user_id = $1`, [CLEANER]))[0];
ok(day.hours_group === "cleaner" && String(day.due_in).startsWith("06:45"), "the cleaner's day keeps the cleaner's times");
await as(SECURITY);
ok(await fails(`select public.staff_sign('in', 6.44, 3.47, 8)`, [], "compound|school"), "security 1.1 km away is refused");
ok(await fails(`select public.staff_sign('in')`, [], "location"), "signing in without a location is refused");
ok((await q(`select public.staff_sign('in', 6.4314, 3.47, 30) as r`))[0].r.place === "on_site", "165 m with a 30 m reading: inside (150 m + 20 m wobble)");
await as(TEACHER);
ok(await fails(`select public.staff_sign('in', 6.4317, 3.47, 30)`, [], "compound|school"), "198 m is refused even with a poor reading (wobble capped at 20 m)");
await as(CLERK);
ok(await fails(`select public.staff_sign('in', 6.4317, 3.47, 400)`, [], "precise"), "a very rough reading gets the 'precise location' advice");
ok((await q(`select public.staff_sign('in', 6.4302, 3.47, 15) as r`))[0].r.place === "on_site", "clerk inside signs in");
await as(PARENT);
ok(await fails(`select public.staff_sign('in', 6.43, 3.47, 5)`, [], "only staff"), "parent still cannot sign in");

// Who sees what in staff attendance
await as(CLEANER);
ok((await q(`select user_id from public.staff_attendance`)).length === 1, "cleaner sees only their own day");
ok((await q(`select * from public.staff_attendance_settings`)).length === 1, "cleaner can read the times");
ok(await fails(`update public.staff_attendance set signed_in_at = signed_in_at - interval '1 hour'`) || (await q(`select 1 from public.staff_attendance where signed_in_at < now() - interval '50 minutes'`)).length === 0, "cleaner cannot change their sign-in time");
await as(ADMIN);
ok((await q(`select user_id from public.staff_attendance`)).length === 3, "admin sees every day");
ok(await fails(`select public.staff_attendance_set_person($1, 'cleaner', true)`, [CLERK]) === false, "admin can put someone in the cleaners' group");

// ---------- Subject sections ----------
await root();
await db.exec(`
insert into public.classes (id, level, name) values ('${U(201)}','primary','YEAR4'), ('${U(202)}','secondary','JSS1'), ('${U(203)}','creche','Nursery');
insert into public.subjects (id, name, section) values ('${U(301)}','Literacy','school'), ('${U(302)}','BIOLOGY','college'), ('${U(303)}','YORUBA','both');
insert into public.academic_years (id, name, is_active) values ('${U(401)}','2026/2027', true);
insert into public.academic_terms (id, academic_year_id, name, is_active) values ('${U(402)}','${U(401)}','First Term', true);`);
await as(ADMIN);
ok(await fails(`insert into public.class_subjects (class_id, subject_id) values ($1, $2)`, [U(201), U(302)], "college|section"), "college subject refused on a primary class");
ok(await fails(`insert into public.class_subjects (class_id, subject_id) values ($1, $2)`, [U(202), U(301)], "primary|section"), "primary subject refused on a college class");
await q(`insert into public.class_subjects (class_id, subject_id) values ($1,$2),($1,$3),($4,$3)`, [U(201), U(301), U(303), U(202)]);
ok((await q(`select 1 from public.class_subjects where class_id = $1 and subject_id = $2`, [U(202), U(303)])).length === 1, "a 'both' subject fits a college class");
ok((await q(`select 1 from public.class_subjects where class_id = $1 and subject_id = $2`, [U(201), U(303)])).length === 1, "a 'both' subject fits a primary class");
ok(await fails(`update public.subjects set section = 'college' where id = $1`, [U(303)], "assigned|section|class"), "Yoruba can't become college-only while a primary class takes it");
ok(await fails(`select public.ensure_result_sheet($1, $2, $3, '[{"title":"1st CA","max_score":20}]'::jsonb)`, [U(201), U(302), U(402)], "isn't assigned"), "no result sheet for a subject the class doesn't take");
const made = await q(`select public.ensure_result_sheet($1, $2, $3, '[{"title":"1st CA","max_score":20,"group":"ca"}]'::jsonb) n`, [U(201), U(301), U(402)]).catch((e) => [{ n: "error: " + e.message }]);
ok(typeof made[0].n === "number" && made[0].n >= 1, `a sheet opens for an assigned subject (${made[0].n})`);

console.log(failures ? `\n${failures} FAILED` : "\nall checks passed");
process.exit(failures ? 1 : 0);

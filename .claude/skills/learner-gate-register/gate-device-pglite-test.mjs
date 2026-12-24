// PGlite test for 20261224_gate_device.sql (one approved gate device).
// Needs @electric-sql/pglite: copy this file, pglite-full-schema.mjs and pglite-split.mjs (supabase-migration skill)
// to a scratch folder with the package installed, then:
// node gate-device-pglite-test.mjs docs/schema.sql docs/migrations/20261218d_learner_gate_register.sql docs/migrations/20261224_gate_device.sql
import fs from "fs";
import { load, U } from "./pglite-full-schema.mjs";
const [, , , older, mig] = process.argv;
const db = await load([mig]);
let failures = 0, n = 0;
const ok = (name, cond, extra = "") => { n++; console.log(`${cond ? "PASS" : "FAIL"} ${name}${extra ? ` — ${extra}` : ""}`); if (!cond) failures++; };
const as = async (uid, fn) => {
  await db.exec(`reset role; set test.uid = '${uid === "anon" ? "" : uid}'; ${uid === "anon" ? "set role anon" : "set role authenticated"};`);
  try { return await fn(); } finally { await db.exec("reset role; set test.uid = '';"); }
};
const q = async (sql) => (await db.query(sql)).rows;
const fails = async (sql) => { try { await db.query(sql); return null; } catch (e) { return e.message; } };
const roles = { ADMIN: [1, "admin"], SEC: [2, "security"], TEACHER: [3, "teacher"], PARENT: [4, "parent"], STUDENT: [5, "student"], CLEAN: [6, "cleaner"], FRONT: [7, "front_desk"] };
const R = Object.fromEntries(Object.entries(roles).map(([k, [i]]) => [k, U(i)]));
const JSS1 = U(101);
await db.exec(`set session_replication_role = replica;
${Object.values(roles).map(([i, r]) => `insert into auth.users(id,email) values ('${U(i)}','u${i}'); insert into public.profiles(id,email,full_name,role) values ('${U(i)}','u${i}','${r} person','${r}') on conflict (id) do update set role=excluded.role, full_name=excluded.full_name;`).join("\n")}
insert into public.classes(id, level, name, section) values ('${JSS1}','secondary','JSS1','junior_secondary');
insert into public.students(id, first_name, last_name, class_id, status, level, admission_number) values
${Array.from({ length: 9 }, (_, i) => `('${U(500 + i)}','L${i}','Test','${JSS1}','active','secondary','GRE/2026/10${i}')`).join(",")};
insert into public.staff_attendance_sites(id, name, latitude, longitude, radius_m, active) values ('${U(801)}','School', 6.4300, 3.4700, 80, true);
update public.learner_gate_settings set opens_at='00:00', arrive_by='23:58', gate_closes='23:59';
set session_replication_role = origin;`);
const near = "6.4302, 3.4701", far = "6.4320, 3.4700";
const sign = (dev, i, where, acc) => `select public.learner_gate_sign_device('${dev}', '${U(500 + i)}', 'in', ${where}, ${acc}) as j`;
let r, m;

console.log("\n== Who may do what");
for (const [k, id] of Object.entries(R)) {
  if (k === "ADMIN") continue;
  m = await as(id, () => fails(`select public.learner_gate_device_code('x', 100)`));
  ok(`${k} can't make a code`, /Only admins/.test(m ?? ""));
  m = await as(id, () => fails(`select public.learner_gate_device_off('${U(9)}')`));
  ok(`${k} can't switch the device off`, /Only admins/.test(m ?? ""));
  m = await as(id, () => fails(`select public.learner_gate_device_limit('${U(9)}', 200)`));
  ok(`${k} can't change the limit`, /Only admins/.test(m ?? ""));
  if (k !== "SEC") {
    m = await as(id, () => fails(`select public.learner_gate_device_pair('12345678')`));
    ok(`${k} can't use a code`, /security staff and admins/.test(m ?? ""));
    m = await as(id, () => fails(sign("abc", 0, near, 10)));
    ok(`${k} can't sign a learner as the device`, /security staff and admins/.test(m ?? ""));
    m = await as(id, () => fails(`select public.learner_gate_device_status('abc')`));
    ok(`${k} can't ask about a device`, /security staff and admins/.test(m ?? ""));
  }
}
for (const f of ["learner_gate_device_code('x',100)", "learner_gate_device_pair('1')", "learner_gate_device_status('1')", `learner_gate_device_off('${U(9)}')`, `learner_gate_sign_device('x','${U(500)}','in',1,1,1)`]) {
  m = await as("anon", () => fails(`select public.${f}`));
  ok(`signed out: ${f.split("(")[0]} refused`, /permission denied/.test(m ?? ""));
}
m = await as(R.ADMIN, () => fails(`select public.learner_gate_record('${U(500)}','in',1,null,null,null,null)`));
ok("nobody can call the inner function that skips the location check", /permission denied/.test(m ?? ""));
m = await as(R.SEC, () => fails(`insert into public.learner_gate_devices(name, token_hash) values ('mine','x')`));
ok("Security can't write the device table", /permission denied/.test(m ?? ""));
m = await as(R.ADMIN, () => fails(`update public.learner_gate_devices set max_accuracy_m = 200`));
ok("an admin can't write the table directly either", /permission denied/.test(m ?? ""));

console.log("\n== The code");
m = await as(R.ADMIN, () => fails(`select public.learner_gate_device_code('iPad', 500)`));
ok("a limit over 200 m refused", /50 m to 200 m/.test(m ?? ""));
r = await as(R.ADMIN, () => q(`select public.learner_gate_device_code('Security post iPad', 100) as j`));
const code1 = r[0].j.code;
ok("8 digit code", /^\d{8}$/.test(code1));
r = await as(R.SEC, () => q(`select count(*)::int n from public.learner_gate_devices`).catch((e) => [{ n: e.message }]));
ok("Security sees no device rows", r[0].n === 0, String(r[0].n));
m = await as(R.ADMIN, () => fails(`select code_hash from public.learner_gate_devices`));
ok("admins can't read the scrambled code", /permission denied/.test(m ?? ""));
r = await q(`select code_hash, detail from public.learner_gate_devices, public.learner_gate_events e where e.action='device_code'`);
ok("the code itself is stored nowhere", !JSON.stringify(r).includes(code1));
const wrong = code1 === "00000000" ? "11111111" : "00000000";
r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${wrong}') as j`));
ok("wrong code refused with a message", r[0].j.ok === false && /isn't right/.test(r[0].j.error));
r = await q(`select code_wrong_tries t from public.learner_gate_devices`);
ok("the wrong try is counted", r[0].t === 1);
for (let i = 0; i < 4; i++) r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${wrong}') as j`));
ok("fifth wrong try says so", /Too many/.test(r[0].j.error), r[0].j.error);
r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${code1}') as j`));
ok("after five wrong tries even the right code is dead", r[0].j.ok === false);
r = await as(R.ADMIN, () => q(`select public.learner_gate_device_code('Security post iPad', 100) as j`));
const code2 = r[0].j.code;
await db.exec(`update public.learner_gate_devices set code_expires_at = now() - interval '1 minute' where off_at is null`);
r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${code2}') as j`));
ok("a code older than 15 minutes is dead", r[0].j.ok === false);
r = await as(R.ADMIN, () => q(`select public.learner_gate_device_code('Security post iPad', 100) as j`));
const code3 = r[0].j.code;
r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${code3.slice(0, 4)} ${code3.slice(4)}') as j`));
const tok = r[0].j.token;
ok("the right code (typed with a space) approves the iPad", r[0].j.ok === true && tok.length === 64 && r[0].j.max_accuracy_m === 100);
r = await q(`select token_hash from public.learner_gate_devices where off_at is null`);
ok("only a scrambled copy of the secret is kept", r[0].token_hash !== tok);
r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${code3}') as j`));
ok("the code works once", r[0].j.ok === false);

console.log("\n== Signing learners");
r = await as(R.SEC, () => q(sign(tok, 0, near, 90)));
ok("gate iPad at 90 m accepted", r[0].j.name === "L0 Test");
m = await as(R.SEC, () => fails(`select public.learner_gate_sign('${U(501)}','in',${near},90)`));
ok("any other device at 90 m still refused", /needs 50 m or better/.test(m ?? ""), m ?? "");
m = await as(R.SEC, () => fails(sign("not-the-secret", 1, near, 90)));
ok("a made-up device secret gets the 50 m rule", /needs 50 m or better/.test(m ?? ""));
m = await as(R.SEC, () => fails(sign("", 1, near, 90)));
ok("an empty secret gets the 50 m rule", /needs 50 m or better/.test(m ?? ""));
m = await as(R.SEC, () => fails(sign(tok, 1, near, 101)));
ok("gate iPad past its limit refused", /limit is 100 m/.test(m ?? ""), m ?? "");
m = await as(R.SEC, () => fails(sign(tok, 1, near, "null")));
ok("gate iPad with an unknown accuracy refused", /unknown/.test(m ?? ""));
m = await as(R.SEC, () => fails(sign(tok, 1, far, 90)));
ok("gate iPad outside the compound refused", /inside the school compound/.test(m ?? ""), m ?? "");
m = await as(R.SEC, () => fails(sign(tok, 1, "null, null", "null")));
ok("gate iPad with no location refused", /location is needed/.test(m ?? ""));
m = await as(R.SEC, () => fails(sign(tok, 0, near, 90)));
ok("the once-a-day rule still holds", /already signed in/.test(m ?? ""));
m = await as(R.TEACHER, () => fails(sign(tok, 1, near, 10)));
ok("a teacher holding the real secret still can't sign", /security staff and admins/.test(m ?? ""));
m = await as(R.SEC, () => fails(`select public.staff_sign('in', ${near}, 90)`));
ok("staff sign-in at 90 m still refused, on the iPad too", /needs 50 m or better/.test(m ?? ""));
r = await as(R.SEC, () => q(`select public.staff_sign('in', ${near}, 30) as j`));
ok("staff sign-in at 30 m still works", r[0].j.place === "on_site");
r = await as(R.SEC, () => q(`select public.learner_gate_sign('${U(502)}','in',${near},30) as j`));
ok("another device at 30 m still works", r[0].j.name === "L2 Test");
r = await q(`select detail from public.learner_gate_events where student_id in ('${U(500)}','${U(502)}') order by created_at`);
ok("the log shows the device and accuracy", r[0].detail.gate_device === "Security post iPad" && r[0].detail.accuracy_m === 90 && !r[1].detail.gate_device);
r = await as(R.ADMIN, () => q(`select id, last_accuracy_m from public.learner_gate_devices where off_at is null`));
const dev = r[0].id;
ok("admins see the last reading", r[0].last_accuracy_m === 90);

console.log("\n== Limit, replacing, switching off");
await as(R.ADMIN, () => q(`select public.learner_gate_device_limit('${dev}', 200)`));
r = await as(R.SEC, () => q(sign(tok, 3, near, 170)));
ok("after raising the limit, 170 m accepted", r[0].j.name === "L3 Test");
r = await as(R.ADMIN, () => q(`select public.learner_gate_device_code('New iPad', 100) as j`));
r = [r[0], ...(await as(R.SEC, () => q(`select public.learner_gate_device_status('${tok}') as j`)))];
ok("the first iPad keeps working while a new code waits", r[1].j.approved === true);
r = await as(R.SEC, () => q(`select public.learner_gate_device_pair('${r[0].j.code}') as j`));
const tok2 = r[0].j.token;
r = await as(R.SEC, () => q(`select public.learner_gate_device_status('${tok}') as j`));
ok("approving another device switches the first off", r[0].j.approved === false);
m = await as(R.SEC, () => fails(sign(tok, 4, near, 90)));
ok("...and it is back on the 50 m rule", /needs 50 m or better/.test(m ?? ""));
m = await fails(`insert into public.learner_gate_devices(name, token_hash) values ('third','zz')`);
ok("the database itself allows only one approved device", /learner_gate_devices_one_approved/.test(m ?? ""));
const dev2 = (await q(`select id from public.learner_gate_devices where off_at is null`))[0].id;
await as(R.ADMIN, () => q(`select public.learner_gate_device_off('${dev2}')`));
await as(R.ADMIN, () => q(`select public.learner_gate_device_off('${dev2}')`));
m = await as(R.SEC, () => fails(sign(tok2, 4, near, 90)));
ok("switched off: refused on the next entry", /needs 50 m or better/.test(m ?? ""));
r = await as(R.SEC, () => q(sign(tok2, 4, near, 40)));
ok("switched off: still works like any device at 40 m", r[0].j.name === "L4 Test");
r = await q(`select count(*)::int n from public.learner_gate_events where action='device_off'`);
ok("pressing off twice logs once", r[0].n === 1);
r = await as(R.SEC, () => q(`select count(*)::int n from public.learner_gate_events`));
ok("Security can't read the log", r[0].n === 0);
r = await q(`select string_agg(detail::text,' ') t from public.learner_gate_events`);
ok("no secret or code in the log", ![tok, tok2, code1, code2, code3].some((x) => r[0].t.includes(x)));

console.log("\n== Safe to run again");
const before = (await q(`select count(*)::int n from public.learner_gate_devices`))[0].n;
await db.exec(fs.readFileSync(mig, "utf8"));
ok("run twice, nothing lost", (await q(`select count(*)::int n from public.learner_gate_devices`))[0].n === before);
await db.exec(fs.readFileSync(older, "utf8"));
r = await as(R.SEC, () => q(`select public.learner_gate_sign('${U(505)}','in',${near},30) as j`));
ok("re-running the older gate file breaks nothing", r[0].j.name === "L5 Test");
console.log(`\n${n - failures}/${n} passed`);
process.exit(failures ? 1 : 0);

// PGlite test for 20261225_email_job_fix.sql (the 5-minute email job and the old waiting emails).
// Needs @electric-sql/pglite: copy this file, pglite-full-schema.mjs and pglite-split.mjs (supabase-migration skill) to
// a scratch folder with the package installed, then:
// node email-job-pglite-test.mjs docs/schema.sql docs/migrations/20261225_email_job_fix.sql
import fs from "fs";
import { load, U } from "./pglite-full-schema.mjs";

const mig = fs.readFileSync(process.argv[3], "utf8");
const db = await load([]);
let failures = 0;
let n = 0;
const ok = (name, cond, extra = "") => {
  n++;
  console.log(`${cond ? "PASS" : "FAIL"} ${name}${extra ? ` — ${extra}` : ""}`);
  if (!cond) failures++;
};
const q = async (sql) => (await db.query(sql)).rows;
const fails = async (sql) => {
  try {
    await db.exec(sql);
    return null;
  } catch (e) {
    return e.message;
  }
};

// Stand-ins that record what the job would do.
await db.exec(`
create table if not exists cron.job (jobid bigserial primary key, jobname text unique, schedule text, command text, active boolean default true);
create or replace function cron.schedule(a text, b text, c text) returns bigint language sql as $f$
  insert into cron.job(jobname, schedule, command) values (a, b, c) on conflict (jobname) do update set schedule = b, command = c returning jobid $f$;
create or replace function cron.unschedule(a bigint) returns boolean language sql as $f$ delete from cron.job where jobid = a returning true $f$;
create table net.calls (url text, headers jsonb);
create or replace function net.http_post(url text, body jsonb default null, params jsonb default null, headers jsonb default null, timeout_milliseconds int default null)
  returns bigint language sql as $f$ insert into net.calls values (url, headers); select 1::bigint $f$;
select cron.schedule('send-school-emails', '*/5 * * * *', 'old PASTE_CRON_SECRET_HERE job');
select cron.schedule('send-phone-notifications', '*/5 * * * *', 'untouched');
`);

const TEACHER = U(1), HEAD = U(2), PARENT = U(3);
await db.exec(`set session_replication_role = replica;
insert into auth.users(id, email) values ('${TEACHER}','t@test'),('${HEAD}','h@test'),('${PARENT}','p@test');
insert into public.profiles(id, email, full_name, role) values ('${TEACHER}','t@test','Teacher','teacher'),('${HEAD}','h@test','Head','teacher'),('${PARENT}','p@test','Parent','parent')
  on conflict (id) do update set role = excluded.role;
insert into public.email_outbox(user_id, to_email, category, subject, heading, status, created_at) values
 ('${TEACHER}','t@test','exam','old exam','x','queued','2026-12-09 11:33+01'),
 ('${PARENT}','p@test','notification','old notice','x','queued','2026-12-09 23:59+01'),
 ('${TEACHER}','t@test','exam','new exam','x','queued','2026-12-10 00:01+01'),
 ('${PARENT}','p@test','message','old message','x','queued','2026-12-01 10:00+01'),
 ('${TEACHER}','t@test','exam','already sent','x','sent','2026-12-01 10:00+01'),
 ('${HEAD}','h@test','results','reminder with nothing left to sign','x','queued','2026-12-21 07:15+01');
set session_replication_role = origin;`);

console.log("\n== No password stored yet");
let m = await fails(mig);
ok("stops with a plain message", /not in Supabase Vault yet/.test(m ?? ""), m ?? "");
await db.exec("rollback").catch(() => {});
let r = await q(`select command from cron.job where jobname = 'send-school-emails'`);
ok("...and the old job is untouched", r.length === 1 && /PASTE/.test(r[0].command));
r = await q(`select count(*)::int c from public.email_outbox where status = 'skipped'`);
ok("...and no email was cancelled", r[0].c === 0);

console.log("\n== The update");
const SECRET = "test-secret-0123456789";
await db.exec(`insert into vault.decrypted_secrets values ('greenfield_cron_secret', '${SECRET}')`);
m = await fails(mig);
ok("runs", m === null, m ?? "");
r = await q(`select jobname, command, schedule from cron.job order by jobname`);
ok("one email job, every 5 minutes", r.filter((x) => x.jobname === "send-school-emails").length === 1 && r[1].schedule === "*/5 * * * *");
ok("the phone notification job is untouched", r.find((x) => x.jobname === "send-phone-notifications").command === "untouched");
ok("no password or placeholder in the job", !r.some((x) => x.command.includes(SECRET) || x.command.includes("PASTE")));
r = await q(`select prosrc from pg_proc where proname = 'email_kick'`);
ok("no password in the function", !r[0].prosrc.includes(SECRET));
r = await q(`select subject, status, last_error from public.email_outbox`);
const st = (s) => r.find((x) => x.subject === s)?.status;
ok("old exam email cancelled", st("old exam") === "skipped");
ok("notice from late on 9 Dec cancelled", st("old notice") === "skipped");
ok("exam email from 10 Dec kept", st("new exam") === "queued");
ok("other kinds of email kept", st("old message") === "queued");
ok("sent emails untouched", st("already sent") === "sent");
ok("out-of-date signing reminder cancelled", st("reminder with nothing left to sign") === "skipped");
ok("nothing deleted", r.length >= 6);

console.log("\n== What the job does");
await db.exec(`select public.email_kick()`);
r = await q(`select * from net.calls`);
ok("calls the website once", r.length === 1);
ok("at the www address", r[0]?.url === "https://www.greenfieldschool.ng/api/email/send");
ok("with the stored password", r[0]?.headers.Authorization === `Bearer ${SECRET}`);
await db.exec(`update public.email_outbox set status = 'skipped' where status = 'queued'; select public.email_kick()`);
r = await q(`select count(*)::int c from net.calls`);
ok("doesn't call when nothing is waiting", r[0].c === 1);
for (const role of ["anon", "authenticated"]) {
  await db.exec(`set role ${role}`);
  m = await fails(`select public.email_kick()`);
  await db.exec("reset role");
  ok(`${role} can't start the job`, /permission denied/.test(m ?? ""));
}

console.log("\n== Safe to run again");
await db.exec(`insert into public.email_outbox(user_id, to_email, category, subject, heading) values ('${TEACHER}','t@test','exam','today','x')`);
m = await fails(mig);
ok("runs twice", m === null, m ?? "");
r = await q(`select (select count(*)::int from cron.job where jobname = 'send-school-emails') jobs, (select status from public.email_outbox where subject = 'today') today`);
ok("still one job, and today's email is kept", r[0].jobs === 1 && r[0].today === "queued");
console.log(`\n${n - failures}/${n} passed`);
process.exit(failures ? 1 : 0);

// PGlite test for 20261212_report_comment_log.sql: comment changes are logged, signatures end, counts per role.
// node comment-log-test.mjs <schema.sql> <20261210 migration> <20261211 migration> <20261212 migration>
import { load, U } from "./pglite-full-schema.mjs";
import fs from "fs";

const [, , , signingFile, viewersFile, commentsFile] = process.argv;
const db = await load([signingFile, viewersFile, commentsFile]);
let failures = 0;
const ok = (name, cond, extra = "") => {
  console.log(`${cond ? "PASS" : "FAIL"} ${name}${extra ? ` — ${extra}` : ""}`);
  if (!cond) failures++;
};
const as = async (uid, fn) => {
  await db.exec(`reset role; set test.uid = '${uid ?? ""}'; ${uid === "anon" ? "set role anon" : "set role authenticated"};`);
  try {
    return await fn();
  } finally {
    await db.exec("reset role; set test.uid = '';");
  }
};
const q = async (sql) => (await db.query(sql)).rows;
const fails = async (sql) => {
  try {
    await db.query(sql);
    return null;
  } catch (e) {
    return e.message;
  }
};

const ADMIN = U(1), CT = U(2), SUBJ = U(3), HEAD = U(4), OTHER = U(5), PARENT = U(6);
const JSS1 = U(101), JSS2 = U(102);
const YEAR = U(201), TERM = U(202), MATHS = U(301);
const A = U(501), B = U(502), C = U(503), D = U(504);
const PNG = "data:image/png;base64,iVBORw0KGgo=";

await db.exec(`
set session_replication_role = replica;
insert into auth.users(id, email) values ('${ADMIN}','a'),('${CT}','b'),('${SUBJ}','c'),('${HEAD}','d'),('${OTHER}','e'),('${PARENT}','f');
insert into public.profiles(id, email, full_name, role) values
 ('${ADMIN}','a','Admin','admin'),('${CT}','b','Class T','teacher'),('${SUBJ}','c','Subject T','teacher'),('${HEAD}','d','Principal','teacher'),
 ('${OTHER}','e','Other T','teacher'),('${PARENT}','f','Parent','parent')
 on conflict (id) do update set role = excluded.role;
insert into public.classes(id, level, name, section) values ('${JSS1}','secondary','JSS1','junior_secondary'),('${JSS2}','secondary','JSS2','junior_secondary');
insert into public.academic_years(id, name) values ('${YEAR}','2026/2027');
insert into public.academic_terms(id, academic_year_id, name) values ('${TERM}','${YEAR}','First term');
insert into public.subjects(id, name) values ('${MATHS}','Mathematics');
insert into public.students(id, first_name, last_name, class_id, status, level) values
 ('${A}','Ada','One','${JSS1}','active','secondary'),('${B}','Bola','Two','${JSS1}','active','secondary'),('${C}','Chi','Three','${JSS1}','inactive','secondary'),('${D}','Dayo','Four','${JSS2}','active','secondary');
set session_replication_role = origin;
insert into public.teacher_class_assignments(teacher_id, class_id, active) values ('${CT}','${JSS1}',true);
insert into public.teacher_subject_assignments(teacher_id, class_id, subject_id, active) values ('${SUBJ}','${JSS1}','${MATHS}',true);
insert into public.result_signatories(class_id, user_id) values ('${JSS1}','${HEAD}');
`).catch((e) => {
  console.log("SEED ERROR", e.message);
  process.exit(1);
});

const signBoth = () =>
  db.exec(`
  update public.result_signoffs set ended_at = now(), ended_reason = 'test reset' where ended_at is null;
  insert into public.result_signoffs(class_id, class_name, academic_term_id, line, signed_by, signed_name, signed_title, signature)
   values ('${JSS1}','JSS1','${TERM}','class_teacher','${CT}','Class T','Class Teacher','${PNG}'),
          ('${JSS1}','JSS1','${TERM}','head','${HEAD}','Principal','Principal','${PNG}');`);
const current = async () => (await q(`select line from public.result_signoffs where ended_at is null and class_id = '${JSS1}' order by line`)).map((r) => r.line).join(",");
const lastReason = async () => (await q(`select ended_reason from public.result_signoffs where ended_reason <> 'test reset' order by ended_at desc, line limit 1`))[0]?.ended_reason;
const logs = async (action) => (await q(`select * from public.result_audit_log where action like 'comment_%' ${action ? `and action = '${action}'` : ""} order by id`));
const upsertCt = (student, text) =>
  as(CT, () =>
    q(`insert into public.report_card_comments(student_id, academic_term_id, academic_year_id, class_id, class_teacher_comment)
       values ('${student}','${TERM}','${YEAR}','${JSS1}',${text === null ? "null" : `'${text}'`})
       on conflict (student_id, academic_term_id) do update set class_teacher_comment = excluded.class_teacher_comment`)
  );

// 1. Logging
await signBoth();
await upsertCt(A, "Ada worked hard.");
let L = await logs();
ok("new comment is logged once as comment_added", L.length === 1 && L[0].action === "comment_added", JSON.stringify(L.map((x) => x.action)));
ok("log keeps who, learner, line and wording", L[0]?.actor_name === "Class T" && L[0]?.student_id === A && L[0]?.detail?.line === "class_teacher" && L[0]?.detail?.new === "Ada worked hard.");
ok("class teacher comment ends both signatures", (await current()) === "");
ok("reason says comments changed", (await lastReason()) === "Comments changed after signing", await lastReason());

await upsertCt(A, "Ada worked hard.");
ok("saving the same wording again logs nothing", (await logs()).length === 1);
await upsertCt(A, "Ada worked very hard.");
L = await logs("comment_changed");
ok("changed wording logged with old and new (upsert path, once)", L.length === 1 && L[0].detail.old === "Ada worked hard." && L[0].detail.new === "Ada worked very hard.");
await upsertCt(A, "   ");
ok("blanking a comment is logged as comment_removed", (await logs("comment_removed")).length === 1);

await signBoth();
await as(ADMIN, () =>
  q(`insert into public.report_card_comments(student_id, academic_term_id, class_id, head_comment) values ('${B}','${TERM}','${JSS1}','A good term.')
     on conflict (student_id, academic_term_id) do update set head_comment = excluded.head_comment`)
);
ok("head comment ends only the head signature", (await current()) === "class_teacher", await current());
L = await logs();
ok("head comment logged with line head", L[L.length - 1]?.detail?.line === "head" && L[L.length - 1]?.actor_name === "Admin");

await signBoth();
await db.exec(`set test.uid = '${ADMIN}'; select public.log_result_event('score_changed', '${JSS1}', '${MATHS}', '${TERM}'); set test.uid = '';`);
ok("score changes still end both signatures", (await current()) === "" && (await lastReason()) === "Results changed after signing");

await signBoth();
await db.exec(`set test.uid = '${ADMIN}'; select public.log_result_event('published', '${JSS1}', null, '${TERM}'); set test.uid = '';`);
ok("other log entries leave signatures alone", (await current()) === "class_teacher,head");

ok("class teacher still can't write the head comment", Boolean(await as(CT, () => fails(`update public.report_card_comments set head_comment = 'x' where student_id = '${B}'`))));
await db.exec(`delete from public.report_card_comments where student_id = '${B}'`);
ok("deleting a comment row logs the removal", (await logs("comment_removed")).length >= 2);

// 2. Who reads the comment log
const seen = async (uid) => (await as(uid, () => q(`select count(*)::int n from public.result_audit_log where action like 'comment_%'`)))[0].n;
const total = (await logs()).length;
ok("admin reads every comment entry", (await seen(ADMIN)) === total);
ok("class teacher reads their class's comment entries", (await seen(CT)) === total);
ok("subject teacher doesn't read comment wording", (await seen(SUBJ)) === 0);
ok("parent reads none", (await seen(PARENT)) === 0);
ok("nobody can write the log directly", Boolean(await as(CT, () => fails(`insert into public.result_audit_log(action) values ('comment_added')`))));

// 3. Counts
await upsertCt(A, "Ada worked hard.");
const counts = async (uid) =>
  (await as(uid, () => q(`select class_id, learners, class_teacher_done, head_done from public.result_comment_counts('${TERM}', array['${JSS1}','${JSS2}']::uuid[]) order by class_id`)));
let c = await counts(ADMIN);
ok("admin gets both classes", c.length === 2);
const j1 = c.find((r) => r.class_id === JSS1);
ok("inactive learners aren't counted; comments counted", j1?.learners === 2 && j1?.class_teacher_done === 1 && j1?.head_done === 0, JSS1 && JSON.stringify(j1));
ok("class teacher gets only JSS1", (await counts(CT)).map((r) => r.class_id).join() === JSS1);
ok("subject teacher gets JSS1 (view only)", (await counts(SUBJ)).map((r) => r.class_id).join() === JSS1);
ok("principal gets JSS1", (await counts(HEAD)).map((r) => r.class_id).join() === JSS1);
ok("unrelated teacher gets none", (await counts(OTHER)).length === 0);
ok("parent gets none", (await counts(PARENT)).length === 0);
ok("signed-out can't call it", Boolean(await as("anon", () => fails(`select * from public.result_comment_counts('${TERM}', array['${JSS1}']::uuid[])`))));

let again = null;
try {
  await db.exec(fs.readFileSync(commentsFile, "utf8"));
} catch (e) {
  again = e.message;
}
ok("migration runs a second time", !again, again ?? "");

console.log(failures ? `\n${failures} FAILED` : "\nALL PASSED");
process.exit(failures ? 1 : 0);

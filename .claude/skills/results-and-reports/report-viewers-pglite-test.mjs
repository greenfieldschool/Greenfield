// PGlite test for 20261211_report_card_viewers.sql: who may view a class's report cards and published results.
// node report-viewers-test.mjs <repo>/docs/schema.sql <20261210_result_signing.sql> <20261211_report_card_viewers.sql>
import { load, U } from "./pglite-full-schema.mjs";
import fs from "fs";

const [, , , signingFile, viewersFile] = process.argv;
const db = await load([signingFile, viewersFile]);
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

const ADMIN = U(1), CT = U(2), SUBJ = U(3), HEAD = U(4), OTHER = U(5), PARENT = U(6), FRONT = U(7), NURSE = U(8), OLDSUBJ = U(9);
const JSS1 = U(101), JSS2 = U(102);
const YEAR = U(201), TERM = U(202), MATHS = U(301);
const PNG = "data:image/png;base64,iVBORw0KGgo=";

await db.exec(`
set session_replication_role = replica;
insert into auth.users(id, email) values ('${ADMIN}','a'),('${CT}','b'),('${SUBJ}','c'),('${HEAD}','d'),('${OTHER}','e'),('${PARENT}','f'),('${FRONT}','g'),('${NURSE}','h'),('${OLDSUBJ}','i');
insert into public.profiles(id, email, full_name, role) values
 ('${ADMIN}','a','Admin','admin'),('${CT}','b','Class T','teacher'),('${SUBJ}','c','Subject T','teacher'),('${HEAD}','d','Principal','teacher'),
 ('${OTHER}','e','Other T','teacher'),('${PARENT}','f','Parent','parent'),('${FRONT}','g','Front','front_desk'),('${NURSE}','h','Nurse','nurse'),
 ('${OLDSUBJ}','i','Old Subject T','teacher')
 on conflict (id) do update set role = excluded.role;
set session_replication_role = origin;
insert into public.classes(id, level, name) values ('${JSS1}','secondary','JSS1'),('${JSS2}','secondary','JSS2');
insert into public.academic_years(id, name) values ('${YEAR}','2026/2027');
insert into public.academic_terms(id, academic_year_id, name) values ('${TERM}','${YEAR}','First term');
insert into public.subjects(id, name) values ('${MATHS}','Mathematics');
insert into public.teacher_class_assignments(teacher_id, class_id, active) values ('${CT}','${JSS1}',true);
insert into public.teacher_subject_assignments(teacher_id, class_id, subject_id, active) values ('${SUBJ}','${JSS1}','${MATHS}',true),('${OLDSUBJ}','${JSS1}','${MATHS}',false);
insert into public.result_signatories(class_id, user_id) values ('${JSS1}','${HEAD}');
insert into public.published_results(class_id, class_name, class_level, academic_term_id, term_name, published_at, report)
 values ('${JSS1}','JSS1','secondary','${TERM}','First term', now(), '{}'),('${JSS2}','JSS2','secondary','${TERM}','First term', now(), '{}');
insert into public.result_signoffs(class_id, class_name, academic_term_id, line, signed_by, signed_name, signed_title, signature)
 values ('${JSS1}','JSS1','${TERM}','head','${HEAD}','Principal','Principal','${PNG}'),('${JSS2}','JSS2','${TERM}','head','${ADMIN}','Admin','Principal','${PNG}');
`).catch((e) => {
  console.log("SEED ERROR", e.message);
  process.exit(1);
});

const canView = async (uid, cls) => (await as(uid, () => q(`select public.can_view_class_reports('${cls}') v`)))[0].v;
ok("admin views JSS1", (await canView(ADMIN, JSS1)) === true);
ok("class teacher views JSS1", (await canView(CT, JSS1)) === true);
ok("subject teacher views JSS1", (await canView(SUBJ, JSS1)) === true);
ok("principal (signer) views JSS1", (await canView(HEAD, JSS1)) === true);
ok("subject teacher can't view JSS2", (await canView(SUBJ, JSS2)) === false);
ok("principal can't view JSS2 (not theirs)", (await canView(HEAD, JSS2)) === false);
ok("unrelated teacher can't view JSS1", (await canView(OTHER, JSS1)) === false);
ok("teacher whose subject assignment ended can't view", (await canView(OLDSUBJ, JSS1)) === false);
ok("parent can't view", (await canView(PARENT, JSS1)) === false);
ok("front desk can't view report cards (unchanged)", (await canView(FRONT, JSS1)) === false);
ok("nurse can't view", (await canView(NURSE, JSS1)) === false);
ok("null class is never viewable", (await canView(SUBJ, "00000000-0000-0000-0000-000000000000")) === false);
ok("signed-out can't call it", Boolean(await as("anon", () => fails(`select public.can_view_class_reports('${JSS1}')`))));

const archive = async (uid) => (await as(uid, () => q(`select class_name from public.published_results order by class_name`))).map((r) => r.class_name).join(",");
ok("admin sees both published", (await archive(ADMIN)) === "JSS1,JSS2");
ok("front desk sees both published (unchanged)", (await archive(FRONT)) === "JSS1,JSS2");
ok("class teacher sees JSS1 published", (await archive(CT)) === "JSS1");
ok("subject teacher sees JSS1 published", (await archive(SUBJ)) === "JSS1");
ok("principal sees JSS1 published", (await archive(HEAD)) === "JSS1");
ok("unrelated teacher sees none", (await archive(OTHER)) === "");
ok("parent sees none", (await archive(PARENT)) === "");
ok("nurse sees none", (await archive(NURSE)) === "");
ok("nobody writes published copies", Boolean(await as(SUBJ, () => fails(`update public.published_results set class_name = 'x'`))) || (await q(`select count(*)::int n from public.published_results where class_name='x'`))[0].n === 0);

const sigs = async (uid) => (await as(uid, () => q(`select class_name from public.result_signoffs order by class_name`))).map((r) => r.class_name).join(",");
ok("subject teacher reads JSS1's signatures", (await sigs(SUBJ)) === "JSS1");
ok("principal reads JSS1's signatures", (await sigs(HEAD)) === "JSS1");
ok("unrelated teacher reads none", (await sigs(OTHER)) === "");
ok("parent reads none", (await sigs(PARENT)) === "");
ok("front desk reads both (unchanged)", (await sigs(FRONT)) === "JSS1,JSS2");
ok("signatures still can't be written", Boolean(await as(SUBJ, () => fails(`update public.result_signoffs set signed_name='x'`))) || (await q(`select count(*)::int n from public.result_signoffs where signed_name='x'`))[0].n === 0);

ok("viewing gives no new write: subject teacher still can't sign the head line", (await as(SUBJ, () => q(`select outcome from public.sign_class_results('${TERM}', array['${JSS1}'::uuid], 'head')`).catch((e) => [{ outcome: e.message }])))[0].outcome !== "signed");

let again = null;
try {
  await db.exec(fs.readFileSync(viewersFile, "utf8"));
} catch (e) {
  again = e.message;
}
ok("migration runs a second time", !again, again ?? "");

console.log(failures ? `\n${failures} FAILED` : "\nALL PASSED");
process.exit(failures ? 1 : 0);

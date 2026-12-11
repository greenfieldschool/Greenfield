// PGlite test for 20261210_result_signing.sql: sections, settings, signatories, signing, lapsing, privacy.
// node result-signing-test.mjs <repo>/docs/schema.sql <repo>/docs/migrations/20261210_result_signing.sql
import { load, U } from "./pglite-full-schema.mjs";
import fs from "fs";

const migration = process.argv[3];
const db = await load([migration]);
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
const q = async (sql, params) => (await db.query(sql, params)).rows;
const fails = async (sql, params) => {
  try {
    await db.query(sql, params);
    return null;
  } catch (e) {
    return e.message;
  }
};

const ADMIN = U(1), TA = U(2), TB = U(3), TC = U(4), PARENT = U(5), FRONT = U(6), TNOSIG = U(7);
const JSS1 = U(101), SSS1 = U(102), YEAR1 = U(103), ODD = U(104);
const YEAR = U(201), TERM = U(202), MATHS = U(301), ENG = U(302);
const PNG = "data:image/png;base64,iVBORw0KGgo=";

await db.exec(`
set session_replication_role = replica;
insert into auth.users(id, email) values
 ('${ADMIN}','a@x'),('${TA}','ta@x'),('${TB}','tb@x'),('${TC}','tc@x'),('${PARENT}','p@x'),('${FRONT}','f@x'),('${TNOSIG}','n@x');
insert into public.profiles(id, email, full_name, role) values
 ('${ADMIN}','a@x','Admin One','admin'),('${TA}','ta@x','Teacher A','teacher'),('${TB}','tb@x','Principal B','teacher'),
 ('${TC}','tc@x','Teacher C','teacher'),('${PARENT}','p@x','Parent P','parent'),('${FRONT}','f@x','Front F','front_desk'),
 ('${TNOSIG}','n@x','No Sig','teacher')
 on conflict (id) do update set role = excluded.role, full_name = excluded.full_name;
set session_replication_role = origin;
`);

// Classes inserted after the migration: the trigger gives them a section.
await db.exec(`
insert into public.classes(id, level, name) values
 ('${JSS1}','secondary','JSS1'),('${SSS1}','secondary','SSS1'),('${YEAR1}','primary','YEAR1'),('${ODD}','secondary','Year 10');
insert into public.academic_years(id, name) values ('${YEAR}','2026/2027');
insert into public.academic_terms(id, academic_year_id, name, starts_on, ends_on) values ('${TERM}','${YEAR}','First term','2026-09-07','2026-12-18');
insert into public.subjects(id, name) values ('${MATHS}','Mathematics'),('${ENG}','English');
insert into public.class_subjects(class_id, subject_id) values ('${JSS1}','${MATHS}'),('${JSS1}','${ENG}'),('${SSS1}','${MATHS}');
insert into public.teacher_class_assignments(teacher_id, class_id, active) values ('${TA}','${JSS1}',true),('${TNOSIG}','${JSS1}',true);
insert into public.staff_signatures(user_id, signature, signed_name) values
 ('${TA}','${PNG}','Teacher A'),('${TB}','${PNG}','Principal B'),('${TC}','${PNG}','Teacher C'),('${ADMIN}','${PNG}','Admin One');
`).catch((e) => {
  console.log("SEED ERROR", e.message);
  process.exit(1);
});

// 1. Sections
const secs = Object.fromEntries((await q(`select name, section from public.classes where id in ('${JSS1}','${SSS1}','${YEAR1}','${ODD}')`)).map((r) => [r.name, r.section]));
ok("JSS1 is junior secondary", secs.JSS1 === "junior_secondary");
ok("SSS1 is senior secondary", secs.SSS1 === "senior_secondary");
ok("YEAR1 is nursery & primary", secs.YEAR1 === "nursery_primary");
ok("odd secondary name defaults to junior", secs["Year 10"] === "junior_secondary");
ok("class_section_for: 'S.S. 2' is senior", (await q(`select public.class_section_for('secondary','S.S. 2') s`))[0].s === "senior_secondary");
await db.exec(`update public.classes set level = 'primary' where id = '${ODD}'`);
ok("a class moved to primary becomes nursery & primary", (await q(`select section from public.classes where id='${ODD}'`))[0].section === "nursery_primary");
await db.exec(`update public.classes set level = 'secondary' where id = '${ODD}'`);
ok("teacher can't move a class's section", Boolean(await as(TA, () => fails(`select public.set_class_section('${ODD}','senior_secondary')`))));
ok("admin moves a secondary class to senior", !(await as(ADMIN, () => fails(`select public.set_class_section('${ODD}','senior_secondary')`))));
ok("…and it sticks", (await q(`select section from public.classes where id='${ODD}'`))[0].section === "senior_secondary");
ok("admin can't put a secondary class in nursery & primary", Boolean(await as(ADMIN, () => fails(`select public.set_class_section('${ODD}','nursery_primary')`))));

// 2. Settings
const defaults = await q(`select * from public.result_section_settings order by section`);
ok("three sections seeded", defaults.length === 3);
ok("positions off and 2 top places by default", defaults.every((d) => d.show_positions === false && d.top_places === 2));
ok("titles seeded", defaults.find((d) => d.section === "nursery_primary").signatory_title === "Head Teacher");
ok("teacher can't change settings", Boolean(await as(TA, () => fails(`select public.set_result_section_settings('junior_secondary', true, true, 3, true, true, 'Principal', true)`))));
ok("teacher can't update the table directly", Boolean(await as(TA, () => fails(`update public.result_section_settings set show_positions = true`))));
ok("admin can't update the table directly either", Boolean(await as(ADMIN, () => fails(`update public.result_section_settings set show_positions = true`))));
ok("admin changes JSS settings", !(await as(ADMIN, () => fails(`select public.set_result_section_settings('junior_secondary', true, true, 3, false, true, 'Principal (Junior)', false)`))));
const jss = (await q(`select * from public.result_section_settings where section='junior_secondary'`))[0];
ok("JSS settings saved", jss.show_positions === true && jss.top_places === 3 && jss.award_best_in_subject === false && jss.signatory_title === "Principal (Junior)" && jss.print_signatures === false);
ok("bad top places refused", Boolean(await as(ADMIN, () => fails(`select public.set_result_section_settings('junior_secondary', true, true, 4, true, true, 'Principal', true)`))));
ok("settings change logged", (await q(`select count(*)::int n from public.result_signing_log where event='settings_changed' and section='junior_secondary'`))[0].n === 1);
await as(ADMIN, () => q(`select public.set_result_section_settings('junior_secondary', true, true, 3, false, true, 'Principal (Junior)', false)`));
ok("saving the same settings logs nothing new", (await q(`select count(*)::int n from public.result_signing_log where event='settings_changed'`))[0].n === 1);
await as(ADMIN, () => q(`select public.set_result_section_settings('junior_secondary', false, true, 2, true, true, 'Principal', true)`));
ok("staff read settings", (await as(TC, () => q(`select count(*)::int n from public.result_section_settings`)))[0].n === 3);
ok("parent reads no settings", (await as(PARENT, () => q(`select count(*)::int n from public.result_section_settings`)))[0].n === 0);
ok("signed-out can't read settings", Boolean(await as("anon", () => fails(`select * from public.result_section_settings`))));

// 3. Signatories
ok("teacher can't choose signatories", Boolean(await as(TA, () => fails(`select public.set_class_signatories(array['${JSS1}'::uuid], '${TA}')`))));
ok("a parent can't be a signatory", Boolean(await as(ADMIN, () => fails(`select public.set_class_signatories(array['${JSS1}'::uuid], '${PARENT}')`))));
ok("front desk can't be a signatory", Boolean(await as(ADMIN, () => fails(`select public.set_class_signatories(array['${JSS1}'::uuid], '${FRONT}')`))));
const n1 = (await as(ADMIN, () => q(`select public.set_class_signatories(array['${JSS1}'::uuid,'${SSS1}'::uuid], '${TB}') n`)))[0].n;
ok("admin assigns Principal B to JSS1 and SSS1", n1 === 2);
const n2 = (await as(ADMIN, () => q(`select public.set_class_signatories(array['${JSS1}'::uuid], '${TB}') n`)))[0].n;
ok("assigning again changes nothing", n2 === 0);
ok("assignments logged", (await q(`select count(*)::int n from public.result_signing_log where event='signatory_set'`))[0].n === 2);
ok("teacher can't write signatories directly", Boolean(await as(TB, () => fails(`insert into public.result_signatories(class_id, user_id) values ('${YEAR1}','${TB}')`))));
ok("parent sees no signatories", (await as(PARENT, () => q(`select count(*)::int n from public.result_signatories`)))[0].n === 0);

// 4. Saved signatures are private
ok("teacher A can't read Principal B's saved signature", (await as(TA, () => q(`select count(*)::int n from public.staff_signatures where user_id='${TB}'`)))[0].n === 0);
ok("teacher A reads their own", (await as(TA, () => q(`select count(*)::int n from public.staff_signatures where user_id='${TA}'`)))[0].n === 1);
ok("admin can't read others' signatures either", (await as(ADMIN, () => q(`select count(*)::int n from public.staff_signatures where user_id='${TA}'`)))[0].n === 0);
ok("admin sees who has one", (await as(ADMIN, () => q(`select count(*)::int n from public.staff_signature_holders()`)))[0].n === 4);
ok("teacher can't list who has one", Boolean(await as(TA, () => fails(`select * from public.staff_signature_holders()`))));

// 5. Signing
const sign = (uid, classes, line) =>
  as(uid, () => q(`select class_id, outcome from public.sign_class_results('${TERM}', array[${classes.map((c) => `'${c}'::uuid`).join(",")}], '${line}')`));
ok("parent can't sign", Boolean(await as(PARENT, () => fails(`select * from public.sign_class_results('${TERM}', array['${JSS1}'::uuid], 'class_teacher')`))));
ok("front desk can't sign", Boolean(await as(FRONT, () => fails(`select * from public.sign_class_results('${TERM}', array['${JSS1}'::uuid], 'class_teacher')`))));
ok("no saved signature: refused", Boolean(await as(TNOSIG, () => fails(`select * from public.sign_class_results('${TERM}', array['${JSS1}'::uuid], 'class_teacher')`))));
let r = await sign(TA, [JSS1], "class_teacher");
ok("not final yet: not signed", r[0]?.outcome === "not_final", JSON.stringify(r));
await db.exec(`insert into public.result_sheet_locks(class_id, subject_id, academic_term_id) values ('${JSS1}','${MATHS}','${TERM}')`);
r = await sign(TA, [JSS1], "class_teacher");
ok("one subject of two submitted: still not final", r[0]?.outcome === "not_final");
await db.exec(`insert into public.result_sheet_locks(class_id, subject_id, academic_term_id) values ('${JSS1}','${ENG}','${TERM}')`);
r = await sign(TA, [JSS1, SSS1], "class_teacher");
const byClass = Object.fromEntries(r.map((x) => [x.class_id, x.outcome]));
ok("class teacher signs JSS1", byClass[JSS1] === "signed", JSON.stringify(r));
ok("…but not SSS1 (not their class)", byClass[SSS1] === "not_yours");
ok("signing again says already signed", (await sign(TA, [JSS1], "class_teacher"))[0].outcome === "already_signed");
ok("class teacher can't sign the head line", (await sign(TA, [JSS1], "head"))[0].outcome === "not_yours");
ok("another teacher can't sign the class line", (await sign(TC, [JSS1], "class_teacher"))[0].outcome === "not_yours");
ok("admin who isn't class teacher can't sign the class line", (await sign(ADMIN, [JSS1], "class_teacher"))[0].outcome === "not_yours");
r = await sign(TB, [JSS1, SSS1, YEAR1], "head");
const hb = Object.fromEntries(r.map((x) => [x.class_id, x.outcome]));
ok("principal signs JSS1", hb[JSS1] === "signed", JSON.stringify(r));
ok("principal: SSS1 not final", hb[SSS1] === "not_final");
ok("principal: YEAR1 not theirs", hb[YEAR1] === "not_yours");
const so = await q(`select line, signed_title, signed_name, signature from public.result_signoffs where class_id='${JSS1}' and ended_at is null order by line`);
ok("two signatures on JSS1", so.length === 2);
ok("head line uses the section title", so.find((s) => s.line === "head")?.signed_title === "Principal");
ok("signature copied", so.every((s) => s.signature === PNG));
ok("signing logged", (await q(`select count(*)::int n from public.result_signing_log where event='signed'`))[0].n === 2);
ok("nobody inserts sign-offs directly", Boolean(await as(TA, () => fails(`insert into public.result_signoffs(class_name, academic_term_id, line, signed_name, signed_title, signature) values ('x','${TERM}','head','x','x','${PNG}')`))));
ok("nobody edits sign-offs directly", (await as(ADMIN, () => fails(`update public.result_signoffs set signed_name = 'Forged'`))) !== null || (await q(`select count(*)::int n from public.result_signoffs where signed_name='Forged'`))[0].n === 0);

// Published counts as final.
await db.exec(`insert into public.result_publications(scope, academic_year_id, academic_term_id, class_id) values ('term_results','${YEAR}','${TERM}','${SSS1}')`).catch((e) => console.log("publish seed:", e.message));
ok("published results count as final", (await sign(TB, [SSS1], "head"))[0].outcome === "signed");

// 6. Who reads sign-offs
const seen = async (uid) => (await as(uid, () => q(`select count(*)::int n from public.result_signoffs`)))[0].n;
ok("admin sees all 3", (await seen(ADMIN)) === 3);
ok("front desk sees all 3", (await seen(FRONT)) === 3);
ok("class teacher A sees JSS1's 2", (await seen(TA)) === 2);
ok("principal B sees their 3", (await seen(TB)) === 3);
ok("teacher C sees none", (await seen(TC)) === 0);
ok("parent sees none", (await seen(PARENT)) === 0);
ok("signed-out refused", Boolean(await as("anon", () => fails(`select * from public.result_signoffs`))));

// The Sign results lists
const mine = await as(TB, () => q(`select class_name, line, title, is_final, subjects_total, subjects_submitted, signed_by_me from public.my_result_signing('${TERM}') order by class_name`));
ok("principal's list has JSS1 and SSS1 on the head line", mine.length === 2 && mine.every((m) => m.line === "head" && m.signed_by_me), JSON.stringify(mine));
const mineA = await as(TA, () => q(`select class_name, line, subjects_total, subjects_submitted from public.my_result_signing('${TERM}')`));
ok("teacher A's list: JSS1, 2 of 2 submitted", mineA.length === 1 && mineA[0].subjects_total === 2 && mineA[0].subjects_submitted === 2, JSON.stringify(mineA));
ok("parent's list is empty", (await as(PARENT, () => q(`select count(*)::int n from public.my_result_signing('${TERM}')`)))[0].n === 0);
ok("teacher can't see the overview", Boolean(await as(TA, () => fails(`select * from public.result_signing_overview('${TERM}')`))));
const ov = await as(ADMIN, () => q(`select class_name, head_name, head_signed_name, class_teacher_signed_name from public.result_signing_overview('${TERM}')`));
ok("admin overview shows JSS1 signed by both", ov.some((o) => o.class_name === "JSS1" && o.head_signed_name === "Principal B" && o.class_teacher_signed_name === "Teacher A"), JSON.stringify(ov));

// 7. Lapsing when results change after signing
await db.exec(`insert into public.result_audit_log(action, class_id, subject_id, academic_term_id, column_label) values ('score_changed','${JSS1}','${MATHS}','${TERM}','Exam')`);
const lapsed = await q(`select count(*)::int n from public.result_signoffs where class_id='${JSS1}' and ended_at is not null and ended_reason = 'Results changed after signing'`);
ok("a score change ends both JSS1 signatures", lapsed[0].n === 2);
ok("SSS1's signature stays", (await q(`select count(*)::int n from public.result_signoffs where class_id='${SSS1}' and ended_at is null`))[0].n === 1);
ok("lapse logged", (await q(`select count(*)::int n from public.result_signing_log where event='lapsed'`))[0].n === 2);
await db.exec(`insert into public.result_audit_log(action, class_id, academic_term_id) values ('published','${SSS1}','${TERM}')`);
ok("publishing doesn't end a signature", (await q(`select count(*)::int n from public.result_signoffs where class_id='${SSS1}' and ended_at is null`))[0].n === 1);
ok("class teacher signs again after the change", (await sign(TA, [JSS1], "class_teacher"))[0].outcome === "signed");
const lastEnd = await as(TA, () => q(`select last_ended_reason from public.my_result_signing('${TERM}')`));
ok("the list shows why the last one ended", lastEnd[0]?.last_ended_reason === "Results changed after signing");

// 8. Taking a signature back
const ta = (await q(`select id from public.result_signoffs where class_id='${JSS1}' and line='class_teacher' and ended_at is null`))[0].id;
ok("teacher C can't take back A's signature", Boolean(await as(TC, () => fails(`select public.withdraw_result_signoff('${ta}','mistake')`))));
ok("a reason is needed", Boolean(await as(TA, () => fails(`select public.withdraw_result_signoff('${ta}','')`))));
ok("teacher A takes it back", !(await as(TA, () => fails(`select public.withdraw_result_signoff('${ta}','Signed the wrong class')`))));
ok("…ended with the reason", (await q(`select ended_reason from public.result_signoffs where id='${ta}'`))[0].ended_reason === "Taken back: Signed the wrong class");
const sss = (await q(`select id from public.result_signoffs where class_id='${SSS1}' and ended_at is null`))[0].id;
ok("admin can take back someone's signature", !(await as(ADMIN, () => fails(`select public.withdraw_result_signoff('${sss}','Wrong principal assigned')`))));
ok("log is admin-only", (await as(TA, () => q(`select count(*)::int n from public.result_signing_log`)))[0].n === 0 && (await as(ADMIN, () => q(`select count(*)::int n from public.result_signing_log`)))[0].n > 0);
ok("nobody writes the log", Boolean(await as(ADMIN, () => fails(`insert into public.result_signing_log(event) values ('signed')`))));
ok("log_result_signing isn't callable", Boolean(await as(ADMIN, () => fails(`select public.log_result_signing('signed')`))));

// 9. Removing a signatory, then signing is refused
await as(ADMIN, () => q(`select public.set_class_signatories(array['${JSS1}'::uuid], null)`));
ok("removed signatory can't sign", (await sign(TB, [JSS1], "head"))[0].outcome === "not_yours");

// 10. Safe to run twice
let again = null;
try { await db.exec(fs.readFileSync(migration, "utf8")); } catch (e) { again = e.message; }
ok("migration runs a second time", !again, again ?? "");
ok("settings kept after re-run", (await q(`select count(*)::int n from public.result_section_settings`))[0].n === 3);
ok("senior class kept after re-run", (await q(`select section from public.classes where id='${ODD}'`))[0].section === "senior_secondary");

console.log(failures ? `\n${failures} FAILED` : "\nALL PASSED");
process.exit(failures ? 1 : 0);

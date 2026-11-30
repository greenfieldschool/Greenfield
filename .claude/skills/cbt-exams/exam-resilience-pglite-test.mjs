// PGlite test for docs/migrations/20261130_exam_resilience.sql (moving exams, lock settings, answers saved in
// batches, set aside / let back in / re-mark, who can change marks) and the read-only check
// docs/checks/2026-11-30_cbt_lost_answers.sql.
// Copy next to pglite-full-schema.mjs and pglite-split.mjs (supabase-migration skill), npm install
// @electric-sql/pglite@0.2.17, then: node <this file> [path to docs/schema.sql]
import { readFileSync } from "node:fs";
import { load, U } from "./pglite-full-schema.mjs";
const REPO = "/Users/user/Documents/Business/greenfieldSchool/";
const D = REPO + "docs/migrations/";
const MIG = D + "20261130_exam_resilience.sql";
const db = await load([
  D + "20261125e_exam_session_class_required.sql",
  D + "20261127_exam_unapprove.sql",
  D + "20261127b_exam_session_list_and_codes.sql",
  D + "20261127c_exam_session_code_required.sql",
  MIG,
  MIG // run twice
]);
let pass = 0, fail = 0;
const ok = (c, m) => { if (c) pass++; else { fail++; console.log("FAIL", m); } };
async function as(uid, fn) { await db.exec(`reset role; set test.uid='${uid}'; set role authenticated;`); try { return await fn(); } finally { await db.exec("reset role;"); } }
async function refused(uid, sql, m, re) { try { await as(uid, () => db.query(sql)); ok(false, m + " (was allowed)"); } catch (e) { ok(!re || re.test(e.message), m + " wrong error: " + e.message); } }
const q = async (sql) => (await db.query(sql)).rows;
const qa = (uid, sql) => as(uid, () => q(sql));
const one = async (sql) => (await q(sql))[0];

const ADMIN = U(1), OWNER = U(2), TEACHER2 = U(3), FRONT = U(4), PUPIL = U(5), PUPIL2 = U(6), CONDUCTOR = U(7), PARENT = U(8), PUPIL3 = U(9);
const C = U(30), C2 = U(31), SUBJ = U(40), ST = U(20), ST2 = U(21), ST3 = U(22), CD = U(43), G = U(44);
const Q1 = U(51), Q2 = U(52), Q3 = U(53), Q4 = U(54), QTF = U(55), QFB = U(56), QES = U(57), QOTHER = U(58);
const T = U(60), T2 = U(61), S = U(70), S2 = U(71);
await db.exec(`set session_replication_role = replica;
insert into auth.users(id,email) values ('${ADMIN}','a@x'),('${OWNER}','o@x'),('${TEACHER2}','t2@x'),('${FRONT}','f@x'),('${PUPIL}','p1@x'),('${PUPIL2}','p2@x'),('${CONDUCTOR}','c@x'),('${PARENT}','par@x'),('${PUPIL3}','p3@x');
insert into profiles(id, role, full_name) values ('${ADMIN}','admin','Ada Admin'),('${OWNER}','teacher','Tom Owner'),('${TEACHER2}','teacher','Tina Other'),('${FRONT}','front_desk','Fola Front'),('${PUPIL}','student','Kemi'),('${PUPIL2}','student','Tobi'),('${CONDUCTOR}','parent','Mr Invigilator'),('${PARENT}','parent','Mrs Ade'),('${PUPIL3}','student','Zara');
insert into classes(id, level, name, active) values ('${C}','primary','Primary 4',true),('${C2}','primary','Primary 5',true);
insert into subjects(id, name, level) values ('${SUBJ}','Maths','primary');
insert into class_subjects(class_id, subject_id) values ('${C}','${SUBJ}'),('${C2}','${SUBJ}');
insert into teacher_subject_assignments(teacher_id, class_id, subject_id, active) values ('${OWNER}','${C}','${SUBJ}',true),('${OWNER}','${C2}','${SUBJ}',true),('${TEACHER2}','${C}','${SUBJ}',true);
insert into students(id, first_name, last_name, admission_number, level, class_id, status) values ('${ST}','Kemi','Ade','GRE/2026/001','primary','${C}','active'),('${ST2}','Tobi','Ola','GRE/2026/002','primary','${C}','active'),('${ST3}','Zara','Bello','GRE/2026/003','primary','${C2}','active');
insert into student_user_links(student_id, user_id) values ('${ST}','${PUPIL}'),('${ST2}','${PUPIL2}'),('${ST3}','${PUPIL3}');
insert into guardians(id, full_name) values ('${G}','Mrs Ade');
insert into guardian_user_links(guardian_id, user_id) values ('${G}','${PARENT}');
insert into student_guardians(student_id, guardian_id) values ('${ST}','${G}');
insert into exam_tests(id, subject_id, name, duration_minutes, approval_status, created_by) values ('${T}','${SUBJ}','Maths exam',30,'approved','${OWNER}'),('${T2}','${SUBJ}','Other paper',30,'approved','${OWNER}');
insert into exam_questions(id, test_id, question_type, prompt, options, marks, created_at) values
  ('${Q1}','${T}','mcq_single','2+2?','[{"key":"A","label":"3"},{"key":"B","label":"4"}]',1, now() - interval '7 minutes'),
  ('${Q2}','${T}','mcq_single','3+3?','[{"key":"A","label":"6"},{"key":"B","label":"7"}]',1, now() - interval '6 minutes'),
  ('${Q3}','${T}','mcq_single','4+4?','[{"key":"A","label":"8"},{"key":"B","label":"9"}]',1, now() - interval '5 minutes'),
  ('${Q4}','${T}','mcq_single','5+5?','[{"key":"A","label":"10"},{"key":"B","label":"11"}]',1, now() - interval '4 minutes'),
  ('${QTF}','${T}','true_false','The sky is blue',null,1, now() - interval '3 minutes'),
  ('${QFB}','${T}','fill_blank','Capital?',null,1, now() - interval '2 minutes'),
  ('${QES}','${T}','essay','Explain',null,2, now() - interval '1 minute'),
  ('${QOTHER}','${T2}','mcq_single','Other paper Q',null,1, now());
insert into exam_question_solutions(question_id, correct_answer) values ('${Q1}','{"value":"B"}'),('${Q2}','{"value":"A"}'),('${Q3}','{"value":"A"}'),('${Q4}','{"value":"A"}'),('${QTF}','{"value":true}'),('${QFB}','{"value":"Lagos city"}');
insert into exam_test_sessions(id, test_id, class_id, status, active, starts_at, ends_at) values
  ('${S}','${T}','${C}','active',true, now()-interval '1 hour', now()+interval '5 hours'),
  ('${S2}','${T}','${C2}','active',true, now()+interval '1 day', now()+interval '2 days');
insert into exam_conductors(id, full_name) values ('${CD}','Mr Invigilator');
insert into exam_conductor_user_links(conductor_id, user_id) values ('${CD}','${CONDUCTOR}');
insert into exam_session_conductors(session_id, conductor_id) values ('${S}','${CD}');
set session_replication_role = origin;`);

const start = (uid, s = S) => qa(uid, `select start_exam_attempt('${s}', null) as id`).then((r) => r[0].id);
const checkin = (uid, a, ev, hidden = "null") => qa(uid, `select * from exam_checkin('${a}', '${ev}', ${hidden})`).then((r) => r[0]);
const save = (uid, a, items) => qa(uid, `select exam_save_answers('${a}', '${JSON.stringify(items).replace(/'/g, "''")}'::jsonb) as r`).then((r) => r[0].r);
const row = (a) => one(`select * from exam_attempts where id='${a}'`);
const ans = (a, qid) => one(`select * from exam_attempt_answers where attempt_id='${a}' and question_id='${qid}'`);
const events = async (a, type) => (await q(`select * from exam_malpractice_events where attempt_id='${a}' and event_type='${type}' order by created_at`));
const v = (x) => ({ value: x });

// ---------------------------------------------------------------- 1. Lock settings copied, defaults
const A = await start(PUPIL);
ok(JSON.stringify((await row(A)).lock_settings) === JSON.stringify({ away_seconds: 10, lock_on_cutoff: true }), "attempt keeps the settings it started under: " + JSON.stringify((await row(A)).lock_settings));
ok((await one(`select lock_away_seconds, lock_on_cutoff from exam_test_sessions where id='${S}'`)).lock_away_seconds === 10, "existing sessions get the usual 10 seconds");
ok((await qa(PUPIL, `select lock_away_seconds from exam_test_sessions where id='${S}'`)).length === 1, "learners can read the lock settings of their session (column grant)");

// ---------------------------------------------------------------- 2. Answers in batches
await refused(PUPIL, `insert into exam_attempt_answers(attempt_id, question_id, answer) values ('${A}','${Q1}','{"value":"B"}')`, "a learner can't write answers directly", /permission denied|row-level/);
let r = await save(PUPIL, A, [{ question_id: Q1, answer: v("A"), rev: 100 }, { question_id: Q2, answer: v("A"), rev: 100 }, { question_id: Q3, answer: v("B"), rev: 100 }]);
ok(r.state === "ok" && r.saved[Q1] === 100 && r.saved[Q2] === 100 && r.rejected.length === 0, "batch saved: " + JSON.stringify(r));
ok((await ans(A, Q1)).client_rev === "100" || Number((await ans(A, Q1)).client_rev) === 100, "version stored");
ok((await ans(A, Q1)).saved_at !== null, "saved_at set");
r = await save(PUPIL, A, [{ question_id: Q1, answer: v("B"), rev: 50 }]);
ok((await ans(A, Q1)).answer.value === "A" && r.saved[Q1] === 100, "an older version never overwrites a newer one: " + JSON.stringify(r));
r = await save(PUPIL, A, [{ question_id: Q1, answer: v("A"), rev: 150 }, { question_id: Q1, answer: v("B"), rev: 200 }]);
ok((await ans(A, Q1)).answer.value === "B" && r.saved[Q1] === 200, "same question twice in one batch: the newest wins");
r = await save(PUPIL, A, [{ question_id: QOTHER, answer: v("x"), rev: 1 }, { question_id: "nonsense", answer: v("x"), rev: 1 }, { question_id: Q4, answer: v("A"), rev: 1 }]);
ok(r.state === "ok" && r.rejected.length === 2 && r.saved[Q4] === 1 && !(QOTHER in r.saved), "another paper's question and a bad id are rejected, the rest saved: " + JSON.stringify(r));
r = await save(PUPIL, A, [{ question_id: QFB, answer: { value: "x".repeat(25000) }, rev: 1 }]);
ok((await ans(A, QFB)).answer.value.length === 20000, "very long answers are cut to 20,000 characters");
await refused(PUPIL2, `select exam_save_answers('${A}', '[]'::jsonb)`, "another learner can't save into this attempt", /not found/);
await refused(PARENT, `select exam_save_answers('${A}', '[]'::jsonb)`, "a parent can't save", /Not a learner/);
await refused(PUPIL, `select exam_save_answers('${A}', '${JSON.stringify(Array.from({ length: 501 }, () => ({ question_id: Q1, answer: v("B"), rev: 1 })))}'::jsonb)`, "at most 500 at a time", /500/);
await refused(PUPIL, `select exam_save_answers('${A}', '{}'::jsonb)`, "must be a list", /list/);
// Learners can't touch marks any more
await as(PUPIL, () => q(`update exam_attempt_answers set is_correct = true, awarded_marks = 9 where attempt_id='${A}'`)).catch(() => null);
ok((await ans(A, Q1)).is_correct === null && Number((await ans(A, Q1)).awarded_marks) === 0, "a learner can't mark their own answers");
await refused(PUPIL, `delete from exam_attempt_answers where attempt_id='${A}'`, "a learner can't delete answers", /permission denied/);
ok((await qa(PUPIL, `select count(*)::int n from exam_attempt_answers where attempt_id='${A}'`))[0].n === 5, "a learner still reads their own answers");

// ---------------------------------------------------------------- 3. Lock settings (admins only, logged)
await refused(OWNER, `select exam_set_lock_settings('${S}', null, true, 'unstable', null)`, "the paper's teacher can't change lock settings", /Only admins/);
await refused(FRONT, `select exam_set_lock_settings('${S}', null, true, 'unstable', null)`, "front desk can't", /Only admins/);
await refused(PUPIL, `select exam_set_lock_settings('${S}', null, true, 'unstable', null)`, "a learner can't", /Only admins/);
await refused(ADMIN, `select exam_set_lock_settings('${S}', 3, true, 'unstable', null)`, "at least 5 seconds", /between 5/);
await refused(ADMIN, `select exam_set_lock_settings('${S}', null, true, 'whatever', null)`, "reason from the list", /Choose why/);
await refused(ADMIN, `select exam_set_lock_settings('${S}', null, true, 'other', 'x')`, "Other needs words", /Say why/);
await refused(ADMIN, `select exam_set_lock_settings('${S}', 10, true, 'usual', null)`, "no change refused", /already/);
await refused(ADMIN, `update exam_test_sessions set lock_away_seconds = null where id='${S}'`, "not by editing the session, even for admins", /Lock settings are changed/);
r = await qa(ADMIN, `select exam_set_lock_settings('${S}', null, false, 'unstable', 'Generator keeps failing') as n`);
ok(r[0].n === 1, "applies to the 1 open attempt");
let ev = await one(`select * from exam_session_events where session_id='${S}' and action='lock_settings'`);
ok(ev && ev.done_by === ADMIN && ev.done_by_name === "Ada Admin" && ev.detail.from.away_seconds === 10 && ev.detail.to.away_seconds === null && ev.reason === "unstable", "change logged with who, from and to: " + JSON.stringify(ev));
ok((await events(A, "lock_settings_changed")).length === 1, "the open attempt's own record shows the change");
ok((await qa(PUPIL, `select * from exam_session_events`)).length === 0, "learners can't read the session history");
ok((await qa(OWNER, `select * from exam_session_events where session_id='${S}'`)).length === 1, "the paper's teacher reads it");
ok((await qa(CONDUCTOR, `select * from exam_session_events where session_id='${S}'`)).length === 1, "the room's conductor reads it");
await refused(ADMIN, `insert into exam_session_events(session_id, action) values ('${S}','moved')`, "nobody writes the history directly", /permission denied/);
// A teacher creating a session can't set lock settings
const S3 = (await qa(OWNER, `insert into exam_test_sessions(test_id, class_id, status, active, lock_away_seconds, lock_on_cutoff) values ('${T}','${C2}','draft',true, null, false) returning id, lock_away_seconds, lock_on_cutoff`))[0];
ok(S3.lock_away_seconds === 10 && S3.lock_on_cutoff === true, "a teacher's new session gets the usual lock settings");

// ---------------------------------------------------------------- 4. Check-ins follow the settings
await checkin(PUPIL, A, "load");
// Away lock off: leaving is recorded, the clock keeps running, never locks
await checkin(PUPIL, A, "away");
ok((await row(A)).clock_started_at !== null, "lock off: the clock keeps running while away");
await db.exec(`update exam_attempts set away_since = now() - interval '120 seconds', last_seen_at = now() - interval '120 seconds' where id='${A}'`);
r = await checkin(PUPIL, A, "back", 120);
ok(!r.locked, "lock off: 2 minutes away doesn't lock");
ok((await events(A, "back")).length === 1 && (await events(A, "interrupted")).length === 0, "recorded as back, not as a cut-off");
// Cut-off with the cut-off lock off: recorded, time counted only to the last check-in, no lock
let before = await row(A);
await db.exec(`update exam_attempts set clock_started_at = now() - interval '300 seconds', last_seen_at = now() - interval '200 seconds' where id='${A}'`);
r = await checkin(PUPIL, A, "heartbeat");
let after = await row(A);
ok(!r.locked && (await events(A, "interrupted")).length === 1, "cut-off recorded, not locked");
ok(after.used_seconds - before.used_seconds >= 99 && after.used_seconds - before.used_seconds <= 101 && after.clock_started_at !== null, "only the 100 seconds before the cut-off count, clock running again: " + (after.used_seconds - before.used_seconds));
// Back to the usual rules: 30 seconds
await as(ADMIN, () => q(`select exam_set_lock_settings('${S}', 30, true, 'usual', null)`));
await checkin(PUPIL, A, "away");
ok((await row(A)).clock_started_at === null, "lock on: the clock pauses while away");
await db.exec(`update exam_attempts set away_since = now() - interval '20 seconds' where id='${A}'`);
r = await checkin(PUPIL, A, "back", 20);
ok(!r.locked, "20 seconds away with a 30-second limit: not locked");
await checkin(PUPIL, A, "away");
await db.exec(`update exam_attempts set away_since = now() - interval '40 seconds' where id='${A}'`);
r = await checkin(PUPIL, A, "back", 40);
ok(r.locked && (await row(A)).locked_reason === "left_page", "40 seconds away: locked");
ok((await events(A, "lock")).slice(-1)[0].event_data.lock_after_seconds === 30, "the lock records the limit in force");
r = await save(PUPIL, A, [{ question_id: Q4, answer: v("B"), rev: 5 }]);
ok(r.state === "locked" && (await ans(A, Q4)).answer.value === "A", "answers are refused while locked (they stay on the device)");
await as(CONDUCTOR, () => q(`select exam_unlock_attempts('${S}', '${A}', null, 'left_page')`));
await checkin(PUPIL, A, "load");
r = await save(PUPIL, A, [{ question_id: Q4, answer: v("B"), rev: 5 }]);
ok(r.state === "ok" && (await ans(A, Q4)).answer.value === "B", "after the unlock the device's answers arrive");
// Cut-off with the lock on: locks as before
await db.exec(`update exam_attempts set last_seen_at = now() - interval '60 seconds' where id='${A}'`);
r = await checkin(PUPIL, A, "heartbeat");
ok(r.locked && (await row(A)).locked_reason === "interrupted", "cut-off lock on: locked");
await as(CONDUCTOR, () => q(`select exam_unlock_attempts('${S}', null, null, 'power_cut')`));
await checkin(PUPIL, A, "load");

// ---------------------------------------------------------------- 5. Moving the exam
await refused(TEACHER2, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 2 hours', 'power_cut', null)`, "another teacher of the subject can't move it", /Only admins and the teacher/);
await refused(FRONT, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 2 hours', 'power_cut', null)`, "front desk can't", /Only admins and the teacher/);
await refused(CONDUCTOR, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 2 hours', 'power_cut', null)`, "a conductor can't", /Only admins and the teacher/);
await refused(PUPIL, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 2 hours', 'power_cut', null)`, "a learner can't", /Only admins and the teacher/);
await refused(OWNER, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 2 hours', null, null)`, "needs a reason", /Choose why/);
await refused(OWNER, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 2 hours', 'other', '  ')`, "Other needs words", /Say why/);
await refused(OWNER, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 hour', 'power_cut', null)`, "end before start", /after the start/);
await refused(OWNER, `select exam_move_session('${S}', now() - interval '3 hours', now() - interval '1 hour', 'power_cut', null)`, "end in the past", /already passed/);
await refused(OWNER, `update exam_test_sessions set ends_at = now() + interval '9 hours' where id='${S}'`, "started: the form can't change the date", /Move this exam/);
await refused(OWNER, `update exam_test_sessions set test_id = '${T2}' where id='${S}'`, "started: the paper can't be changed", /paper can't be changed/);
const B = await start(PUPIL2);
await checkin(PUPIL2, B, "load");
await save(PUPIL2, B, [{ question_id: Q1, answer: v("B"), rev: 1 }]);
const leftBefore = (await checkin(PUPIL, A, "heartbeat")).seconds_left;
r = await qa(OWNER, `select exam_move_session('${S}', now() + interval '1 day', now() + interval '1 day 3 hours', 'network', null) as n`);
ok(r[0].n === 2, "both learners writing were paused: " + r[0].n);
ok((await row(A)).locked_reason === "rescheduled" && (await row(A)).clock_started_at === null, "paused: locked 'rescheduled', clock stopped");
ev = await one(`select * from exam_session_events where session_id='${S}' and action='moved' order by created_at desc limit 1`);
ok(ev && ev.reason === "network" && ev.detail.paused === 2 && ev.detail.via === "move" && ev.done_by === OWNER && ev.done_by_name === "Tom Owner", "move logged: " + JSON.stringify(ev));
const notes = await q(`select user_id, kind, title, body, ref_id from notifications where kind='exam_moved' and ref_id='${ev.id}'`);
ok(notes.some((n) => n.user_id === PUPIL) && notes.some((n) => n.user_id === PARENT), "learners and parents told on the portal: " + notes.length);
ok(/Maths exam/.test(notes[0]?.title ?? "") && /opens/.test(notes[0]?.body ?? ""), "notice says what and when: " + JSON.stringify(notes[0]));
ok(!notes.some((n) => n.user_id === PUPIL3), "other classes aren't told");
r = await save(PUPIL, A, [{ question_id: Q4, answer: v("A"), rev: 9 }]);
ok(r.state === "locked", "while moved, answers stay on the device");
r = await checkin(PUPIL, A, "load");
ok(r.locked && r.locked_reason === "rescheduled", "the learner sees it's locked for the move");
// Move back to now: carry on with the time they had
await as(ADMIN, () => q(`select exam_move_session('${S}', now() - interval '5 minutes', now() + interval '3 hours', 'other', 'Network back after lunch')`));
ok((await one(`select count(*)::int n from exam_session_events where session_id='${S}' and action='moved'`)).n === 2, "second move logged");
await as(CONDUCTOR, () => q(`select exam_unlock_attempts('${S}', null, null, 'rescheduled')`));
r = await checkin(PUPIL, A, "load");
ok(!r.locked && Math.abs(r.seconds_left - leftBefore) <= 3, `time left kept across the move: ${leftBefore} → ${r.seconds_left}`);
ok((await row(A)).unlock_reason === "rescheduled", "unlock reason 'Exam was moved' accepted");
// A session nobody started: the form can change the date (logged, no reason)
await as(OWNER, () => q(`update exam_test_sessions set starts_at = now() + interval '2 days', ends_at = now() + interval '3 days' where id='${S2}'`));
ev = await one(`select * from exam_session_events where session_id='${S2}' and action='moved'`);
ok(ev && ev.detail.via === "session_settings" && ev.reason === null, "form date change logged: " + JSON.stringify(ev?.detail));

// ---------------------------------------------------------------- 6. Hand-in and marking
await save(PUPIL, A, [
  { question_id: Q1, answer: v("B"), rev: 300 }, // right
  { question_id: Q2, answer: v("A"), rev: 300 }, // right
  { question_id: Q3, answer: v("B"), rev: 300 }, // wrong
  { question_id: Q4, answer: v(""), rev: 300 }, // cleared: blank is never right
  { question_id: QTF, answer: v("true"), rev: 300 }, // right (correct answer stored as true)
  { question_id: QFB, answer: v("  lagos   CITY "), rev: 300 }, // right (case and spaces)
  { question_id: QES, answer: v("Because..."), rev: 300 }
]);
await as(PUPIL, () => q(`select submit_exam_attempt('${A}')`));
let a = await row(A);
ok(Number(a.obtained_marks) === 4 && Number(a.max_marks) === 8 && a.status === "submitted", `marked 4/8, waiting for the essay: ${a.obtained_marks}/${a.max_marks} ${a.status}`);
ok(a.clock_started_at === null, "submitting stops the clock");
await as(PUPIL, () => q(`select submit_exam_attempt('${A}')`));
ok((await events(A, "submit")).length === 1, "pressing Submit twice is harmless");
r = await save(PUPIL, A, [{ question_id: Q3, answer: v("A"), rev: 400 }]);
ok(r.state === "submitted" && (await ans(A, Q3)).answer.value === "B", "no saving after handing in");
// Marking the essay
const ES = (await ans(A, QES)).id;
await as(OWNER, () => q(`update exam_attempt_answers set awarded_marks = 1.5, feedback = 'Good' where id='${ES}'`));
ok(Number((await ans(A, QES)).awarded_marks) === 1.5 && (await ans(A, QES)).marked_by === OWNER, "the paper's teacher marks the essay");
ok((await events(A, "answer_marked")).length === 1, "the mark is logged");
await refused(OWNER, `update exam_attempt_answers set awarded_marks = 3 where id='${ES}'`, "not more than the question's marks", /between 0 and 2/);
await refused(OWNER, `update exam_attempt_answers set answer = '{"value":"changed"}' where id='${ES}'`, "a teacher can't change a learner's answer", /Only the marks/);
await as(TEACHER2, () => q(`update exam_attempt_answers set awarded_marks = 0 where id='${ES}'`));
await as(FRONT, () => q(`update exam_attempt_answers set awarded_marks = 0 where id='${ES}'`));
ok(Number((await ans(A, QES)).awarded_marks) === 1.5, "another teacher and front desk can't change marks");
ok((await qa(FRONT, `select count(*)::int n from exam_attempt_answers where attempt_id='${A}'`))[0].n === 7, "staff still read answers");
// Re-mark
await refused(TEACHER2, `select * from exam_remark_attempts('${S}', null, 'manual_marking', null)`, "another teacher can't re-mark", /Only admins and the teacher/);
await refused(FRONT, `select * from exam_remark_attempts('${S}', null, 'manual_marking', null)`, "front desk can't re-mark", /Only admins and the teacher/);
await refused(OWNER, `select * from exam_remark_attempts('${S}', null, 'because', null)`, "re-mark needs a reason", /Choose why/);
r = await qa(OWNER, `select * from exam_remark_attempts('${S}', array['${A}']::uuid[], 'manual_marking', null)`);
a = await row(A);
ok(r.length === 1 && Number(r[0].old_obtained) === 4 && Number(r[0].new_obtained) === 5.5, "re-mark counts the essay: " + JSON.stringify(r));
ok(a.status === "graded" && a.graded_at !== null && Number(a.percent) === 68.75, "graded, 68.75%: " + a.percent);
ev = (await events(A, "remarked"))[0];
ok(ev && ev.event_data.from.obtained_marks == 4 && ev.event_data.to.obtained_marks == 5.5 && ev.event_data.by_name === "Tom Owner", "re-mark logged before and after");
// Direct mark changes (the Marks table) are checked and logged
await as(ADMIN, () => q(`update exam_attempts set obtained_marks = 6, percent = 75 where id='${A}'`));
ok((await events(A, "marks_edited")).length === 1, "a typed-in mark is logged");
await refused(ADMIN, `update exam_attempts set obtained_marks = 9 where id='${A}'`, "not more than the total", /not more than the total/);
await refused(ADMIN, `update exam_attempts set submitted_at = null where id='${A}'`, "only marks can be edited directly", /Only marks/);
await refused(ADMIN, `update exam_attempts set set_aside_at = now() where id='${A}'`, "set aside only through the function", /Only marks/);
await as(TEACHER2, () => q(`update exam_attempts set obtained_marks = 0 where id='${A}'`));
await as(FRONT, () => q(`update exam_attempts set obtained_marks = 0 where id='${A}'`));
ok(Number((await row(A)).obtained_marks) === 6, "another teacher and front desk can't change marks");
await refused(ADMIN, `delete from exam_attempts where id='${A}'`, "nobody deletes an attempt", /permission denied/);
await refused(ADMIN, `delete from exam_malpractice_events where attempt_id='${A}'`, "nobody deletes the exam record", /permission denied/);
await refused(ADMIN, `insert into exam_malpractice_events(attempt_id, event_type) values ('${A}','unlock')`, "nobody fakes an exam record entry", /permission denied/);
await as(PUPIL, () => q(`update exam_attempts set obtained_marks = 8 where id='${A}'`)).catch(() => null);
ok(Number((await row(A)).obtained_marks) === 6, "learner's update changed nothing");

// ---------------------------------------------------------------- 7. Let back in (admins)
await refused(OWNER, `select exam_let_back_in('${A}', 'answers_lost', null, 10)`, "the paper's teacher can't let a learner back in after Submit", /Only admins/);
await refused(CONDUCTOR, `select exam_reopen_attempt('${A}', 'try again')`, "a conductor still can't reopen a learner's own Submit", /handed in their own/);
await db.exec(`update exam_test_sessions set results_released_at = now() where id='${S}'`);
await refused(ADMIN, `select exam_let_back_in('${A}', 'answers_lost', null, 10)`, "not after results are released", /released/);
await db.exec(`update exam_test_sessions set results_released_at = null where id='${S}'`);
await refused(ADMIN, `select exam_let_back_in('${A}', 'answers_lost', null, 200)`, "at most 120 minutes", /120/);
await as(ADMIN, () => q(`select exam_let_back_in('${A}', 'answers_lost', null, 10)`));
a = await row(A);
ok(a.submitted_at === null && a.status === "in_progress" && a.extra_seconds >= 600, "back in with 10 extra minutes");
ev = (await events(A, "reopened")).slice(-1)[0];
ok(ev.event_data.by_admin === true && ev.event_data.minutes === 10 && ev.event_data.by_name === "Ada Admin", "let back in is logged");
await checkin(PUPIL, A, "load");
r = await save(PUPIL, A, [{ question_id: Q3, answer: v("A"), rev: 500 }]);
ok(r.state === "ok", "they can correct answers");
await as(PUPIL, () => q(`select submit_exam_attempt('${A}')`));
a = await row(A);
ok(Number(a.obtained_marks) === 6.5 && a.status === "graded", "handed in again and marked with the corrected answer and the essay mark kept: " + a.obtained_marks);

// ---------------------------------------------------------------- 8. Set aside (admins)
await refused(OWNER, `select exam_set_aside_attempt('${A}', 'answers_lost', null)`, "the paper's teacher can't set aside", /Only admins/);
await refused(ADMIN, `select exam_set_aside_attempt('${A}', 'nope', null)`, "set aside needs a reason", /Choose why/);
await refused(ADMIN, `select exam_set_aside_attempt('${A}', 'other', 'x')`, "Other needs words", /Say why/);
await as(ADMIN, () => q(`select exam_set_aside_attempt('${A}', 'answers_lost', null)`));
a = await row(A);
ok(a.set_aside_at && a.set_aside_by === ADMIN && a.set_aside_by_name === "Ada Admin" && a.set_aside_reason === "answers_lost", "kept with reason and the admin's name");
ok((await q(`select count(*)::int n from exam_attempt_answers where attempt_id='${A}'`))[0].n === 7, "its answers are kept");
ok((await qa(PUPIL, `select id from exam_attempts where session_id='${S}'`)).length === 0, "the learner no longer sees it");
ok((await qa(ADMIN, `select id from exam_attempts where id='${A}'`)).length === 0, "hidden from staff lists");
ok((await qa(ADMIN, `select * from exam_attempt_list_v where attempt_id='${A}'`)).length === 0, "not in the exam room list");
let sa = await qa(ADMIN, `select * from exam_set_aside_list('${S}')`);
ok(sa.length === 1 && sa[0].first_name === "Kemi" && sa[0].set_aside_by_name === "Ada Admin", "listed under set aside");
ok((await qa(PUPIL, `select * from exam_set_aside_list('${S}')`)).length === 0, "learners can't list set-aside attempts");
r = await checkin(PUPIL, A, "load");
ok(r.submitted, "an open page on the old attempt is told it's finished");
await refused(PUPIL, `select submit_exam_attempt('${A}')`, "the old attempt can't be submitted", /set this attempt aside/);
await refused(CONDUCTOR, `select exam_reopen_attempt('${A}', 'oops')`, "a set-aside attempt can't be reopened", /set aside/);
await refused(ADMIN, `select exam_let_back_in('${A}', 'answers_lost', null, 5)`, "or let back in", /set aside/);
await refused(ADMIN, `select exam_set_aside_attempt('${A}', 'answers_lost', null)`, "set aside once", /already set aside/);
const A2 = await start(PUPIL);
ok(A2 !== A, "the learner starts a fresh attempt");
a = await row(A2);
ok(a.submitted_at === null && a.used_seconds === 0 && a.lock_settings.away_seconds === 30, "fresh clock, today's settings");
ok((await qa(PUPIL, `select count(*)::int n from exam_attempt_answers where attempt_id='${A2}'`))[0].n === 0, "starts with no answers");
await refused(PUPIL, `insert into exam_attempts(session_id, student_id) values ('${S}','${ST}')`, "no second current attempt by hand", /permission denied/);
// Setting aside someone still writing hands them in first
await as(ADMIN, () => q(`select exam_set_aside_attempt('${B}', 'technical', null)`));
a = await row(B);
ok(a.submitted_at !== null && a.set_aside_at !== null && (await events(B, "handed_in_by_school"))[0].event_data.reason === "set_aside", "a writing learner is handed in, then set aside");
// Re-mark everyone skips set-aside attempts
r = await qa(ADMIN, `select * from exam_remark_attempts('${S}', null, 'answers_lost', null)`);
ok(r.length === 0, "re-mark everyone: no handed-in current attempts yet");

// ---------------------------------------------------------------- 9. Check for lost answers
await checkin(PUPIL, A2, "load");
await save(PUPIL, A2, [{ question_id: Q1, answer: v("B"), rev: 1 }]);
await as(PUPIL, () => q(`select submit_exam_attempt('${A2}')`));
const h = await qa(OWNER, `select * from exam_attempt_health('${S}')`);
ok(h.length === 1 && h[0].attempt_id === A2 && h[0].questions === 7 && h[0].answered === 1 && h[0].looks_short === true, "health: 1 of 7, looks short: " + JSON.stringify(h[0]));
ok((await qa(FRONT, `select * from exam_attempt_health('${S}')`)).length === 0, "front desk gets nothing");
ok((await qa(TEACHER2, `select * from exam_attempt_health('${S}')`)).length === 0, "another teacher gets nothing");
// The read-only check file runs (both queries)
const check = readFileSync(REPO + "docs/checks/2026-11-30_cbt_lost_answers.sql", "utf8");
const parts = check.split(/\n(?=-- 2\. )/);
const q1 = parts[0].slice(parts[0].indexOf("with base as"));
const q2 = parts[1].slice(parts[1].indexOf("with base as"));
await db.exec(`update exam_attempts set used_seconds = 1500 where id='${A2}'`);
const c1 = await q(q1);
ok(c1[0].paper === "ALL SESSIONS" && Number(c1[0].handed_in) >= 1 && Number(c1[0].likely_lost) >= 1, "check: totals row: " + JSON.stringify(c1[0]));
const c2 = await q(q2);
ok(c2.some((x) => x.attempt_id === A2 && x.answered_of === "1 of 7"), "check: lists the learner: " + JSON.stringify(c2[0]));

// ---------------------------------------------------------------- 10. Time after going quiet (found in the live check, 30 Nov 2026)
const Q3A = await start(PUPIL2);
await checkin(PUPIL2, Q3A, "load");
// Started 3 hours ago, last check-in 2 hours 59 minutes ago (closed the browser), handed in by the school now.
await db.exec(`update exam_attempts set clock_started_at = now() - interval '3 hours', last_seen_at = now() - interval '2 hours 59 minutes', used_seconds = 0 where id='${Q3A}'`);
await as(CONDUCTOR, () => q(`select exam_hand_in_open('${S}', null)`));
a = await row(Q3A);
ok(a.submitted_at && a.used_seconds >= 55 && a.used_seconds <= 65, "a school hand-in counts time only to the last check-in: " + a.used_seconds);
// An older hand-in that counted 39 hours: letting back in gives exactly the extra minutes
await db.exec(`update exam_attempts set used_seconds = 141060 where id='${Q3A}'`);
await refused(ADMIN, `select exam_let_back_in('${Q3A}', 'technical', null, 0)`, "no time left needs extra minutes", /no time left/);
await as(ADMIN, () => q(`select exam_let_back_in('${Q3A}', 'technical', null, 15)`));
r = await checkin(PUPIL2, Q3A, "load");
ok(!r.locked && !r.submitted && r.seconds_left >= 895 && r.seconds_left <= 900, "back in with exactly 15 minutes: " + r.seconds_left);
ev = (await events(Q3A, "reopened")).slice(-1)[0];
ok(ev.event_data.used_seconds_before === 141060 && ev.event_data.seconds_left_before < 0, "the old time figure is logged");

console.log(`${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);

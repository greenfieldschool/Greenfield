---
name: cbt-exams
description: Use for the online (CBT) exams: tests and questions, sessions, pupils sitting exams on the portal, the tab-switch lock and the 10-second rule, the time limit and clock, unlocking and extra time (conductor and admin), conductors, marking and releasing results, and setting/approving exam questions.
---

# CBT exams

## When to use
Anything in `/admin/exams/**`, `/conductor/**` or `/portal/exams/**`. Use with results-and-reports (CBT scores into
result sheets), school-policies (staff policy "Examination questions": due Friday of week 2, approval, format) and
security-and-privacy (who can see questions and answers).

## Where things live
- Tables: `exam_tests` (subject, name, `duration_minutes`), `exam_questions` (+ `exam_question_solutions`, staff
  only), `exam_test_sessions` (test × class, `starts_at`/`ends_at` Lagos start/end of day, `status` draft/active,
  `requires_secret_code`, `results_released_at`), `exam_attempts`, `exam_attempt_answers`,
  `exam_malpractice_events` (everything that happens to an attempt), conductors (`exam_conductors`,
  `exam_conductor_user_links`, `exam_session_conductors`). Views `exam_attempt_list_v`, `exam_session_summary_v`
  filter rows with `can_see_exam_session()` (20261123_view_row_checks).
- Pupil: `src/app/portal/exams/[id]/page.tsx` (start, sit, locked screen, submitted), `ExamGuardClient.tsx`
  (away/back/heartbeat, countdown), `ExamAnswersClient.tsx`, routes `/portal/exams/{checkin,answer,submit,lock}`.
- Room: `src/components/exams/exam-room.tsx` (`ExamRoom`: writing/locked/handed in, time left, unlock one or
  everyone with a reason, add time; refreshes every 10 s), actions `src/lib/exam-room-actions.ts`, words and time
  maths `src/lib/exam-room.ts`. Used on `/conductor/sessions/[id]` and `/admin/exams/sessions/[id]/attempts`.
- Help: Learn Centre `LEARN.tests`, `LEARN.sessions`, `LEARN.examRoom`, `LEARN.marking`; portal `HELP.exams`.

## Locks and time (20261124_exam_lockouts_and_time.sql, decided 24 Nov 2026 by the user)
- The page reports `away` (hidden or lost focus), `back` (with the browser's hidden seconds), `heartbeat` every 15 s
  and `load` (server render) to `exam_checkin()`. Away 10+ s locks (`left_page`); a check-in more than 45 s after
  the last one while the clock was running locks as `interrupted` (power cut, network, closed browser) and counts
  time only to the last check-in. Short trips are logged (`left_page` / `back` events).
- Clock: `used_seconds` + running stretch from `clock_started_at`; stopped while away, locked or cut off; restarts
  on the next check-in after an unlock. Time left = duration + `extra_seconds` − used. At zero `exam_checkin`
  hands in through `submit_exam_attempt`; the answers trigger refuses saves more than 60 s after time is up.
- `exam_unlock_attempts(session, attempt|null, note, reason)`: staff or an assigned conductor; reason from
  power_cut/network/device/left_page/other (other needs a note). Extra time: see below (ticked pupils or everyone,
  with a reason), 2 hours in all per pupil. `exam_room_info(session)` gives conductors the test name and time limit.
- `lock_exam_attempt` (old pages) now behaves as `away`.
- Test: [`exam-lockouts-pglite-test.mjs`](exam-lockouts-pglite-test.mjs) (31 checks). Conductor access:
  `supabase-migration/exam-conductor-pglite-test.mjs`.

## Pitfalls we hit
- **Learners saw "0 of 0 answered" (the school's long-standing complaint): the question read rule timed out.** It
  joined sessions, sign-in links and learners inside the rule, each with its own read rules and per-row permission
  functions, so the check ran past the site's statement limit; the page ignored the error. Fixed by
  `learner_sees_test(test, released_only)` (security definer, indexed lookups) in
  `20261125c_exam_questions_fast_learner_check.sql`. Never put joins across RLS tables inside a read rule that runs
  per row; call one definer function. The SQL editor has no time limit, so a check there can pass while the site
  times out: test as the learner on the site.
- Pages must show query errors (`error`), never treat them as "no rows". Found twice on 25 Nov 2026.
- Before 20261123b, unlocking cleared `locked_at` but left `status = 'locked'`, and the pupil page treats either as
  locked, so unlocked pupils stayed locked; non-staff conductors couldn't get in at all. Pupils reported "can't see
  the questions".
- Locking on every `blur` locked pupils whose phone screen dimmed or who tapped the address bar. Keep the 10 s rule.
- Pupils can't update `exam_attempts`; every pupil change goes through a security definer function.
- Nobody may sign in as a pupil. After a power cut pupils sign in with their own details.
- Until 20261124b every non-teaching staff member (front desk, nurse) could create, change and delete every test,
  question and correct answer, and read them through `is_staff()` in the pupil read rules.
- Raise messages are format strings: a `%` must be written `%%`.

## Hand-in, access and approval (20261124b_exam_hand_in_access_approval.sql + 20261124c schedule)
- `exam_finalise_attempt()` marks and hands in an attempt with its saved answers (internal). `exam_hand_in_open(session)`
  ("Hand in everyone" in the room; staff or the session's conductor). `exam_close_ended_sessions()` runs every 15
  minutes (pg_cron job `exam-close-ended-sessions`) for sessions whose end passed **more than 2 hours ago** and pupils
  silent for 30 minutes (decided 24 Nov 2026: a premature close must not be a final hand-in). Events
  `handed_in_by_school`. `exam_reopen_attempt(attempt, reason)` ("Let back in"): only school hand-ins (latest of
  submit/time_up/handed_in_by_school/reopened is handed_in_by_school), not after results are released, only while
  the session is open; logs `reopened`. A pupil's own Submit and time running out are final.
- Extra time: `exam_add_time(session, attempts uuid[] | null = everyone not handed in, minutes 1–60, reason
  late_start/interruption/access_arrangement/other (+note), note)`; room tick boxes use the `form` attribute to join
  the one Add time form.
- Access: `can_manage_test()` = admins, or teachers who created the test or teach its subject. Questions and
  solutions are for them (and pupils in an open/released session). Staff read sessions (`exam_sessions_staff_select`)
  to run rooms; `can_schedule_test(test, class)` lets teachers change sessions only for classes they teach that
  subject in (`exam_sessions_manage`). `/admin/exams/tests` is in route-access `resultsPrefixes` (admins + teachers)
  and the menu item has `roles: ["teacher"]`.
- Approval: `exam_tests.approval_status` draft → submitted → approved / returned, `academic_term_id`,
  `submitted_*`, `reviewed_*`, `review_note`; log `exam_test_events`. Only `exam_submit_test()` (needs a term and
  questions) and `exam_review_test()` (admins; approve needs the 20/80 tick, send back needs a comment; emails the
  teacher, category `exam`) change it: `exam_tests_approval_guard` refuses direct changes and forces draft on insert
  (so Duplicate makes a draft). Changing questions, answers, time or subject of a submitted/approved test puts it
  back to draft, and is refused while a session for it is open. `exam_sessions_need_approval` stops a session
  opening for an unapproved test. Backfill: tests with a session were set approved on the first run.
- Due date: `exam_questions_due(term)` / `questionsDue()` = Friday of week 2 (first Friday on or after the start, +7).
- Screens: `tests/[id]/approval-panel.tsx` (status, term, deadline, checks: policy format via `formatCheck`, answers
  set, repeats via `normalisePrompt`; send; approve/send back; history), actions `approval-actions.ts`, words in
  `src/lib/exam-approval.ts`. Tests list: approval badge, filter `?approval=`, term on create, counts. Session
  forms mark "(not approved yet)". Exams overview: waiting for approval, sessions open now, pupils locked.
- Test: [`exam-approval-pglite-test.mjs`](exam-approval-pglite-test.mjs) (52 checks; loads 20261124b and 20261125).

## Private papers and auto-open (20261125_exam_private_papers_auto_open.sql, issues12, 25 Nov 2026)
- `can_manage_test` = admin or the teacher who created the test (`created_by`); co-teachers of a subject can't see
  each other's papers (the school asked for strict isolation). `exam_can_see_test` limits reading test names:
  owner, admins, non-teaching staff, the session's conductors, learners who can see a session for it. App filters
  match (`teacherTestFilter`, `canManageTest` in teacher-access.ts). Admins hand a paper over with "Teacher who owns
  this paper" (`setTestOwnerAction`). Old tests with no `created_by` are admin-only until handed over.
- The session trigger `exam_sessions_need_approval` is gone: a session can be "Open to learners" before approval;
  every learner path checks `exam_test_approved(test)` (`can_student_view_session`, `can_student_access_session`,
  session and question read rules, `portal_student_exam_sessions`), so approval opens it with no second step.
  `sessionVisibility(..., approved)` says "Waiting for the test's approval". Changing a test is refused only while
  `exam_open_to_learners(test)` (approved and open); a submitted test just goes back to draft.
- Checks list question numbers (`number` = position on the test page, Q1 first) and, for repeats, the number in
  the other paper; teachers only compare with their own papers.
- A cut-off still locks and needs the conductor's (or staff's) unlock: the user asked to keep that step
  (25 Nov 2026) rather than resume automatically.

## Unapprove (20261127_exam_unapprove.sql, 27 Nov 2026)
- `exam_unapprove_test(test, reason, note)`: admins only; the test must be `approved`. Reasons (same codes/words in
  `exam_unapprove_reason_label()` and `UNAPPROVE_REASONS` in `src/lib/exam-approval.ts`): wrong_answer,
  question_error, format, repeated, syllabus, wrong_details, other (only Other takes text, 5+ characters; the note is
  dropped for the others). Sets `returned` ("Sent back"), `review_note` = "Approval taken back: …", logs
  `exam_test_events.action = 'unapproved'` with detail `{reason, reason_label, learners_sat, sessions_waiting,
  results_released}`, emails `submitted_by`/`created_by` (category `exam`).
- Refused while any attempt in an active session for the paper has no `submitted_at` (writing or locked): nobody's
  work is cut off. Sessions are left as they are and open by themselves after re-approval (learner checks use
  `exam_test_approved`). Released results stay visible (they don't depend on approval).
- Decided by the user (27 Nov 2026): a paper already sat can be unapproved; answers, marks and released results are
  kept. The page freezes questions once anyone sat it (`checkTestFrozen`), so the fix for a sat paper is Duplicate.
- Trigger `exam_questions_keep_answered`: a question with learners' answers can't be deleted (the FK cascade used to
  delete their answers). Untick Active instead.
- Screen: red-outlined "Unapprove this paper" button (`#unapprove`, a `<details>` under Approval, admins, approved only; the school missed it as plain text), opened by `?unapprove=1` from the red "Unapprove" link on approved rows of the Tests list,
  `unapprove-form.tsx` (reason select, Other field, confirm), `unapproveTestAction`. History labels:
  `APPROVAL_EVENT_LABEL`. Learn Centre: `LEARN.tests`.
- Open question for the school: resending after a send-back or unapprove updates `submitted_at`, so a paper first
  sent on time can show "Sent late" (policy: late = holiday salary forfeited).
- Test: [`exam-unapprove-pglite-test.mjs`](exam-unapprove-pglite-test.mjs) (33 checks).

## Session list names and secret codes (20261127b_exam_session_list_and_codes.sql, issue13, 27 Nov 2026)
- The school saw a teacher's Sessions list full of ID codes and "Another class": every staff member could read every
  session, but since 20261125 teachers can only read their own papers' names and their classes.
- Teachers now read only sessions where `teacher_sees_session(s)`: own paper, class teacher (`teacher_has_class`),
  subject teacher of that subject in that class (`teacher_teaches`), or conductor of the room. Admins and other staff
  see all. A class-less session of nobody's paper is visible to admins and other staff only.
- `exam_session_details(sessions[])` (definer, max 500): test name, subject, class, `approved`, `can_change`
  (`can_schedule_test`) for sessions the caller can see, and `secret_code` only for admins, the paper's owner and the
  room's conductors. Used by the Sessions list (names, "Code: …" or "Code: ask the paper's teacher", Edit/View), the
  session page (code, read-only for non-changers), `ExamRoom` (code banner) and the conductor's list. Every caller
  falls back quietly when the function is missing (before the SQL is run).
- **`secret_code` can't be read directly** by `authenticated`/`anon` (column grants: select on every other column).
  Learners used to be able to read the code of their own open session. Consequences: never `select("*")` on
  `exam_test_sessions` (permission denied), and **a new column on `exam_test_sessions` needs its own
  `grant select (col) … to authenticated`**. Writing the code still works (update/insert grants unchanged).
  Changers (`can_schedule_test` = admin or owner) always get the code, so saving the form never wipes it.
- Deploy order: code first, then the SQL (old pages selected `secret_code` and would fail after it).
- **Required code with none set** (20261127c): `start_exam_attempt` compares with `coalesce(secret_code, '')`, so
  `requires_secret_code` with an empty code locks every learner out. 9 live sessions were like that on 27 Nov 2026
  (found once admins could see codes). The forms refuse it, trigger `exam_sessions_need_code` (on insert or update of
  the two code columns; old rows stay until edited) refuses it, `exam_session_details` returns `code_set`, and the
  list, session page and exam room show "No code set: learners can't start". The SQL file ends with a query listing them.
- Test: [`exam-session-codes-pglite-test.mjs`](exam-session-codes-pglite-test.mjs) (39 checks, with 20261127c).

## After power cuts and network failures (20261130_exam_resilience.sql, 30 Nov 2026)
Decided by the user (30 Nov 2026): admins and the paper's teacher move exams (also after approval and mid-exam, which
pauses learners); lock settings are per session, admins only; with the away lock off the clock keeps running; admins can
both set an attempt aside and let a learner back in.
- **Why scores like 2/60 happened.** The old `ExamAnswersClient` sent one request per answer; a failed send showed
  "Not saved" until the next success flipped it back to "Saved" and was never retried; a change made while that
  question's previous send was in flight was dropped (`inFlightRef`), so slow networks kept an older choice or half a
  typed word; a 45 s cut-off locked and reloaded the page, losing unsent answers; and saves were refused while
  locked. Answers that never arrived can't be recovered from the database. Read-only check:
  `docs/checks/2026-11-30_cbt_lost_answers.sql` (two queries; uses `exam_attempt_answers.created_at`, because marking
  bumps `updated_at`; also flags answers on another paper, i.e. a session's paper swapped after it was sat).
- **Answers now (offline first).** `src/lib/exam-answer-store.ts` keeps answers in `localStorage` (`gf-exam:v1:<attempt>`,
  `{a, r, s}` = answer, device version, version the school confirmed) the moment they change; `ExamAnswersClient`
  sends pending ones in batches (debounced 400 ms for choices, 1.5 s for typing; retries 2→20 s, on `online`, on
  showing the page, every 15 s) to `/portal/exams/answer` → `exam_save_answers(attempt, jsonb[])`: newest `client_rev`
  wins (`on conflict … where excluded.client_rev > t.client_rev`), dedupes a question sent twice, rejects other papers'
  questions, never touches marks, returns `{state, saved{qid: rev}, rejected[]}`; refuses (state, not error) while
  locked/handed in/closed/60 s past time, so answers stay on the device. The device copy is merged after hydration
  (pending and newer than the school's wins), cleared on hand-in, and copies over 3 days old are purged (shared lab
  computers). Status: "All answers saved" / "Sending N…" / "N answers kept on this device, not sent yet" + Try now;
  each question "Answered · saved" or "Answered · not sent yet". Submit is client-side (`/portal/exams/submit` sends
  every pending answer, then `submit_exam_attempt`). `ExamGuardClient` calls `flushAnswers()` before every check-in (so
  time-up never hands in without them) and retries a failed heartbeat after 5 s (a blip isn't a cut-off).
  Learners can no longer insert/update/delete `exam_attempt_answers` (they could set `is_correct`/`awarded_marks`).
- **Moving.** `exam_move_session(session, starts, ends, reason, note)` (`can_schedule_test`): reasons
  `MOVE_REASONS`; a new start after now locks open attempts `rescheduled` (clock stopped); the conductor unlocks with
  reason `rescheduled`. Trigger `exam_sessions_guard_changes` (not definer: checks `current_user` = authenticated)
  refuses direct date changes, and any paper change, once `exam_session_has_attempts`; lock columns only through
  the function; a teacher's new session gets the usual settings. `exam_sessions_log_dates` logs every date change
  (`via` move/session_settings) in `exam_session_events` and calls `notify_class(…, 'exam_moved', …, ref = event id)`.
  Sessions have times now (`lagosStartIso`/`lagosEndIso`, blank = whole day; `formatLagosWhen`).
- **Lock settings.** `exam_test_sessions.lock_away_seconds` (5–600, null = never; default 10) and `lock_on_cutoff`
  (default true), column grants added. `exam_set_lock_settings` (admins, reason `LOCK_CHANGE_REASONS`) logs to
  `exam_session_events` and writes `lock_settings_changed` into every open attempt. Attempts copy the settings at start
  (`exam_attempts.lock_settings`). `exam_checkin`: away with lock off doesn't stop the clock; a cut-off (45 s, fixed)
  with `lock_on_cutoff` off logs `interrupted`, counts time only to the last check-in and restarts the clock; lock
  events carry `lock_after_seconds`. Shown on the session page, the Attempts page ("Exam conditions") and the room line.
- **Set aside / let back in / re-mark.** `exam_set_aside_attempt` (admins): finalises if open, sets
  `set_aside_*` (name snapshot), event `set_aside`; unique is now partial (`exam_attempts_one_current … where
  set_aside_at is null`); RLS and both exam views hide set-aside rows, `exam_set_aside_list(session)` lists them;
  `start_exam_attempt` ignores them, so the learner starts afresh. `exam_let_back_in(attempt, reason, note, minutes
  0–120)` (admins): any hand-in, session open now, results not released, 2 h extra cap. `exam_remark_attempts(session,
  attempts|null, reason, note)` (admins and the paper's teacher; admins only once released) logs `remarked` from/to.
  One marking function `exam_mark_attempt` (blank never correct; true/false case-insensitive; fill-in-the-blank
  ignores case and extra spaces; total = all active questions, which fixes "Recalculate totals" leaving unanswered
  questions out) used by submit, finalise and re-mark. `exam_attempt_health(session)` feeds "Check for lost answers".
  Screens: `src/components/exams/session-schedule-panels.tsx`, `attempt-tools.tsx`, actions
  `src/lib/exam-resilience-actions.ts`, words `src/lib/exam-resilience.ts`.
- **Who can change marks.** Staff `for all` rules on attempts, answers and `exam_malpractice_events` are gone: staff
  read; admins and the paper's teacher (`exam_can_mark_attempt`) update marks only (guards `exam_attempts_guard`,
  `exam_answers_guard`, not definer, compare `to_jsonb(new) - allowed`), logged by definer after-triggers
  (`marks_edited`, `answer_marked`) via a transaction-local flag; no insert/delete from the website.
- **Time after going quiet** (found in the live check, 30 Nov 2026): `exam_finalise_attempt` now stops the clock at
  the last check-in when it is 45+ s old; before, the close job counted every hour after the learner left (one
  20-minute paper showed 2,351 minutes used), and the old `submit_exam_attempt` never added the last stretch. When a
  learner has no time left, `exam_let_back_in` needs extra minutes and sets their used time to the limit first, so
  they get exactly those minutes (old figure logged as `used_seconds_before`).
- Pitfall: a **security definer trigger always sees the function owner as `current_user`**, so it can't tell a direct
  edit from the school's own functions. Guards that check `current_user` must be plain (invoker) functions; put
  logging in a separate definer trigger.
- Tests: [`exam-resilience-pglite-test.mjs`](exam-resilience-pglite-test.mjs) (131 checks, runs the check file too);
  the lockouts, approval and unapprove tests now save answers through `exam_save_answers` and load 20261130 last.
  `supabase-migration/exam-conductor-pglite-test.mjs` reloads 20261123b, which re-creates the old 3-argument unlock,
  so its unlock rows show "not unique": a test artefact, not a live problem.

## Every session has a class (20261125e_exam_session_class_required.sql, 25 Nov 2026)
- A session with no class used to mean "every class", so papers scheduled without one were open to the whole school
  (10 were on 25 Nov). Now trigger `exam_sessions_need_class` refuses a new session, or taking the class off one,
  without a class ("Choose the class that sits this exam."). A trigger, not a check constraint, so the school's own
  functions can still release/close old class-less sessions.
- Every learner check needs `s.class_id = st.class_id` (`can_student_view_session(_results)`,
  `can_student_access_session`, `portal_student_exam_sessions`, `learner_sees_test`, `learner_sees_session`).
  Decided by the user: old sessions with no class are hidden from learners until an admin picks the class.
  A paper for several classes needs one session per class.
- Screens: Class is required on both session forms. Staff and conductors still see class-less sessions, flagged, never
  hidden (the user, 25 Nov): the sessions list and the conductor's list mark "No class: learners can't see it"
  (use `s.class_id`, not the joined class: teachers can only read their own classes), the list filters
  `?class_id=none`, `sessionVisibility` says "No class chosen", the Exams overview warns with a count, and the exam
  room (`ExamRoom`, admin and conductor) shows a red notice.
- Test: [`exam-session-class-pglite-test.mjs`](exam-session-class-pglite-test.mjs) (19 checks).
- Speed (20261125d): the "who is asking" part of the exam read rules is `(select public.exam_viewer_kind())`, worked
  out once per request, and the learner checks are `learner_sees_test` / `learner_sees_session`.

## Expert review
Before calling the work done, answer these as an examinations officer with 30+ years (WAEC/NECO-style CBT) would. Where an answer needs a decision the school hasn't made, ask.
- **Fair to the candidate:** can an interruption that isn't the pupil's fault cost them time or marks?
- **Secure:** can a pupil see questions before the session opens, answers after time, or other pupils' work?
- **Recorded:** is every lock, unlock, extra minute, hand-in, move, lock-setting change, set-aside, re-mark and mark
  change recorded with who did it, and can an auditor see the conditions the exam was sat under?
- **Nothing lost:** does every answer reach the school, or stay on the device until it does, through a power cut, a
  reload, a lock and the last seconds before time runs out?
- **Workable in a hall:** can one conductor recover a whole room after a power cut in under a minute?
- **Taking approval back** never cuts off a pupil who is writing, and never changes or deletes answers, marks or
  released results.
- **Approved questions only** reach pupils: a session can't open for an unapproved test, and changes send it back to draft.

---
name: results-and-reports
description: Use for anything about academic results, result sheet columns, welfare scores, report cards, publishing, final/locked scores, correction requests or the results history.
---

# Results, welfare and report cards

## How it fits together
- **Who works on results:** admins (every class) and teachers (subjects they teach). Front desk and nurse have no
  access (`can_edit_results()`, `resultsPrefixes` in `route-access.ts`, `roles: ["teacher"]` nav items; migration
  20261111b). Front desk can only read Published results. Test: `node results-access-pglite-test.mjs <repo>` (this
  folder; needs `@electric-sql/pglite@0.2.17`).
- **Result sheet** (`/admin/academics/results`): one sheet per class + subject + term. Columns are
  `academic_assessments` with `on_result_sheet = true` (`title`, `max_score`, `position`, `component_group`
  ca/exam/other). Subject score = sum of scores / sum of column maxima × 100 (`subjectPercent` in `src/lib/results.ts`).
- **Result management** menu (issue 8): Class result sheet (bulk entry/edit, Excel paste via `bulkUpload`, CSV
  download at `/admin/academics/results/template`), Single pupil results (`/admin/academics/results/pupil`), Report
  cards, Correction requests, Results history, Grading & layouts. Sheets open straight onto their columns through
  `ensure_result_sheet()` (20261026); no set-up step. The sheet shows a class summary, column averages and a per-pupil
  stacked bar coloured by column kind (`groupColors` in `src/lib/results.ts`, validated with the dataviz skill).
- **Grades** come from `grading_scales` (with `remark`, e.g. A Excellent); school default 80/70/60/50 bands. Show the
  remark with `gradeRemark()`.
- **Default columns**: `result_layouts` (class+subject → class → level → school → built-in). Admins edit level/school
  layouts on `/admin/academics/config`; teachers can save one for their class+subject from the sheet.
- **Welfare is weekly** (20261102; `/admin/welfare/scores`, criteria at `/admin/welfare/criteria`): `welfare_criteria`
  per level, total 100 (school's marks: Attendance 15, Punctuality 10, Uniform 10, Conduct 15, Politeness 10,
  Honesty 5, Cooperation 5, Attentiveness 5, Leadership 5, Participation 20). Sources: `rating` (class teacher rates
  1–5 in `welfare_ratings`, one row per pupil + criterion + `week_start` Monday), `attendance`, `punctuality`,
  `uniform`, `conduct` (discipline severity × penalty from `welfare_scoring_rules`), each worked out from that week's
  records. Each week is out of 100; a week counts once the pupil is rated that week; term welfare = average of the
  counted weeks (`scoreWelfareWeekly`). A record-based criterion with no records that week is left out and the rest
  scaled. Health incidents never count. Ratings with `week_start` null are old whole-term ratings: a term with only
  those uses `scoreWelfareTerm` (`report.welfareMode === "term"`) until its first weekly save.
  `StudentReport.weeklyWelfare` is always the week-by-week result (the score sheet uses it); `welfare` is what counts.
- **Record-based criteria are filled at the source, never typed on the score sheet** (the school's choice: a typed
  override was built and dropped). The score sheet's "This week's records" box and the "Fill in →" column links open
  the attendance register, uniform check sheet and discipline form on the class and day with `?back=<score sheet
  url>` (`scoreSheetBack()` in `welfare/_ui.tsx` only allows the score sheet; `BackToScoreSheet` shows the way back).
  Attendance and uniform are whole-class sheets saved once (everyone starts Present / Neat; `orig:` fields skip
  unchanged pupils); discipline records take a "when it happened" date so they land in the right week.
- **Compulsory weeks** (20261104; admin-only `/admin/welfare/weeks`): `welfare_compulsory_weeks` (term + Monday),
  changed only through `set_welfare_compulsory_weeks(term, weeks[])` (admin check, replaces the list). `TermWeek.compulsory`;
  `ClassReport.compulsoryMissing` lists compulsory weeks where some pupils' week doesn't count yet (weekly mode, rated
  criteria only) and `completeness.ready` needs it empty. Publishing is **refused** (not "publish anyway") on both the
  Report cards page and Result publications while it has anything in it. No weeks chosen = nothing compulsory.
  Score sheet UI: `week-strip.tsx` (weeks with status) + `weekly-grid.tsx` (client grid: live totals, copy last week,
  fill empty, unsaved warning) + Term summary tab. Logic: `src/lib/welfare.ts`.
- **Report cards** (`/admin/academics/reports`, `/comments`, `/print`; portal `/portal/academics`): all built by
  `buildClassReport()` in `src/lib/term-report.ts` so every view agrees. Final score (`termTotal`) = (academic average + welfare) / 2,
  only when both exist. Call it "Final score" on screen. Positions rank on term total (ties share). Comments in `report_card_comments`
  (head comment admin-only, enforced by trigger). Printable component: `src/components/report-card.tsx`.
- **Report card layout** (`src/components/report-card.tsx`): the term result comes first (final score /100, grade +
  remark, position, and the sum "(academic + welfare) ÷ 2" with the academic grade and welfare award), then subjects,
  welfare (weekly scores, missed weeks shown as "–"), comments, and keys (final score rule, grading key, welfare
  award marks from `ClassReport.welfareAwards`). If either half is missing it says "Not ready yet" and why.
- **Section settings** (20261210, `src/lib/result-display.ts`): `classes.section` (nursery_primary / junior_secondary /
  senior_secondary; set by trigger from level + name, admins move secondary classes with `set_class_section`) and
  `result_section_settings` (one row per section: `show_positions`, `award_top_places` + `top_places` 1–3,
  `award_best_in_subject`, `award_welfare`, `signatory_title`, `print_signatures`), changed only by
  `set_result_section_settings` (admin, logged in `result_signing_log`). Admin page `/admin/settings/results-and-certificates`.
  `buildClassReport` puts the class's settings in `report.display`, so a published copy keeps what it was published
  with; **always read them with `displayOf(report)`** (old copies have none → the school's defaults: positions off,
  2 top places, all certificates, signatures printed). A reader who can't see the settings gets the defaults, which
  never show more than the school asked.
- **Positions** are still worked out (staff lists, certificates) but `ReportCard` shows them only when
  `displayOf(report).showPositions` (overall and per subject). Staff print pages take `?positions=1|0` to override for
  one printout. Portal: `showPositions={canRank ? undefined : false}`.
- **Certificates** (`src/lib/certificates.ts` `awardsFor`, `awardKindsFor`, `src/components/certificate.tsx`): per the
  section's settings: top places named by `placeTitle()` ("Overall Best in Class", "Second Overall Best in Class",
  "Third …"; ties "Joint …", and a tie skips the next place), best in each subject, welfare Gold/Silver/Bronze.
  Places/subjects need ≥ 2 pupils with a score. Admin page `/admin/academics/reports/certificates` (tabs only for the
  kinds the section gives, who-gets-what list, print); portal `/portal/academics/certificates`. A4 landscape via
  `@page certificate` + `.gf-certificate` in `globals.css`; sizes are `cqw` so the design scales from phone to paper.
- **Signatures** (20261103 + 20261210, `src/lib/signatures.ts`): staff save one signature on `/admin/profile#signature`
  (`staff_signatures`, **readable only by its owner** since 20261210; admins see who has one via
  `staff_signature_holders()`). Signing is per class + term on `/admin/academics/signing` through
  `sign_class_results(term, classes[], line)`: line `class_teacher` (active `teacher_class_assignments`) or `head`
  (the class's `result_signatories` row, chosen by admins per class; only admin/teacher accounts). Results must be
  final (`results_are_final`: published, or every subject on the report card has a `result_sheet_locks` row). The
  sign-off (`result_signoffs`) keeps its own copy of the picture, name and title, so a profile change never alters
  signed results. A trigger on `result_audit_log` ends every current sign-off of the class + term when a score,
  column or welfare rating changes, a sheet is unlocked or a correction is approved; the page then shows "Ready to
  sign" again. Take back: `withdraw_result_signoff` (the signer or an admin, with a reason). Report cards print
  them under the comment boxes, certificates on their lines, via `loadResultSignatures(client, report)` (staff
  client, or the service key on portal pages after the portal's checks). `loadSigningStatus` feeds the
  Certificates page card. `school_settings.head_teacher_id` is no longer used. Test:
  `node result-signing-pglite-test.mjs <schema.sql> <migration>` (this folder, with `pglite-full-schema.mjs` and
  `pglite-split.mjs` from the supabase-migration skill beside it).
- **Signing stays deliberate** (school request "signatures automatically on result sheets and certificates",
  decided 18 Dec 2026): never print a signature the person didn't give on Sign results. A signature attests the
  results were checked; auto-stamping would put it on cards the signer never saw and on cards changed since. One
  press already signs every ready class (all ticked by default). Instead of automation:
  - Reminders (20261218e): `result_signing_reminders_run()` (pg_cron `result-signing-reminders`, weekdays 06:15 UTC)
    emails each person once, category `results` (own switch `email_preferences.results`): final + unsigned classes on
    their line at most every 3 days; "save your signature" weekly when they hold a line but have none. Last sent per
    person and term in `result_signing_reminders` (server only). Term = `result_signing_current_term()`.
    What each person is told is worked out in one place, `result_signing_reminder_for(user, term)`. Out-of-date
    reminders are stopped (decided 18 Dec 2026): triggers on `result_signoffs`, `staff_signatures`,
    `teacher_class_assignments`, `result_signatories`, `result_sheet_locks`, `result_publications` and
    `classes.active` call `result_signing_reminders_refresh(users)`, which cancels a waiting email ("No longer
    needed") or replaces it with a corrected one. They exit at once when no results email is waiting, and swallow
    their own errors so they can never block signing. Sent emails can't be recalled.
  - Settings > Results and certificates warns about people who sign with no saved signature, classes with several
    class teachers (any one can sign the line), and classes with no class teacher or no head.
  - Live data on 18 Dec 2026: 10 of 17 class teachers and the secondary Principal had no saved signature; JSS and
    SSS classes had 3 to 5 "class teachers" each (subject teachers entered as class teachers).
- **Who may view report cards** (20261211_report_card_viewers.sql, school decision 11 Dec 2026): admins and the class
  teacher prepare and publish; teachers who teach a subject in the class and the class's Head Teacher/Principal may
  **view and print** its report cards, certificates and Published results, nothing more. The database decides:
  `report_viewer_class_ids()` / `can_view_class_reports(class)`; `published_results` and `result_signoffs` policies use
  the same list. In the app, `reportClientFor()` in `reports/_shared.tsx` returns the person's own client for managers,
  or (after the database check) the service key for viewers, because a subject teacher's RLS only reaches their own
  subjects. Every write (publish, comments, welfare) still checks `canManageClassReports`; never pass the viewer's
  service client to a write. Viewers get `ViewOnlyReports` on the Report cards page and "(view only)" in the picker.
  Test: `node report-viewers-pglite-test.mjs <schema.sql> <20261210 migration> <20261211 migration>`.
- **Comments** (`reports/comments`, 20261212): beside each learner `TermRecord` shows the term from
  `loadCommentEvidence()` (`src/lib/comment-evidence.ts`: weekly welfare and trend, best/weakest subject, exam vs CA,
  attendance, discipline cases, assignment feedback read with the teacher's own access). `src/lib/comment-checks.ts`
  is pure (runs in the browser): `suggestFromFacts()` drafts a comment from that record, `commentWarnings()` flags
  wording that doesn't match it (warm words + score < 50, harsh words + score ≥ 70, conduct praise + discipline or
  welfare < 60, another learner's name, same text for 3+ learners). Warnings never block saving or signing.
  Every comment change is logged to `result_audit_log` (comment_added/changed/removed with old and new text, by
  trigger `report_card_comments_log`; read by admins and the class teacher, not subject teachers). The lapse trigger
  ends both signatures on a class teacher comment change and only the head's on a head comment change.
  `report_card_comments_guard` (older) keeps the head comment admin only. Sign results shows missing comments via
  `result_comment_counts(term, classes)`. Test: `comment-log-pglite-test.mjs <schema> <20261210> <20261211> <20261212>`.
- **Not decided / not built:** an optional weekly note from the class teacher with each welfare score (new personal
  data: the school must decide who reads it). Checks on comments that may not match aren't shown on Sign results.
- **Fee hold** (`src/lib/fee-hold.ts`): the portal report card and certificates stay hidden while the pupil has
  unpaid invoices (any status but void; app invoices stay `draft`) for that term or earlier (read from `finance_invoice_balances` with the service key, so the
  other parent's invoices count). Parents get the amount and "Pay fees"; pupils are told to ask a parent. If fees
  can't be read, the report stays hidden ("unknown"). Admins see "Held from parents: fees owed" on Report cards.
  Staff printing is not held. Portal loading is shared in `src/app/portal/academics/_load.ts`.
- **Integrity** (migrations 20261023, 20261024):
  - A sheet is locked when submitted as final (`result_sheet_locks`, `submit_result_sheet`) or when the class+term
    is published. Locked = nobody can change scores or columns; triggers refuse it.
  - Admin unlock needs a reason (`unlock_result_sheet`); unpublish is admin-only with a reason (`unpublish_term_results`).
  - Teachers ask for changes with correction requests (`request_result_correction`; admin
    `decide_result_correction`). Approval applies the change; a stale request (score changed since) is refused.
  - `result_audit_log` is written only by triggers. Admins read all; teachers read their classes/subjects.
    Page: `/admin/academics/audit` ("Results history"). Corrections page: `/admin/academics/corrections`.
- **Published results** (issue 10; `/admin/academics/published`, `/view`, `/print`, `/download`; migration 20261106):
  a read-only archive of every published class + term. On publish (Report cards page and Result publications page)
  `archivePublishedResults()` in `src/lib/published-results.ts` builds the class report with the **service key** and
  upserts a copy into `published_results` (whole `ClassReport` in `report`, a small `pupils` summary for the list and
  pupil search, class/term/year names so it survives a deleted or merged class). Nobody writes the table from the
  browser (no write grants); RLS read = `can_view_published_results(class)`: admins and front desk (admissions)
  every class, teachers only their class-teacher classes; subject teachers, nurse, parents, pupils none. Unpublishing
  deletes the publication, which sets `publication_id` null: the copy is kept but leaves the list; republishing
  replaces it. Publications from before the archive have no copy: they're worked out live (service key, after
  `scopeAllows`) and admins get "Save copies now". Pages name a result by `?copy=<id>` or `?class_id&term_id`
  (`publishedKeyParams` / `readPublishedKey`). Always read copies with the user's own client so RLS decides.
- **Portal report cards** (`src/app/portal/academics/_load.ts`, shared by the report card and certificates pages):
  after checking the parent is linked to the child (or it's the pupil's own login), the terms are (1) every
  `published_results` copy whose `pupils` contains the pupil id (`.contains("pupils", JSON.stringify([{ id }]))`,
  service key), published or with its class deleted, whatever class the pupil is in now; plus (2) publications of the
  pupil's **current** class with no copy yet, built live as before. A current-class publication that has a copy is
  shown only from the copy (a pupil who joined after publishing isn't in it, so doesn't get it). Links use `?copy=`
  or `?pub=` (`termParams()`); an old `?pub=` link opens its copy. Pickers (`_parts.tsx`): a school-year row
  ("2025/2026 · JSS 1A") when there's more than one, then that year's terms. The fee hold uses the copy's
  `report.term`, so it still applies per term. The class report stays on the server: `ReportCard` and `Certificate`
  are server components; never pass `report` to a client component.

## Rules
- **Subjects belong to a section** (`subjects.section`: `school` = creche & primary, `college` = secondary, `both`).
  `class_subjects` refuses a subject from the other section, and a subject's section can't change while a class in
  the other section takes it (20261215c). A class works only with its assigned subjects: Result sheet, Single
  learner results and report cards list only `class_subjects` (no fallback to "all subjects"), and
  `ensure_result_sheet` refuses an unassigned subject. Report cards warn (`unlistedSubjects`) when a subject with
  scores isn't on the class's list. Correcting a class's list is a data step the user approves first.
  Applied 16 Dec 2026. YEAR2's First Term IRS scores were moved to IRK (the user: "it is irk") the way
  `merge_subjects_unchecked` moves them: `app.result_lock_bypass` on, insert into the IRK column of the same title
  `on conflict do nothing`, then delete from IRS only scores IRK now holds with the same value (logged by the
  triggers as "System"). A clash (different score already on IRK) stays on IRS for the user to decide.
- **Calendar checks** (`src/lib/calendar-checks.ts`): terms with dates backwards, outside their session, or named
  for another session, and sessions longer than a year, warn admins on the dashboard and on Academic years & terms,
  which now lets admins edit a session's or term's name and dates (not move a term to another session: its results
  carry the session).
- **Preview before signing.** `?preview=class_teacher|head` on the report card print page and Certificates puts the
  signed-in person's saved signature on their line (`withPreviewSignature` in `src/lib/signatures.ts`) only if they
  are on that line and it isn't signed. Every copy carries `PreviewWatermark` ("Preview · not signed", prints too)
  and there is no Print button. Nothing is saved. Never let a preview print without the mark.
- Never write scores, ratings or columns around the locks, and never write to `result_audit_log` from the app.
  Trusted bypasses use `set_config('app.result_lock_bypass', 'merge' | 'correction', true)` inside definer functions only.
- Save only changed cells (`orig:` hidden inputs) on every grid.
- Never ignore a read error on columns or scores: a blank grid looks like "no scores entered" and invites re-entry.
  Show an `Alert` instead, and pass every database error through `resultsErrorMessage()` (`src/lib/results.ts`).
- The result sheet's states, in order: no sheet chosen → couldn't load (error) → no columns and user can't teach it →
  no columns but locked/published (admin gets the unlock form there) → no columns (set-up form, with the reason if
  `ensure_result_sheet` failed) → the sheet.
- Keep the PGlite tests for locks/corrections passing when touching these triggers (see supabase-migration skill).
- Report-card numbers must come from `buildClassReport`; don't recompute elsewhere.
- A list of a class's pupils **for a term** (sheets, report cards) uses `classPupilsInTerm(supabase, classId, termId)`,
  never `.from("students").eq("class_id", …)`. It only decides who is listed; it never writes or unlocks results.

## Pitfalls we hit
- "infinite recursion detected in policy for relation academic_assessments": the parent policy on columns read
  scores while the teacher policy on scores read columns. Fixed in 20261028 with definer helpers
  (`can_manage_results`, `can_manage_assessment`, `portal_can_see_assessment`). The page swallowed the error, so
  "Open sheet" looked like it did nothing and "Create sheet" showed the raw message.
- Reports used to be rebuilt from pupils' **current** class (`students.class_id`), so a past term changed once pupils
  moved up. Since 20261118b the roster of a class **for a term** comes from the class history (`student_class_terms`)
  through `classPupilsInTerm()` (`src/lib/class-history.ts`, used by `buildClassReport`, the result sheet, its CSV
  template, bulk upload, CBT import and the pupil results page); see the pupil-class-history skill. Published copies in
  `published_results` are still the frozen record and the portal reads them first. Publications from before the archive
  show only for the current class until an admin saves copies ("Save copies now" on Published results).
- supabase-js `.contains(col, [..])` with an array writes a Postgres array literal `cs.{...}`; for a jsonb column
  pass a JSON string instead.
- Upserts logged phantom "score entered" entries; the guard skips the insert path when the row exists.
- A pupil with no scores ranked first on welfare alone; term total now needs both halves.
- Attendance/uniform/discipline rows are sometimes saved without a term id; `termFilter()` also matches by the term's dates.
- Weeks are Lagos dates: `lagosDay()` for timestamps (`occurred_at`), `mondayOf()` for the week. Month names are
  spelled by hand (`en-GB` gives "Sept" on some servers).
- Before 20261102 is run there is no `week_start` column: `buildClassReport` probes for it (`weeklyReady`) and falls
  back to whole-term ratings instead of silently showing none. Only a "column/table doesn't exist" error
  (`isMissingColumnError`: 42703, 42P01, PGRST204, PGRST205) means "not run yet"; any other error goes to
  `weeklyCheckError` and the score sheet shows the database's real message. (Nov 2026: the page told the school to run
  20261102 again after they had run it, because every probe error was treated as "missing". When a "needs a database
  update" message is reported after the SQL was run, first check in the SQL editor that the column really exists in
  the project the live site uses, then `notify pgrst, 'reload schema';`.)
  The probe must read **no rows** (`.eq("class_id", classId).limit(0)`). It was `limit(1)` on the whole table: for a
  teacher, RLS checks every row of every class looking for one they may see, which hit the API's statement timeout
  (a few seconds for logged-in users) on the live site, so teachers got the "run the update" warning while admins didn't.
  The SQL editor has no such timeout, so impersonating the teacher there looked fine. Never probe a big RLS table with an
  unfiltered `limit(1)`.
- Who scores welfare: admins, non-teaching staff, and the **class teacher** (`teacher_has_class`); subject-only teachers
  are refused by design (database and `canManageClassReports`). The page decides "class teacher" from
  `getTeacherAccess`, which reads `teacher_class_assignments` as the teacher, so it needs the policy
  `teacher_class_assignments_teacher_select` (20260224, restated in 20261113d). Without it the database would still
  accept the save, but the page says "Only the class teacher or an admin can score welfare". When a teacher reports a
  welfare problem, run the check in the user's notes (impersonate the teacher in a `begin … rollback`, try a save inside a
  `do` block and `raise exception` with the findings, so nothing is kept and the result shows in the SQL editor).

## Expert review
Before calling the work done, answer these as an examinations officer (30+ years of school assessment and reporting) would. Where an answer needs a decision the school hasn't made, ask.

- **Integrity first.** Locks, the history and correction requests exist so a published result can always be
  explained. A change that weakens any of them needs the user's explicit decision.
- **Check before publishing.** Missing scores, scores above the maximum, a whole class with the same mark, or a
  subject far out of line with the others should be flagged to a person before results go out.
- **Publishing is an event,** done by a named person at a known time; corrections after it are requests, decided and
  logged.
- **Report cards are official documents:** the same grading scheme, layout, signatures and dates for every pupil in
  the term.
- **Confidentiality.** Families see only their own child; class positions and comparisons follow the school's
  policy.
- **Withheld results** (unpaid fees) are handled sensitively: the child sees a kind message, the parent sees why.

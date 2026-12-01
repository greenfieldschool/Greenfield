---
name: database-performance
description: Use when the site is slow or times out ("system is very busy", 504 MIDDLEWARE_INVOCATION_TIMEOUT), the Supabase CPU or disk IO budget is high, before choosing a compute size, or to load test the database or prove that an access-rule change keeps who-sees-what the same.
---

# Database performance and load testing

## When to use
- Sign-in or pages time out, Supabase shows high CPU or a low "Disk IO balance", jobs fail with "job startup timeout".
- Writing or changing row level security (RLS) on a table people read often.
- Deciding whether the school needs a bigger Supabase compute size.
- Not for one slow page with an obvious N+1 in the code (admin-portal-page covers reads that scale).

## Where things live
- `loadtest/`: a local copy of the database in Docker, filled with a made-up school, plus the load test.
  - `stubs.sql`: Supabase's roles, `auth.uid()` read from `request.jwt.claims` (as on Supabase), storage/cron stubs.
  - `seed.sql`: 600 learners in 30 classes, 51 staff, 450 parents, a term of attendance, welfare and scores,
    480 exam papers with 30 questions each. Ids are `md5('<kind>:<n>')::uuid` (`staff:1-3` admins,
    `staff:4-48` teachers (4-33 class teachers), `staff:49-50` front desk, `staff:51` nurse, `parentuser:<n>`,
    `learneruser:<n>`, `student:<n>`, `class:<n>`, `test:<n>`, `session:<n>`, `attempt:<t*100+i>`).
  - `personas.sql`: a super admin (`staff:52`) and a parent of two (`parentuser:5`), for the equivalence check.
  - `as` / `q` / `timeq.sh` / `queries.sh`: run SQL as a signed-in user, time the heavy queries per kind of user.
  - `equiv.sql`: for every table with RLS and every kind of user: rows seen (count + fingerprint), rows an UPDATE
    and a DELETE would touch (rolled back), or the error. Run before and after a change; the outputs must match.
  - `bench/*.sql` + `reset-exams.sql` + `run-load.sh`: pgbench page mixes (staff dashboard, teacher pages, parent
    portal, learners writing an exam) with the container limited to a server size.
- `docs/migrations/20261201_faster_access_rules.sql`: the rewrite of the access rules (see Rules).

## Steps
1. **Find the cost on live first.** In the Supabase SQL editor (read only):
   `select calls, round(total_exec_time::numeric/1000) as total_seconds, round(mean_exec_time::numeric,1) as avg_ms,
   left(query,300) from extensions.pg_stat_statements order by total_exec_time desc limit 20;`
   and `pg_stat_activity` for anything stuck, `cron.job_run_details` for jobs. Map each query to its page (`grep`).
2. **Build the local copy** (Docker Desktop must be running; image `postgres:15`):
   ```bash
   cd .claude/skills/database-performance/loadtest
   docker run -d --name gf-pg -e POSTGRES_PASSWORD=pg -p 55432:5432 postgres:15 -c shared_preload_libraries=pg_stat_statements -c max_connections=120
   ./q -f stubs.sql
   sed -E 's/create extension[^;]*;//Ig' ../../../../docs/schema.sql > schema.sql   # then run it twice:
   ./q -f schema.sql; ./q -f schema.sql      # the second pass only reports "already exists"
   ./q -v ON_ERROR_STOP=1 -f seed.sql && ./q -f personas.sql
   ```
   A second container on port 55433 (`PGPORT=55433 ./q …`) holds the "after" copy.
3. **Time the queries** per kind of user: `bash queries.sh` (best of three, planning + execution).
4. **Prove access is unchanged**: `./q -f equiv.sql > before.txt` on the old copy, apply the migration on the new
   copy, `./q -f equiv.sql > after.txt`, `diff before.txt after.txt` must be empty. Takes 20-60 min on the old,
   slow rules (it reads, updates and deletes every table as ten kinds of user); run it in the background.
5. **Exam with N learners** (`loadtest/exam50/run.sh <container> <port> <cpus> <memory> <label> [staff]`): 50 learners
   open the exam over a minute, write for 3 minutes (check-in every 5-25 s, answers saved), hand in; counts learners
   locked by the 45-second cut-off rule. Action times are recorded inside the database (`bench_times`).
6. **Load test** both copies at the server sizes in question:
   `./run-load.sh gf-pg 55432 0.1 512m "Nano, before"` then the same for the new copy and other sizes.
7. Write the results for the school in plain words: pages per second and seconds per page, before and after.

## Rules
- **A check that does not depend on the row must be written `( SELECT f() )`** in a policy (`is_admin()`,
  `is_staff()`, `current_role()`, `exam_viewer_kind()`, `auth.uid()` …). Bare, Postgres runs it again for every row.
  Supabase's own linter calls this `auth_rls_initplan`.
- **A check that depends on the row** (class, paper, assessment, session) is written as
  `col = ANY ((( SELECT public.rls_<my list>() ))::uuid[])` with an `rls_*` function that works the list out once
  per request. Note the `::uuid[]`: without it Postgres reads `= ANY ((SELECT …))` as a subquery and fails with
  `operator does not exist: uuid = uuid[]`. Lists of everything (admins) are short-circuited with an
  `( SELECT is_admin() )` OR first, never built as a huge array.
- The lists 20261201 provides: `rls_staff_sees_all_classes()`, `rls_assigned_class_ids()`, `rls_teacher_class_ids()`,
  `rls_subject_class_ids()`, `rls_own_test_ids()`, `rls_teacher_assessment_ids()`, `rls_conducted_session_ids()`,
  `rls_teacher_session_ids()`, `rls_learner_session_ids()`, `rls_my_learner_ids()`, `rls_my_children_ids()`,
  `rls_my_guardian_ids()`, `rls_portal_assessment_ids()`, and `rls_teacher_subject_keys()` ("class:subject" keys for
  teacher_teaches: `c:s`, `c:` for a class teacher's class, `c:*` when that class has no subject list).
- Parent and learner rules are written `student_id = ANY ((( SELECT public.rls_my_children_ids() ))::uuid[])`, not
  `EXISTS (… guardian_user_links … student_guardians …)`: permissive policies are combined in name order, so a
  `…_parent_select` EXISTS ran for every row even when a teacher was asking.
- Inside an `rls_*` function, call other lists as `(select public.rls_x())`, or they run once per row there too.
- **After any later migration that creates or replaces policies, run 20261201 again** (safe to repeat; it only
  rewrites rules still in the slow form and keeps the first saved original). Undo:
  `20261201_faster_access_rules_undo.sql` (puts back every rule from `rls_policies_before_20261201`).
- `rls_*` functions copy the check they replace exactly (same tables, same `active` flags, same role test) and are
  `stable security definer set search_path = public`, executable by the same roles as the original.
- New policies: write them in the fast form from the start. 20261201 rewrites the rules found in the database, so a
  new rule written the slow way stays slow until someone runs it again.
- Results on 1 Dec 2026 (600 learners, CPU limited with Docker; Nano worst case = 0.1 CPU once its burst allowance
  is spent, Small = 0.4): old rules, 5 people at once on Nano: school-day pages about 4 minutes each, exam actions
  2.3/s; new rules: 3.4 pages/s (1.5 s each) and 9.8 exam actions/s; on Small 13.9 pages/s and 37 exam actions/s.
  Without a limit one page took 0.65-1.2 s before and 30-67 ms after. The test leaves out the sign-in service and
  PostgREST, which share Nano's CPU on Supabase, so live capacity is lower.
- 50 learners sitting an exam (1 Dec 2026, CPU limited as above): old rules on Nano: opening the exam ~3 min,
  36 of 50 locked by the cut-off; new rules on Nano: mostly fast but bursts of 13-50 s, 6-30 of 50 locked (varies
  run to run); new rules on Micro (0.2 CPU, 1 GB): 0 locked, worst check-in 0.9 s (6 s with 10 staff browsing);
  Small (0.4, 2 GB) with staff: 0 locked, worst 1.6 s.
- Never load test or seed the live database. The local copy uses made-up people only.

## Pitfalls we hit
- 30 Nov - 1 Dec 2026: the live database (Nano, free) sat at 97-98% CPU and sign-in failed at about 7 people at once.
  `pg_stat_statements` showed the Tests list reading all questions (33,716 calls) and the dashboard's counts; the local
  copy showed why each was slow: counting 600 learners took 200-500 ms because `staff_can_class(class_id)` ran
  `is_admin()`, `is_staff()` and `current_role()` (each a profiles lookup) for every row; a teacher's question list
  took 6.2 s. After 20261201 they take about 5 ms and 16 ms.
- `x = ANY (( SELECT f() ))::uuid[]` casts outside ANY and fails (`text = text[]`); the cast must be inside:
  `x = ANY ((( SELECT f() ))::uuid[])`.
- Fingerprints of rows differ between two separately seeded copies (created_at, random ids); `equiv.sql` hashes only
  columns without times or random defaults. Counts, update/delete counts and errors compare as they are.
- After the first rewrite the school-day pages were still slow at Nano's CPU share: the remaining cost was the
  parent/learner EXISTS rules and nested list calls. Measure per statement with `pg_stat_statements_reset()` +
  `pgbench -f bench/<page>.sql -t 15`, then the top of `pg_stat_statements`.
- Starting Docker Desktop restarts the user's other containers (they had a data warehouse set). Leave them alone.
- In the exam test, starting all 50 before anyone checks in made early starters look cut off (no check-in for over
  a minute). `run.sh` marks everyone as just seen when writing starts; real browsers check in from page load.
- pgbench 18 has no `:{?var}` in `\if`; and the latency it logs includes `\sleep`, so time inside the database.
- `psql` in zsh: a command kept in a variable (`P="psql -h …"`) is not split into words; use the `q` script.
- `explain (format json)` prints over several lines; parse the whole output, not the first line.
- Partial indexes or a `date`-only filter: attendance had a unique index on (student_id, date) but nothing on date, so
  "who is in today" read the whole table. 20261201 adds `(date)` and `(class_id, date)`.

## Expert review
Before calling the work done, answer these as a PostgreSQL DBA with 30+ years of tuning production systems would.
Where an answer needs a decision the school hasn't made, ask.
- **Measure, don't guess.** Which queries cost the most on live (pg_stat_statements), and what does `explain analyze`
  say on realistic row counts, as the kind of user who actually runs them?
- **Same answers.** Does the equivalence check show no difference for every table and every kind of user, including
  anon, a parent of two children and a subject-only teacher?
- **Once per request, not once per row.** Is every row-independent check in a policy wrapped in `( SELECT … )`?
- **Right size, honestly.** With the fixes in, how many pages a second does the database serve at the school's server
  size, and is that enough for the busiest hour (sign-in at 7:30, an exam with every class online)?
- **Indexes for the filters people use** (dates, class, the signed-in user's id), and nothing unused.
- **The way back.** The rewrite changes rules in place; keep the before-dump of `pg_policies` or know which migration
  re-creates them.

## Verify
- `diff` of `equiv.sql` before and after is empty (a fingerprint difference on a table whose rows reference randomly
  generated ids, like inventory_catalogue.section_id, is data, not access: compare with names instead of ids).
- The area PGlite tests pass with the migration loaded last (add it to the end of their `load([...])` list).
- `queries.sh` before/after table, `run-load.sh` results at the live server size.
- The migration runs twice without error (the second run rewrites 0 rules).

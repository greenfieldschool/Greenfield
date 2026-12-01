-- Faster access rules (1 Dec 2026)
--
-- Why: on 30 Nov and 1 Dec 2026 the database ran at 97-98% CPU and sign-in timed out once about 7 people used the
-- site at once. The data is small (about 50 MB); the cost was the access rules (row level security). Most rules call
-- checks such as "is this person staff?", "is this person an admin?" or "who is signed in?" in a way that makes the
-- database run them again for EVERY row it reads, and each run looks the person up again. Counting 600 learners ran
-- the "is staff" check 600 times.
--
-- What this does (who can see or change what does NOT change; it was checked row by row for every table and every
-- kind of user on a full copy of the schema, see .claude/skills/database-performance/loadtest/equiv.sql):
--   1. Checks that do not depend on the row (is_admin(), is_staff(), current_role(), auth.uid() …) are wrapped as
--      "( SELECT … )" so the database works them out once per request instead of once per row. This is
--      Supabase's own advice for row level security.
--   2. The checks that do depend on the row (learners, classes, attendance, welfare, scores, result sheets,
--      assignments, lesson notes, online classes, star videos, exam papers, questions and sessions, and the
--      "my own / my child's" checks for parents and learners) are rewritten to "is this row's class / paper /
--      assessment in MY list", where MY list is worked out once per request by the new rls_* functions below.
--      Same answers, far less work.
--   3. Indexes for attendance by date and by class, and for a teacher's own exam papers.
--
-- Each rule's original is saved first (table rls_policies_before_20261201); the undo file
-- 20261201_faster_access_rules_undo.sql puts them all back.
-- The rules are rewritten from what is in YOUR database (not from a copy in this file), so it is safe even if the
-- live rules differ from docs/schema.sql. Safe to run twice: a rule already rewritten is left alone.
-- The SQL editor may warn about "destructive operations"; nothing is deleted, the rules are only altered.
-- Run AFTER 20261130_exam_resilience.sql, outside school hours (it takes a few seconds; pages wait meanwhile).

-- Changing a rule briefly locks its table. If the database is busy and a lock can't be had within 10 seconds, stop
-- with an error ("lock timeout") instead of making every page wait; nothing is changed then. Just run it again later.
set lock_timeout = '10s';

-- ---------------------------------------------------------------------------------------------------------------
-- 1. "My list" helpers, worked out once per request
-- ---------------------------------------------------------------------------------------------------------------

-- Admins, and staff other than teachers, see every class (the first two parts of staff_can_class()).
create or replace function public.rls_staff_sees_all_classes()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.is_admin(), false)
    or (coalesce(public.is_staff(), false) and public.current_role() is distinct from 'teacher');
$$;

-- Classes this person is the class teacher of (active), whatever their role: the same rows teacher_has_class() reads.
create or replace function public.rls_assigned_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct tca.class_id), '{}')
  from public.teacher_class_assignments tca
  where tca.teacher_id = auth.uid() and tca.active = true;
$$;

-- Classes a teacher may manage under staff_can_class(): their own classes, and only when their role is teacher.
create or replace function public.rls_teacher_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() = 'teacher' then public.rls_assigned_class_ids() else '{}'::uuid[] end;
$$;

-- Classes this person teaches a subject in (active): the second half of teacher_has_class_or_subject().
create or replace function public.rls_subject_class_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct a.class_id), '{}')
  from public.teacher_subject_assignments a
  where a.teacher_id = auth.uid() and a.active = true;
$$;

-- Exam papers a teacher made (the teacher part of can_manage_test()); empty for everyone else.
create or replace function public.rls_own_test_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() = 'teacher'
    then (select coalesce(array_agg(t.id), '{}') from public.exam_tests t where t.created_by = auth.uid())
    else '{}'::uuid[] end;
$$;

-- Assessments a teacher may enter scores for (the teacher part of can_edit_results(), via can_manage_assessment()).
-- Same test as teacher_teaches(class, subject), done for all assessments at once: the teacher has that subject in
-- that class, or is the class teacher and (no subject, or the class has no subject list, or the subject is on it).
create or replace function public.rls_teacher_assessment_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select case when public.current_role() is not distinct from 'teacher'
    then (
      select coalesce(array_agg(a.id), '{}')
      from public.academic_assessments a
      where exists (
          select 1 from public.teacher_subject_assignments t
          where t.teacher_id = auth.uid() and t.active = true and t.class_id = a.class_id and t.subject_id = a.subject_id
        )
        or (
          a.class_id = any ((select public.rls_assigned_class_ids())::uuid[])
          and (
            a.subject_id is null
            or not exists (select 1 from public.class_subjects cs where cs.class_id = a.class_id)
            or exists (select 1 from public.class_subjects cs where cs.class_id = a.class_id and cs.subject_id = a.subject_id)
          )
        )
    )
    else '{}'::uuid[] end;
$$;

-- Exam sessions this person conducts (can_conduct_session()).
create or replace function public.rls_conducted_session_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct sc.session_id), '{}')
  from public.exam_conductor_user_links l
  join public.exam_session_conductors sc on sc.conductor_id = l.conductor_id
  where l.user_id = auth.uid();
$$;

-- Exam sessions a teacher sees (teacher_sees_session()): their own paper, a session for their class, a session for a
-- class they teach the paper's subject in, or one they conduct. (teacher_teaches() for a class teacher is already
-- covered by "their class", so only the subject-teacher part is repeated here.)
create or replace function public.rls_teacher_session_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(s.id), '{}')
  from public.exam_test_sessions s
  join public.exam_tests t on t.id = s.test_id
  where t.created_by = auth.uid()
    or (s.class_id is not null and s.class_id = any ((select public.rls_assigned_class_ids())::uuid[]))
    or (s.class_id is not null and exists (
          select 1 from public.teacher_subject_assignments a
          where a.teacher_id = auth.uid() and a.active = true and a.class_id = s.class_id and a.subject_id = t.subject_id
        ))
    or s.id = any ((select public.rls_conducted_session_ids())::uuid[]);
$$;

-- Exam sessions a learner sees (learner_sees_session()): open sessions for their class whose paper is approved, or
-- whose results are released. Worked out once per request; now() is the same for the whole request either way.
create or replace function public.rls_learner_session_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct s.id), '{}')
  from public.exam_test_sessions s
  join public.student_user_links sul on sul.user_id = auth.uid()
  join public.students st on st.id = sul.student_id
  where s.active = true
    and s.class_id = st.class_id
    and (
      s.results_released_at is not null
      or (
        s.status = 'active'
        and (s.starts_at is null or s.starts_at <= now())
        and (s.ends_at is null or s.ends_at >= now())
        and exists (select 1 from public.exam_tests t where t.id = s.test_id and t.approval_status = 'approved')
      )
    );
$$;

-- Same answer as can_schedule_test(); the rule below only calls it for the teacher's own papers (for anyone else it is
-- false unless they are an admin), so a teacher's list no longer runs it for every session in the school.
create or replace function public.rls_can_schedule_test(p_test uuid, p_class uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(public.can_schedule_test(p_test, p_class), false);
$$;

-- The learner record(s) this account belongs to (the "learner sees their own" rules).
create or replace function public.rls_my_learner_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(sul.student_id), '{}')
  from public.student_user_links sul
  where sul.user_id = auth.uid();
$$;

-- The children of a parent account (the "parent sees their children" rules).
create or replace function public.rls_my_children_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct sg.student_id), '{}')
  from public.guardian_user_links gul
  join public.student_guardians sg on sg.guardian_id = gul.guardian_id
  where gul.user_id = auth.uid();
$$;

-- The guardian record(s) of a parent account (family and fee rules).
create or replace function public.rls_my_guardian_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(gul.guardian_id), '{}')
  from public.guardian_user_links gul
  where gul.user_id = auth.uid();
$$;

-- What a person teaches, as "class:subject" keys, for teacher_teaches(class, subject) worked out once:
--   "c:s" a subject they teach in a class, or a subject on the list of a class they are class teacher of;
--   "c:"  a class they are class teacher of (a check with no subject); "c:*" such a class that has no subject list
--   (then every subject counts, as in teacher_teaches()).
create or replace function public.rls_teacher_subject_keys()
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  with mine as (select unnest(public.rls_assigned_class_ids()) as class_id)
  select coalesce(array_agg(distinct k), '{}') from (
    select a.class_id::text || ':' || a.subject_id::text as k
    from public.teacher_subject_assignments a
    where a.teacher_id = auth.uid() and a.active = true
    union all
    select m.class_id::text || ':' from mine m
    union all
    select m.class_id::text || ':*' from mine m
    where not exists (select 1 from public.class_subjects cs where cs.class_id = m.class_id)
    union all
    select cs.class_id::text || ':' || cs.subject_id::text
    from public.class_subjects cs join mine m on m.class_id = cs.class_id
  ) keys;
$$;

-- Assessments a parent's children or a learner have a score in (portal_can_see_assessment()).
create or replace function public.rls_portal_assessment_ids()
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct s.assessment_id), '{}')
  from public.academic_assessment_scores s
  where s.student_id = any ((select public.rls_my_children_ids())::uuid[])
     or s.student_id = any ((select public.rls_my_learner_ids())::uuid[]);
$$;

-- They only ever describe the person asking, so the same people who could run the checks they replace may run them.
revoke all on function public.rls_staff_sees_all_classes() from public;
revoke all on function public.rls_portal_assessment_ids() from public;
revoke all on function public.rls_teacher_subject_keys() from public;
revoke all on function public.rls_my_guardian_ids() from public;
revoke all on function public.rls_my_children_ids() from public;
revoke all on function public.rls_my_learner_ids() from public;
revoke all on function public.rls_assigned_class_ids() from public;
revoke all on function public.rls_teacher_class_ids() from public;
revoke all on function public.rls_subject_class_ids() from public;
revoke all on function public.rls_own_test_ids() from public;
revoke all on function public.rls_teacher_assessment_ids() from public;
revoke all on function public.rls_conducted_session_ids() from public;
revoke all on function public.rls_teacher_session_ids() from public;
revoke all on function public.rls_learner_session_ids() from public;
revoke all on function public.rls_can_schedule_test(uuid, uuid) from public;
grant execute on function public.rls_staff_sees_all_classes() to anon, authenticated, service_role;
grant execute on function public.rls_portal_assessment_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_subject_keys() to anon, authenticated, service_role;
grant execute on function public.rls_my_guardian_ids() to anon, authenticated, service_role;
grant execute on function public.rls_my_children_ids() to anon, authenticated, service_role;
grant execute on function public.rls_my_learner_ids() to anon, authenticated, service_role;
grant execute on function public.rls_assigned_class_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_class_ids() to anon, authenticated, service_role;
grant execute on function public.rls_subject_class_ids() to anon, authenticated, service_role;
grant execute on function public.rls_own_test_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_assessment_ids() to anon, authenticated, service_role;
grant execute on function public.rls_conducted_session_ids() to anon, authenticated, service_role;
grant execute on function public.rls_teacher_session_ids() to anon, authenticated, service_role;
grant execute on function public.rls_learner_session_ids() to anon, authenticated, service_role;
grant execute on function public.rls_can_schedule_test(uuid, uuid) to anon, authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------------
-- 2. Rewrite the rules
-- ---------------------------------------------------------------------------------------------------------------
-- The way back: each rule as it was before its first rewrite is kept here (only service role / the SQL editor can
-- read it). docs/migrations/20261201_faster_access_rules_undo.sql puts them back.
create table if not exists public.rls_policies_before_20261201 (
  tablename text not null,
  policyname text not null,
  qual text,
  with_check text,
  saved_at timestamptz not null default now(),
  primary key (tablename, policyname)
);
alter table public.rls_policies_before_20261201 enable row level security;
revoke all on table public.rls_policies_before_20261201 from anon, authenticated;

do $rewrite$
declare
  r record;
  v_qual text;
  v_check text;
  v_new_qual text;
  v_new_check text;
  v_changed int := 0;
  v_fn record;
  -- Row checks rewritten to "in my list" (argument = a column, e.g. class_id or s.id). Each replacement gives the same answer
  -- as the function it replaces; see the comments on the rls_* functions above.
  v_row_rules jsonb := jsonb_build_array(
    jsonb_build_array('public.staff_can_class',
      '(( SELECT public.rls_staff_sees_all_classes() AS a) OR COALESCE((\1 = ANY ((( SELECT public.rls_teacher_class_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.teacher_has_class_or_subject',
      '(COALESCE((\1 = ANY ((( SELECT public.rls_assigned_class_ids() AS a))::uuid[])), false) OR COALESCE((\1 = ANY ((( SELECT public.rls_subject_class_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.teacher_has_class',
      'COALESCE((\1 = ANY ((( SELECT public.rls_assigned_class_ids() AS a))::uuid[])), false)'),
    jsonb_build_array('public.can_manage_test',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR COALESCE((\1 = ANY ((( SELECT public.rls_own_test_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.can_manage_assessment',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR COALESCE((\1 = ANY ((( SELECT public.rls_teacher_assessment_ids() AS a))::uuid[])), false))'),
    jsonb_build_array('public.teacher_sees_session',
      'COALESCE((\1 = ANY ((( SELECT public.rls_teacher_session_ids() AS a))::uuid[])), false)'),
    jsonb_build_array('public.can_conduct_session',
      'COALESCE((\1 = ANY ((( SELECT public.rls_conducted_session_ids() AS a))::uuid[])), false)'),
    jsonb_build_array('public.learner_sees_session',
      'COALESCE((\1 = ANY ((( SELECT public.rls_learner_session_ids() AS a))::uuid[])), false)')
  );
  v_rule jsonb;
begin
  -- Read and write the rules with every name written in full (public.…, auth.…), so nothing depends on search_path.
  perform set_config('search_path', '', true);

  for r in
    select pol.polname, c.relname,
           pg_get_expr(pol.polqual, pol.polrelid) as qual,
           pg_get_expr(pol.polwithcheck, pol.polrelid) as with_check
    from pg_catalog.pg_policy pol
    join pg_catalog.pg_class c on c.oid = pol.polrelid
    where c.relnamespace = 'public'::regnamespace
  loop
    v_new_qual := r.qual;
    v_new_check := r.with_check;

    -- 2a. Row checks on the busy tables.
    for v_rule in select * from jsonb_array_elements(v_row_rules) loop
      v_new_qual := regexp_replace(v_new_qual, replace(v_rule->>0, '.', '\.') || '\(([a-z_][a-z0-9_]*(?:\.[a-z_][a-z0-9_]*)?)\)', v_rule->>1, 'g');
      v_new_check := regexp_replace(v_new_check, replace(v_rule->>0, '.', '\.') || '\(([a-z_][a-z0-9_]*(?:\.[a-z_][a-z0-9_]*)?)\)', v_rule->>1, 'g');
    end loop;
    -- can_schedule_test(paper, class): admins, or the teacher's own paper and then the full check.
    v_new_qual := regexp_replace(v_new_qual,
      'public\.can_schedule_test\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR (COALESCE((\1 = ANY ((( SELECT public.rls_own_test_ids() AS a))::uuid[])), false) AND public.rls_can_schedule_test(\1, \2)))', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.can_schedule_test\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR (COALESCE((\1 = ANY ((( SELECT public.rls_own_test_ids() AS a))::uuid[])), false) AND public.rls_can_schedule_test(\1, \2)))', 'g');

    -- 2a2. "Is this my own / my child's / my family's row" lookups, written the usual way, become lists too.
    v_new_qual := regexp_replace(v_new_qual,
      '\(EXISTS \( SELECT 1\s+FROM public\.student_user_links sul\s+WHERE \(\(sul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sul\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_learner_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      '\(EXISTS \( SELECT 1\s+FROM public\.student_user_links sul\s+WHERE \(\(sul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sul\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_learner_ids() AS a))::uuid[])), false)', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      '\(EXISTS \( SELECT 1\s+FROM \(public\.guardian_user_links gul\s+JOIN public\.student_guardians sg ON \(\(sg\.guardian_id = gul\.guardian_id\)\)\)\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sg\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_children_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      '\(EXISTS \( SELECT 1\s+FROM \(public\.guardian_user_links gul\s+JOIN public\.student_guardians sg ON \(\(sg\.guardian_id = gul\.guardian_id\)\)\)\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(sg\.student_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_children_ids() AS a))::uuid[])), false)', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      '\(EXISTS \( SELECT 1\s+FROM public\.guardian_user_links gul\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(gul\.guardian_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_guardian_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      '\(EXISTS \( SELECT 1\s+FROM public\.guardian_user_links gul\s+WHERE \(\(gul\.user_id = (?:auth\.uid\(\)|\( SELECT auth\.uid\(\) AS [a-z_]+\))\) AND \(gul\.guardian_id = ([a-z_][a-z0-9_]*\.[a-z_][a-z0-9_]*)\)\)\)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_my_guardian_ids() AS a))::uuid[])), false)', 'g');

    -- 2a3. Results checks (class, subject): admins / other staff, or a class and subject the teacher teaches.
    v_new_qual := regexp_replace(v_new_qual,
      'public\.can_manage_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(( SELECT public.rls_staff_sees_all_classes() AS a) OR ((( SELECT public."current_role"() AS a) = ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.can_manage_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(( SELECT public.rls_staff_sees_all_classes() AS a) OR ((( SELECT public."current_role"() AS a) = ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      'public\.can_edit_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR ((( SELECT public."current_role"() AS a) IS NOT DISTINCT FROM ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.can_edit_results\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      '(COALESCE(( SELECT public.is_admin() AS a), false) OR ((( SELECT public."current_role"() AS a) IS NOT DISTINCT FROM ''teacher''::public.app_role) AND COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)))', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      'public\.teacher_teaches\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      'COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.teacher_teaches\(([a-z_][a-z0-9_.]*), ([a-z_][a-z0-9_.]*)\)',
      'COALESCE(((((\1)::text || '':'' || COALESCE((\2)::text, '''')) = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[])) OR (((\1)::text || '':*'') = ANY ((( SELECT public.rls_teacher_subject_keys() AS a))::text[]))), false)', 'g');
    v_new_qual := regexp_replace(v_new_qual,
      'public\.portal_can_see_assessment\(([a-z_][a-z0-9_.]*)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_portal_assessment_ids() AS a))::uuid[])), false)', 'g');
    v_new_check := regexp_replace(v_new_check,
      'public\.portal_can_see_assessment\(([a-z_][a-z0-9_.]*)\)',
      'COALESCE((\1 = ANY ((( SELECT public.rls_portal_assessment_ids() AS a))::uuid[])), false)', 'g');

    -- 2b. Checks with no arguments that cannot change during a request: work them out once.
    for v_fn in
      select n.nspname, p.proname,
             pg_catalog.quote_ident(n.nspname) || '.' || pg_catalog.quote_ident(p.proname) || '()' as call
      from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
      where n.nspname in ('public', 'auth')
        and p.pronargs = 0
        and p.prokind = 'f'
        and not p.proretset
        and p.provolatile in ('s', 'i')
        and p.prorettype <> 'trigger'::regtype
    loop
      -- Skip calls already written as "SELECT f()" (also makes this safe to run twice).
      v_new_qual := regexp_replace(v_new_qual,
        '(?<!SELECT )' || regexp_replace(v_fn.call, '([.()"])', '\\\1', 'g'),
        '( SELECT ' || v_fn.call || ' AS a)', 'g');
      v_new_check := regexp_replace(v_new_check,
        '(?<!SELECT )' || regexp_replace(v_fn.call, '([.()"])', '\\\1', 'g'),
        '( SELECT ' || v_fn.call || ' AS a)', 'g');
    end loop;

    if v_new_qual is distinct from r.qual or v_new_check is distinct from r.with_check then
      insert into public.rls_policies_before_20261201 (tablename, policyname, qual, with_check)
      values (r.relname, r.polname, r.qual, r.with_check)
      on conflict (tablename, policyname) do nothing;
      execute format('alter policy %I on public.%I%s%s',
        r.polname, r.relname,
        case when v_new_qual is not null then ' using (' || v_new_qual || ')' else '' end,
        case when v_new_check is not null then ' with check (' || v_new_check || ')' else '' end);
      v_changed := v_changed + 1;
    end if;
  end loop;

  raise notice 'Access rules made faster: % rules rewritten.', v_changed;
  -- Anything left calling the row checks (an argument that is not a plain column) still works, just not faster.
  for r in
    select c.relname, pol.polname
    from pg_catalog.pg_policy pol
    join pg_catalog.pg_class c on c.oid = pol.polrelid
    where c.relnamespace = 'public'::regnamespace
      and coalesce(pg_get_expr(pol.polqual, pol.polrelid), '') || coalesce(pg_get_expr(pol.polwithcheck, pol.polrelid), '')
          ~ 'public\.(staff_can_class|teacher_has_class|teacher_has_class_or_subject|can_manage_test|can_manage_assessment|teacher_sees_session|can_conduct_session|learner_sees_session|can_schedule_test|can_manage_results|can_edit_results|teacher_teaches|portal_can_see_assessment)\('
  loop
    raise notice 'Not rewritten (still correct, not faster): % on %', r.polname, r.relname;
  end loop;
end
$rewrite$;

-- ---------------------------------------------------------------------------------------------------------------
-- 3. Indexes
-- ---------------------------------------------------------------------------------------------------------------
-- "Who is in today" (dashboard) and class registers read attendance by date and by class and date.
create index if not exists student_attendance_date_idx on public.student_attendance(date);
create index if not exists student_attendance_class_date_idx on public.student_attendance(class_id, date);
-- A teacher's own exam papers (rls_own_test_ids, the Tests page).
create index if not exists exam_tests_created_by_idx on public.exam_tests(created_by);

reset lock_timeout;

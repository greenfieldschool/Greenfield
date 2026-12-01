-- A made-up school about Greenfield's size. No real people. Deterministic ids: uid('kind', n).
begin;
set local session_replication_role = replica;
truncate auth.users, profiles, classes, subjects, students, guardians, academic_years, exam_tests, welfare_criteria cascade;
create or replace function pg_temp.uid(k text, n int) returns uuid language sql immutable as $$ select md5(k || ':' || n)::uuid $$;

insert into academic_years(id, name, starts_on, ends_on, is_active) values (pg_temp.uid('year',1), '2026/2027', '2026-09-07', '2027-07-20', true);
insert into academic_terms(id, academic_year_id, name, starts_on, ends_on, is_active) values
  (pg_temp.uid('term',1), pg_temp.uid('year',1), 'First', '2026-09-07', '2026-12-18', true);

-- Staff 1..3 admins, 4..48 teachers, 49..50 front desk, 51 nurse. Parents 1000+, learners 5000+.
insert into auth.users(id, email) select pg_temp.uid('staff', g), 'staff'||g||'@test.local' from generate_series(1,51) g;
insert into profiles(id, role, full_name) select pg_temp.uid('staff', g),
  (case when g <= 3 then 'admin' when g <= 48 then 'teacher' when g <= 50 then 'front_desk' else 'nurse' end)::app_role, 'Staff '||g
  from generate_series(1,51) g;

-- 30 classes: 4 creche, 14 primary, 12 secondary.
insert into classes(id, level, name, active) select pg_temp.uid('class', g),
  (case when g <= 4 then 'creche' when g <= 18 then 'primary' else 'secondary' end)::school_level, 'Class '||g, true
  from generate_series(1,30) g;
insert into subjects(id, name, level, active) select pg_temp.uid('subject', g), 'Subject '||g,
  (case when g <= 16 then 'primary' else 'secondary' end)::school_level, true from generate_series(1,34) g;
insert into class_subjects(class_id, subject_id, is_major)
  select pg_temp.uid('class', c), pg_temp.uid('subject', s), s % 6 = 1
  from generate_series(1,30) c, generate_series(1,12) k,
  lateral (select case when c <= 18 then k else 16 + k end as s) x;
-- Class teacher for each class (teachers 4..33); subject teachers spread over teachers 4..48.
insert into teacher_class_assignments(teacher_id, class_id, active) select pg_temp.uid('staff', c + 3), pg_temp.uid('class', c), true from generate_series(1,30) c;
insert into teacher_subject_assignments(teacher_id, class_id, subject_id, active)
  select pg_temp.uid('staff', 4 + ((c * 7 + k) % 45)), pg_temp.uid('class', c), pg_temp.uid('subject', case when c <= 18 then k else 16 + k end), true
  from generate_series(1,30) c, generate_series(1,12) k;

-- 600 learners, 20 per class, each with a portal account; 450 families.
insert into students(id, first_name, last_name, admission_number, level, class_id, status)
  select pg_temp.uid('student', g), 'Learner', 'No'||g, 'GRE/2026/'||lpad(g::text,3,'0'),
    (case when ((g-1)/20)+1 <= 4 then 'creche' when ((g-1)/20)+1 <= 18 then 'primary' else 'secondary' end)::school_level,
    pg_temp.uid('class', ((g-1)/20)+1), 'active'
  from generate_series(1,600) g;
insert into auth.users(id, email) select pg_temp.uid('learneruser', g), 'l'||g||'@test.local' from generate_series(1,600) g;
insert into profiles(id, role, full_name) select pg_temp.uid('learneruser', g), 'student', 'Learner '||g from generate_series(1,600) g;
insert into student_user_links(user_id, student_id) select pg_temp.uid('learneruser', g), pg_temp.uid('student', g) from generate_series(1,600) g;
insert into guardians(id, full_name) select pg_temp.uid('guardian', g), 'Parent '||g from generate_series(1,450) g;
insert into auth.users(id, email) select pg_temp.uid('parentuser', g), 'p'||g||'@test.local' from generate_series(1,450) g;
insert into profiles(id, role, full_name) select pg_temp.uid('parentuser', g), 'parent', 'Parent '||g from generate_series(1,450) g;
insert into guardian_user_links(user_id, guardian_id) select pg_temp.uid('parentuser', g), pg_temp.uid('guardian', g) from generate_series(1,450) g;
insert into student_guardians(student_id, guardian_id, relationship, is_primary)
  select pg_temp.uid('student', g), pg_temp.uid('guardian', ((g-1) % 450)+1), 'parent', true from generate_series(1,600) g;

-- Attendance: 60 school days this term.
insert into student_attendance(student_id, class_id, academic_year_id, academic_term_id, date, status)
  select pg_temp.uid('student', s), pg_temp.uid('class', ((s-1)/20)+1), pg_temp.uid('year',1), pg_temp.uid('term',1),
    d::date, case when (s + extract(doy from d)::int) % 17 = 0 then 'absent' when (s + extract(doy from d)::int) % 11 = 0 then 'late' else 'present' end
  from generate_series(1,600) s, generate_series('2026-09-07'::date, '2026-12-01'::date, '1 day') d
  where extract(isodow from d) < 6
  on conflict do nothing;
insert into student_uniform_checks(student_id, academic_year_id, academic_term_id, date, ok)
  select pg_temp.uid('student', s), pg_temp.uid('year',1), pg_temp.uid('term',1), d::date, (s + w) % 9 <> 0
  from generate_series(1,600) s, generate_series(0,11) w, lateral (select '2026-09-07'::date + w * 7 as d) x
  on conflict do nothing;

-- Welfare: 5 criteria per level, weekly ratings for 12 weeks.
insert into welfare_criteria(id, level, name, source, max_points, position, active)
  select pg_temp.uid('crit', l*10+k), lv::school_level, 'Criterion '||k, 'rating', 5, k, true
  from (values (1,'creche'),(2,'primary'),(3,'secondary')) v(l, lv), generate_series(1,5) k;
insert into welfare_ratings(student_id, academic_year_id, academic_term_id, class_id, criterion_id, rating, week_start)
  select pg_temp.uid('student', s), pg_temp.uid('year',1), pg_temp.uid('term',1), pg_temp.uid('class', ((s-1)/20)+1),
    pg_temp.uid('crit', (case when ((s-1)/20)+1 <= 4 then 1 when ((s-1)/20)+1 <= 18 then 2 else 3 end)*10 + k), 1 + (s + k + w) % 5,
    date_trunc('week', '2026-09-07'::date)::date + w * 7
  from generate_series(1,600) s, generate_series(1,5) k, generate_series(0,11) w
  on conflict do nothing;

-- Continuous assessment: 4 per class and subject, every learner scored.
insert into academic_assessments(id, academic_year_id, academic_term_id, class_id, subject_id, assessment_type, title, max_score, on_result_sheet, position)
  select pg_temp.uid('assess', c*1000 + k*10 + a), pg_temp.uid('year',1), pg_temp.uid('term',1), pg_temp.uid('class', c),
    pg_temp.uid('subject', case when c <= 18 then k else 16 + k end), case when a < 4 then 'ca' else 'exam' end, 'Test '||a, case when a < 4 then 10 else 60 end, true, a
  from generate_series(1,30) c, generate_series(1,12) k, generate_series(1,4) a;
insert into academic_assessment_scores(assessment_id, student_id, score)
  select pg_temp.uid('assess', c*1000 + k*10 + a), pg_temp.uid('student', (c-1)*20 + i), (i + k + a) % 10
  from generate_series(1,30) c, generate_series(1,12) k, generate_series(1,4) a, generate_series(1,20) i
  on conflict do nothing;

-- CBT: 360 papers this term and 120 older ones, 30 questions each; one session per paper; 15 sessions sat by the class.
insert into exam_tests(id, subject_id, name, duration_minutes, active, created_by, academic_term_id, approval_status)
  select pg_temp.uid('test', t), pg_temp.uid('subject', case when ((t-1)%30)+1 <= 18 then ((t-1)%12)+1 else 17 + ((t-1)%12) end), 'Paper '||t, 40, true,
    pg_temp.uid('staff', 4 + (t % 45)), case when t <= 360 then pg_temp.uid('term',1) end, case when t % 3 = 0 then 'submitted' else 'approved' end
  from generate_series(1,480) t;
insert into exam_questions(id, test_id, question_type, prompt, options, marks, active)
  select pg_temp.uid('q', t*100+n), pg_temp.uid('test', t), case when n <= 25 then 'mcq' else 'theory' end, 'Question '||n||' of paper '||t,
    case when n <= 25 then '["A","B","C","D"]'::jsonb end, 1, true
  from generate_series(1,480) t, generate_series(1,30) n;
insert into exam_question_solutions(question_id, correct_answer)
  select pg_temp.uid('q', t*100+n), '{"value":"A"}'::jsonb from generate_series(1,480) t, generate_series(1,25) n;
insert into exam_test_sessions(id, test_id, class_id, academic_year_id, academic_term_id, starts_at, ends_at, status, active, created_by)
  select pg_temp.uid('session', t), pg_temp.uid('test', t), pg_temp.uid('class', ((t-1)%30)+1), pg_temp.uid('year',1), pg_temp.uid('term',1),
    now() - interval '2 hours', now() + interval '6 hours', 'active', true, pg_temp.uid('staff', 1)
  from generate_series(1,480) t;
insert into exam_attempts(id, session_id, student_id, status, started_at, submitted_at, secret_code_verified, clock_started_at, last_seen_at, used_seconds)
  select pg_temp.uid('attempt', t*100+i), pg_temp.uid('session', t), pg_temp.uid('student', (((t-1)%30))*20 + i),
    case when t <= 10 then 'submitted' else 'in_progress' end, now() - interval '30 minutes', case when t <= 10 then now() - interval '5 minutes' end, true,
    now() - interval '30 minutes', now(), 0
  from generate_series(1,15) t, generate_series(1,20) i;
insert into exam_attempt_answers(attempt_id, question_id, answer, client_rev, saved_at)
  select pg_temp.uid('attempt', t*100+i), pg_temp.uid('q', t*100+n), '{"value":"A"}'::jsonb, 1, now()
  from generate_series(1,15) t, generate_series(1,20) i, generate_series(1,25) n;

commit;
analyze;

-- A teacher opens their class register, a result sheet and one of their exam papers (teachers 4-33 have a class).
\set n random(4, 33)
\set c :n - 3
\set k random(1, 12)
\set t random(1, 480)
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('staff:' || :n)::text::uuid || '","role":"authenticated"}', true);
SELECT role FROM profiles WHERE id = md5('staff:' || :n)::uuid;
SELECT id, first_name, last_name, admission_number FROM students WHERE class_id = md5('class:' || :c)::uuid AND status IN ('active','enrolled') ORDER BY last_name;
SELECT student_id, date, status FROM student_attendance WHERE class_id = md5('class:' || :c)::uuid AND date >= '2026-11-02' AND date <= '2026-11-30';
SELECT student_id, criterion_id, rating, week_start FROM welfare_ratings WHERE class_id = md5('class:' || :c)::uuid AND academic_term_id = md5('term:1')::uuid;
SELECT id, title, max_score FROM academic_assessments WHERE class_id = md5('class:' || :c)::uuid;
SELECT assessment_id, student_id, score FROM academic_assessment_scores WHERE assessment_id = ANY (ARRAY(SELECT md5('assess:' || (:c * 1000 + :k * 10 + a))::uuid FROM generate_series(1,4) a));
SELECT t.*, (SELECT row_to_json(s) FROM (SELECT id, name FROM subjects WHERE id = t.subject_id) s) FROM exam_tests t ORDER BY created_at DESC LIMIT 15;
SELECT * FROM exam_questions WHERE test_id = md5('test:' || :t)::uuid ORDER BY created_at DESC;
SELECT id FROM exam_test_sessions WHERE test_id = md5('test:' || :t)::uuid;
COMMIT;

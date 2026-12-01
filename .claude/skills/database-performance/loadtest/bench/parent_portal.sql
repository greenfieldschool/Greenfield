-- A parent opens the portal home and their child's attendance, welfare and scores.
\set n random(1, 450)
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('parentuser:' || :n)::text::uuid || '","role":"authenticated"}', true);
SELECT role FROM profiles WHERE id = md5('parentuser:' || :n)::uuid;
SELECT guardian_id FROM guardian_user_links WHERE user_id = md5('parentuser:' || :n)::uuid;
SELECT s.id, s.first_name, s.last_name, s.class_id FROM students s;
SELECT status FROM student_attendance WHERE student_id = md5('student:' || :n)::uuid AND date >= '2026-09-01';
SELECT criterion_id, rating, week_start FROM welfare_ratings WHERE student_id = md5('student:' || :n)::uuid;
SELECT assessment_id, score FROM academic_assessment_scores WHERE student_id = md5('student:' || :n)::uuid;
SELECT id, name, level FROM classes WHERE active;
COMMIT;

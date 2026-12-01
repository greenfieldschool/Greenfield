-- A staff member signs in and lands on the dashboard (admins 1-3, teachers 4-48, front desk 49-50, nurse 51).
\set n random(1, 51)
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('staff:' || :n)::text::uuid || '","role":"authenticated"}', true);
SELECT role FROM profiles WHERE id = md5('staff:' || :n)::uuid;
SELECT role, full_name FROM profiles WHERE id = md5('staff:' || :n)::uuid;
SELECT count(*) FROM students WHERE status IN ('active','enrolled');
SELECT count(*) FROM classes WHERE active;
SELECT count(*) FROM admissions_applications WHERE status = 'submitted';
SELECT s.id, s.starts_at, s.ends_at, (SELECT row_to_json(t) FROM (SELECT name FROM exam_tests WHERE id = s.test_id) t), (SELECT row_to_json(c) FROM (SELECT level, name FROM classes WHERE id = s.class_id) c) FROM exam_test_sessions s WHERE active AND status = 'active' ORDER BY ends_at LIMIT 200;
SELECT status FROM student_attendance WHERE date = '2026-11-30' LIMIT 5000;
COMMIT;

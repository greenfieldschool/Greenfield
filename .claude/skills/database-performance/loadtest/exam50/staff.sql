-- Staff using the site while the exam runs: 10 people, each opening a page about every 20 seconds.
\set k random(1, 10)
\sleep 20 s
\if :k <= 3
\set n random(1, 51)
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('staff:' || :n)::text::uuid || '","role":"authenticated"}', true);
SELECT role, full_name FROM profiles WHERE id = md5('staff:' || :n)::uuid;
SELECT count(*) FROM students WHERE status IN ('active','enrolled');
SELECT count(*) FROM classes WHERE active;
SELECT s.id, (SELECT name FROM exam_tests t WHERE t.id = s.test_id), (SELECT name FROM classes c WHERE c.id = s.class_id) FROM exam_test_sessions s WHERE active AND status = 'active' ORDER BY ends_at LIMIT 200;
SELECT status FROM student_attendance WHERE date = '2026-11-30' LIMIT 5000;
RESET ROLE;
INSERT INTO bench_times(kind, secs) VALUES ('staff', extract(epoch from clock_timestamp() - transaction_timestamp()));
COMMIT;
\else
\set n random(4, 33)
\set c :n - 3
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('staff:' || :n)::text::uuid || '","role":"authenticated"}', true);
SELECT id, first_name, last_name FROM students WHERE class_id = md5('class:' || :c)::uuid ORDER BY last_name;
SELECT student_id, date, status FROM student_attendance WHERE class_id = md5('class:' || :c)::uuid AND date >= '2026-11-02';
SELECT student_id, criterion_id, rating FROM welfare_ratings WHERE class_id = md5('class:' || :c)::uuid;
SELECT t.id, t.name FROM exam_tests t ORDER BY created_at DESC LIMIT 15;
RESET ROLE;
INSERT INTO bench_times(kind, secs) VALUES ('staff', extract(epoch from clock_timestamp() - transaction_timestamp()));
COMMIT;
\endif

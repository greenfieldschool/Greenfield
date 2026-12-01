-- A learner opens (or reloads) the exam page.
\set t random(11, 15)
\set i random(1, 20)
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('learneruser:' || ((:t - 1) * 20 + :i))::text::uuid || '","role":"authenticated"}', true);
SELECT role FROM profiles WHERE id = md5('learneruser:' || ((:t - 1) * 20 + :i))::uuid;
SELECT id, test_id, class_id, starts_at, ends_at, status, requires_secret_code, results_released_at FROM exam_test_sessions WHERE id = md5('session:' || :t)::uuid;
SELECT lock_away_seconds, lock_on_cutoff FROM exam_test_sessions WHERE id = md5('session:' || :t)::uuid;
SELECT id, locked_at, status, lock_count, secret_code_verified, submitted_at FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid;
SELECT * FROM exam_questions WHERE test_id = md5('test:' || :t)::uuid AND active ORDER BY created_at LIMIT 500;
SELECT * FROM exam_checkin(md5('attempt:' || (:t * 100 + :i))::uuid, 'load', null);
SELECT * FROM exam_attempt_answers WHERE attempt_id = md5('attempt:' || (:t * 100 + :i))::uuid;
COMMIT;

-- A learner signs in, opens the exam, presses Start, and the exam page loads (sign-in check, page, start, reload).
\set g :client_id / 20
\set t 13 + :g + (:g / 2)
\set i (:client_id % 20) + 1
\set u (:t - 1) * 20 + :i
BEGIN;
SELECT id FROM auth.users WHERE id = md5('learneruser:' || :u)::uuid;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('learneruser:' || :u)::text::uuid || '","role":"authenticated"}', true);
SELECT role FROM profiles WHERE id = md5('learneruser:' || :u)::uuid;
SELECT id, test_id, class_id, starts_at, ends_at, status, requires_secret_code, results_released_at FROM exam_test_sessions WHERE id = md5('session:' || :t)::uuid;
SELECT id, locked_at, status FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid;
SELECT start_exam_attempt(md5('session:' || :t)::uuid, null);
SELECT role FROM profiles WHERE id = md5('learneruser:' || :u)::uuid;
SELECT id, test_id, class_id, starts_at, ends_at, status, requires_secret_code, results_released_at FROM exam_test_sessions WHERE id = md5('session:' || :t)::uuid;
SELECT lock_away_seconds, lock_on_cutoff FROM exam_test_sessions WHERE id = md5('session:' || :t)::uuid;
SELECT id, locked_at, status, lock_count, secret_code_verified, submitted_at FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid;
SELECT * FROM exam_questions WHERE test_id = md5('test:' || :t)::uuid AND active ORDER BY created_at LIMIT 500;
SELECT * FROM exam_checkin((SELECT id FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid), 'load', null);
SELECT * FROM exam_attempt_answers WHERE attempt_id = (SELECT id FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid);
COMMIT;

-- The learner presses Submit: the last answers are sent and the exam is handed in (and marked).
\set g :client_id / 20
\set t 13 + :g + (:g / 2)
\set i (:client_id % 20) + 1
\set u (:t - 1) * 20 + :i
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('learneruser:' || :u)::text::uuid || '","role":"authenticated"}', true);
SELECT exam_save_answers((SELECT id FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid), jsonb_build_array(jsonb_build_object('question_id', md5('q:' || (:t * 100 + 1))::uuid, 'answer', jsonb_build_object('value', 'A'), 'rev', (extract(epoch from clock_timestamp()) * 1000)::bigint)));
SELECT submit_exam_attempt((SELECT id FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid));
COMMIT;

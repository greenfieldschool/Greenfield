-- A learner writing an exam: saves an answer and checks in (sessions 11-15, 20 learners each).
\set t random(11, 15)
\set i random(1, 20)
\set q random(1, 25)
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('learneruser:' || ((:t - 1) * 20 + :i))::text::uuid || '","role":"authenticated"}', true);
SELECT exam_save_answers(md5('attempt:' || (:t * 100 + :i))::uuid, jsonb_build_array(jsonb_build_object('question_id', md5('q:' || (:t * 100 + :q))::uuid, 'answer', jsonb_build_object('value', 'B'), 'rev', (extract(epoch from clock_timestamp()) * 1000)::bigint)));
SELECT * FROM exam_checkin(md5('attempt:' || (:t * 100 + :i))::uuid, 'heartbeat', null);
COMMIT;

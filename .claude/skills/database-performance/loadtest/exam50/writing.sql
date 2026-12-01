-- Every 5-25 seconds (15 on average): the page checks in; about 4 times in 10 it has also saved an answer (60 answers in ~40 minutes).
\set g :client_id / 20
\set t 13 + :g + (:g / 2)
\set i (:client_id % 20) + 1
\set u (:t - 1) * 20 + :i
\set q random(1, 25)
\set s random(1, 10)
\set w random(5000, 25000)
\sleep :w ms
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"' || md5('learneruser:' || :u)::text::uuid || '","role":"authenticated"}', true);
\if :s <= 4
SELECT exam_save_answers((SELECT id FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid), jsonb_build_array(jsonb_build_object('question_id', md5('q:' || (:t * 100 + :q))::uuid, 'answer', jsonb_build_object('value', 'B'), 'rev', (extract(epoch from clock_timestamp()) * 1000)::bigint)));
\endif
SELECT * FROM exam_checkin((SELECT id FROM exam_attempts WHERE session_id = md5('session:' || :t)::uuid), 'heartbeat', null);
RESET ROLE;
INSERT INTO bench_times(kind, secs) VALUES ('writing', extract(epoch from clock_timestamp() - transaction_timestamp()));
COMMIT;

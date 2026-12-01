-- 50 learners (classes 13, 14 and 16) about to sit approved papers; the school's usual lock rules (10 s away,
-- cut-offs lock); a 60-minute paper; no attempts yet.
begin;
set local session_replication_role = replica;
delete from exam_attempt_answers where attempt_id in (select id from exam_attempts where session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid]));
delete from exam_malpractice_events where attempt_id in (select id from exam_attempts where session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid]));
delete from exam_attempts where session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid]);
update exam_tests set duration_minutes = 60, approval_status = 'approved', active = true
  where id = any (array[md5('test:13')::uuid, md5('test:14')::uuid, md5('test:16')::uuid]);
update exam_test_sessions set status = 'active', active = true, requires_secret_code = false, results_released_at = null,
  starts_at = now() - interval '5 minutes', ends_at = now() + interval '3 hours', lock_away_seconds = 10, lock_on_cutoff = true
  where id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid]);
create table if not exists public.bench_times(kind text, secs numeric, at timestamptz default clock_timestamp());
truncate public.bench_times;
commit;

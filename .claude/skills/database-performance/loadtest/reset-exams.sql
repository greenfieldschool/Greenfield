-- Before each run: sessions 11-15 are open with no lock and plenty of time; their learners are writing.
set session_replication_role = replica;
update exam_tests set duration_minutes = 600 where id = any (array(select md5('test:' || t)::uuid from generate_series(11,15) t));
update exam_test_sessions set lock_on_cutoff = false, lock_away_seconds = null, starts_at = now() - interval '1 hour', ends_at = now() + interval '8 hours'
  where id = any (array(select md5('session:' || t)::uuid from generate_series(11,15) t));
update exam_attempts set status = 'in_progress', submitted_at = null, locked_at = null, locked_reason = null, away_since = null,
  clock_started_at = now(), used_seconds = 0, last_seen_at = now()
  where session_id = any (array(select md5('session:' || t)::uuid from generate_series(11,15) t));
set session_replication_role = origin;

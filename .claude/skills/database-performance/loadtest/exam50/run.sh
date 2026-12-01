#!/bin/bash
# ./run.sh <container> <port> <cpus> <memory> <label> [staff]   — 50 learners sit an exam: start, 3 minutes writing, hand in.
c="$1"; port="$2"; cpus="$3"; mem="$4"; label="$5"; staff="$6"
d="$(cd "$(dirname "$0")" && pwd)"; L="$d/logs-$c-$cpus-${staff:-alone}"; rm -rf "$L"; mkdir -p "$L"
q() { PGPORT=$port "$d/../q" "$@"; }
pb() { PGPASSWORD=pg pgbench -h localhost -p "$port" -U postgres -n "$@" postgres; }
docker update --cpus "$cpus" --memory "$mem" --memory-swap "$mem" "$c" >/dev/null
q -v ON_ERROR_STOP=1 -f "$d/reset.sql" >/dev/null
echo "== $label${staff:+, with 10 staff using the site}"
# 1. Start: 50 learners open the exam over about a minute.
pb -c 50 -j 8 -t 1 -R 0.83 -f "$d/start.sql" -l --log-prefix="$L/start" > "$L/start.out" 2>&1
python3 "$d/stats.py" "1. open the exam (sign in, start, load)" 0 0 "$L"/start.*[0-9]
# In a real browser the check-ins start as soon as the page opens; here the writing step starts once all 50 have
# opened it, so mark everyone as just seen (otherwise early starters look cut off).
q -Atc "update exam_attempts set last_seen_at = now() where locked_at is null and submitted_at is null and session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid])" >/dev/null
# 2. Writing for 3 minutes (check-in every 15 s, answers saved), optionally with staff browsing.
[ -n "$staff" ] && { pb -c 10 -j 2 -T 180 -f "$d/staff.sql" -l --log-prefix="$L/staff" > "$L/staff.out" 2>&1 & }
pb -c 50 -j 8 -T 180 -f "$d/writing.sql" -l --log-prefix="$L/writing" > "$L/writing.out" 2>&1
wait
q -Atc "select rpad(case kind when 'writing' then '2. check in / save an answer' else '   staff pages meanwhile' end, 38) || lpad(count(*)::text, 5) || ' done   typical ' || lpad(round((percentile_cont(0.5) within group (order by secs))::numeric, 2)::text, 6) || ' s   95% within ' || lpad(round((percentile_cont(0.95) within group (order by secs))::numeric, 2)::text, 6) || ' s   worst ' || lpad(round(max(secs), 2)::text, 6) || ' s' from bench_times group by kind order by kind desc"
q -Atc "select '   learners started: ' || count(*) || ', locked by a cut-off: ' || count(*) filter (where lock_count > 0) from exam_attempts where session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid])"
# Supervisor unlocks anyone locked, so everyone can hand in.
q -Atc "update exam_attempts set locked_at = null, last_seen_at = now() where locked_at is not null and session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid])" >/dev/null
# 3. Hand in over about 2 minutes.
pb -c 50 -j 8 -t 1 -R 0.42 -f "$d/submit.sql" -l --log-prefix="$L/submit" > "$L/submit.out" 2>&1
python3 "$d/stats.py" "3. hand in" 0 0 "$L"/submit.*[0-9]
q -Atc "select '   handed in and marked: ' || count(*) filter (where submitted_at is not null) || ' of ' || count(*) from exam_attempts where session_id = any (array[md5('session:13')::uuid, md5('session:14')::uuid, md5('session:16')::uuid])"
grep -hE "failed transactions|ERROR" "$L"/*.out | sort | uniq -c | grep -v " 0 (0.000%)" | head -5
docker update --cpus 4 --memory 4g --memory-swap 4g "$c" >/dev/null

#!/bin/bash
# ./run-load.sh <container> <port> <cpus> <memory> <label>
# Limits the test database to a server size (e.g. 0.1 CPU and 512m for Nano once its burst allowance is spent), then
# runs two mixes for 60 s each with 5 and 20 people clicking at once:
#   school day: staff dashboards, teachers' registers/result sheets/papers, parents' portal pages
#   exam: learners saving answers and checking in, some reloading the exam page
# Prints pages per second (throughput) and the average wait per page.
set -e
c="$1"; port="$2"; cpus="$3"; mem="$4"; label="$5"
dir="$(cd "$(dirname "$0")" && pwd)"
docker update --cpus "$cpus" --memory "$mem" --memory-swap "$mem" "$c" >/dev/null
PGPORT=$port "$dir/q" -f "$dir/reset-exams.sql" >/dev/null
run() { # mix clients files...
  local mix="$1" clients="$2"; shift 2
  out=$(PGPASSWORD=pg pgbench -h localhost -p "$port" -U postgres -n -c "$clients" -j "$(( clients < 8 ? clients : 8 ))" -T 60 "$@" postgres 2>&1)
  tps=$(echo "$out" | sed -nE 's/^tps = ([0-9.]+).*/\1/p' | head -1)
  lat=$(echo "$out" | sed -nE 's/^latency average = ([0-9.]+) ms/\1/p')
  fail=$(echo "$out" | sed -nE 's/^number of failed transactions: ([0-9]+).*/\1/p')
  printf "%-22s %-10s %3s at once  %7.1f pages/s  %8.0f ms per page  failed=%s\n" "$label" "$mix" "$clients" "${tps:-0}" "${lat:-0}" "${fail:-?}"
  echo "$out" | grep -iE "error|fatal" | sort | uniq -c | head -3
}
B="$dir/bench"
for n in 5 20; do
  run "school-day" $n -f "$B/staff_dashboard.sql@3" -f "$B/teacher_pages.sql@3" -f "$B/parent_portal.sql@4"
  PGPORT=$port "$dir/q" -f "$dir/reset-exams.sql" >/dev/null
  run "exam" $n -f "$B/exam_writing.sql@9" -f "$B/exam_page.sql@1"
done
docker update --cpus 4 --memory 4g --memory-swap 4g "$c" >/dev/null

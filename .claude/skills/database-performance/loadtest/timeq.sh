#!/bin/bash
# ./timeq.sh <who> <label> "<sql>"  — planning + execution time of one query as that user (best of 3), and rows returned
best=""; rows=""
for i in 1 2 3; do
  out=$(./as "$1" "explain (analyze, format json) $3" 2>&1)
  r=$(printf '%s' "$out" | python3 -c "
import sys,json
t=sys.stdin.read(); i=t.find('[')
try:
  d=json.loads(t[i:t.rfind(']')+1])[0]; print(round(d['Execution Time']+d['Planning Time'],1), d['Plan'].get('Actual Rows'))
except Exception: print('ERR', t.strip().splitlines()[-1][:80] if t.strip() else '')
")
  set -- "$1" "$2" "$3"; ms=${r%% *}; rows=${r#* }
  if [ "$ms" = "ERR" ]; then best="ERR $rows"; break; fi
  if [ -z "$best" ] || python3 -c "import sys; sys.exit(0 if $ms < $best else 1)"; then best=$ms; fi
done
printf "%-15s %-32s %9s ms  rows=%s\n" "$1" "$2" "$best" "$rows"

# python3 stats.py <label> <minus_seconds> <skip_first> <log files...>  -> count, median, 95th percentile, worst (seconds)
import sys
label, minus, skip = sys.argv[1], float(sys.argv[2]), sys.argv[3] == "1"
vals = []
for f in sys.argv[4:]:
    for line in open(f):
        p = line.split()
        if len(p) < 6: continue
        if skip and p[1] == "0": continue
        t = int(p[2]) / 1e6 + (int(p[6]) / 1e6 if len(p) > 6 else 0) - minus
        vals.append(max(t, 0))
vals.sort()
if not vals: print(f"{label:38s} no data"); sys.exit()
q = lambda x: vals[min(len(vals) - 1, int(x * len(vals)))]
print(f"{label:38s} {len(vals):5d} done   typical {q(0.5):6.2f} s   95% within {q(0.95):6.2f} s   worst {vals[-1]:6.2f} s")

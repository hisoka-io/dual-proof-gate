#!/usr/bin/env bash
# Summarises runs/reach-*.tsv written by the invariant suite: how many recorded lines reached each kind of call.
# forge 1.3.2 writes runs + 1 lines per invariant test (column `lines`). Lines that are not ten unsigned integers are
# counted as malformed (run the suite with --threads 1).
set -euo pipefail
cd "$(dirname "$0")/.."
printf 'file\tlines\truns_with_honest_exit\tforged_attempts\truns_false_admit_two_legs\truns_false_admit_one_leg\truns_with_removal\truns_with_exodus_exit\tmax_forged_wei_per_window_two_legs\truns_with_exodus_respend_try\truns_with_exodus_forged_note_try\truns_with_outsider_cancel_try\tmalformed_lines\n'
for f in runs/reach-*.tsv; do
  python3 -I - "$f" <<'PY'
import sys
f = sys.argv[1]
n = h = a = t = o = r = e = s = g = c = bad = 0
m = 0
for ln in open(f):
    x = ln.rstrip("\n").split("\t")
    if len(x) != 10 or not all(v.isdigit() for v in x):
        bad += 1
        continue
    v = [int(y) for y in x]
    n += 1; h += v[0] > 0; a += v[1]; t += v[2] > 0; o += v[3] > 0; r += v[4] > 0; e += v[5] > 0; m = max(m, v[6])
    s += v[7] > 0; g += v[8] > 0; c += v[9] > 0
print(f"{f}\t{n}\t{h}\t{a}\t{t}\t{o}\t{r}\t{e}\t{m}\t{s}\t{g}\t{c}\t{bad}")
PY
done

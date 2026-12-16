#!/usr/bin/env bash
# Offline reproduction of every committed number: fixture checks, the full forge suite (unit, invariant, liveness
# matrix, real legs), the invariant reach summary, the planted-bug harness, the offline check of the saved
# Sepolia, Hoodi and mainnet simulations against a fresh export of the transactions, the RESULTS.md gas table against
# those runs, and the planted changes to the saved Hoodi run. Compares the regenerated tables with results/. Exit 0
# only when everything matches.
set -euo pipefail
cd "$(dirname "$0")/.."
export SKIP_DOTENV=1
mkdir -p runs/logs
bash scripts/fetch-forge-std.sh
bash scripts/unpack-fixtures.sh
rm -f runs/reach-*.tsv runs/forge-real-legs/*.tsv runs/liveness-matrix.tsv
forge test --threads 1 2>&1 | tee runs/logs/forge-test.log | grep -E 'Suite result|test suites'
bash scripts/reach.sh | tee runs/invariant-reach.tsv
cat runs/forge-real-legs/legs.tsv runs/forge-real-legs/uh-whir.tsv runs/forge-real-legs/uh-g16.tsv \
  runs/forge-real-legs/uh-whir-g16.tsv > runs/forge-real-legs.tsv
fail=0
for f in liveness-matrix.tsv forge-real-legs.tsv; do
  if cmp -s "runs/$f" "results/$f"; then echo "match: results/$f"; else echo "DIFFERS: results/$f"; diff "runs/$f" "results/$f" || true; fail=1; fi
done
echo "invariant reach (varies by a few runs per column between runs; recorded run in results/invariant-reach.tsv):"
diff runs/invariant-reach.tsv results/invariant-reach.tsv || true
if ! python3 -I scripts/plants.py | tee runs/logs/plants.log; then fail=1; fi
rm -f runs/sim/calls.txt
forge script script/ExportSim.s.sol > runs/logs/export-sim.log 2>&1 || { echo "ExportSim failed (runs/logs/export-sim.log)"; exit 1; }
sha256sum runs/sim/calls.txt
: > runs/logs/sim-check.log
for net in sepolia hoodi mainnet; do
  n=$(ls -d results/sim/*-"$net"/ 2>/dev/null | wc -l)
  if [ "$n" -ne 1 ]; then echo "results/sim: $n saved runs for $net, expected 1" | tee -a runs/logs/sim-check.log; fail=1; fi
done
for d in results/sim/*/; do
  if ! python3 -I scripts/simulate.py --check "$d" | tee -a runs/logs/sim-check.log; then fail=1; fi
done
if ! python3 -I scripts/check-sim-table.py | tee -a runs/logs/sim-check.log; then fail=1; fi
if ! python3 -I scripts/sim-plants.py | tee runs/logs/sim-plants.log; then fail=1; fi
echo "reproduce: $([ $fail -eq 0 ] && echo all checks pass || echo FAILURES above)"
exit $fail

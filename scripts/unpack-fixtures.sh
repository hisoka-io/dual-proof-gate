#!/usr/bin/env bash
# Checks every fixture against fixtures/SHA256SUMS, then unpacks the WHIR export into runs/whir-withdraw/.
set -euo pipefail
cd "$(dirname "$0")/.."
(cd fixtures && sha256sum -c --quiet SHA256SUMS)
mkdir -p runs/whir-withdraw runs/forge-real-legs
for f in accounts calls; do gzip -dc "fixtures/legs/whir-withdraw/$f.txt.gz" > "runs/whir-withdraw/$f.txt"; done
sha256sum runs/whir-withdraw/accounts.txt runs/whir-withdraw/calls.txt

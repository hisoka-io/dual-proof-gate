#!/usr/bin/env bash
# Re-proves the UltraHonk leg: fetches Howl's circuits (hisoka-io/darkpool, packages/circuits only) at b17ae056,
# checks them by tree hash, solves withdraw on fixtures/legs/ultrahonk-withdraw/Prover.toml (the witness the WHIR
# leg proves), proves with bb's `evm` target (keccak transcript, zero knowledge), and checks that the VK hash and the
# 18 public inputs equal the fixtures. Writes runs/uh/proof.hex; then `UH_PROOF=runs/uh/proof.hex forge test
# --match-contract RealLegs` runs every real-leg test on the fresh proof.
# Needs NARGO (nargo 1.0.0) and BB (bb 5.3.0). Usage: NARGO=... BB=... scripts/prove-ultrahonk.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
: "${NARGO:?set NARGO to a nargo 1.0.0 binary}"
: "${BB:?set BB to a bb 5.3.0 binary}"
"$NARGO" --version | grep -q 'nargo version = 1.0.0$' || { echo "need nargo 1.0.0" >&2; exit 1; }
[ "$("$BB" --version)" = "5.3.0" ] || { echo "need bb 5.3.0" >&2; exit 1; }
EXT=$ROOT/_ext; D=$EXT/howl; OUT=$ROOT/runs/uh
REV=b17ae056530b723506a46d52517793712488f491
TREE=cc82c932af526a212169cb77bd416bcbdb8ef80adda343385c774ff6d3abf39e
mkdir -p "$EXT" "$OUT"
if [ ! -d "$D/.git" ]; then
  git init -q "$D"
  git -C "$D" remote add origin https://github.com/hisoka-io/darkpool.git
  git -C "$D" config core.sparseCheckout true
  echo "/packages/circuits/" > "$D/.git/info/sparse-checkout"
fi
if [ "$(git -C "$D" rev-parse -q --verify HEAD 2>/dev/null || true)" != "$REV" ]; then
  git -C "$D" fetch -q --depth 1 --filter=blob:none origin "$REV"
  git -C "$D" checkout -q --detach "$REV"
fi
git -C "$D" reset -q --hard "$REV"
git -C "$D" clean -q -fdx
got=$(cd "$D" && git ls-files -z packages/circuits | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1)
[ "$got" = "$TREE" ] || { echo "circuit tree hash $got, want $TREE" >&2; exit 1; }
C=$D/packages/circuits
cp "$ROOT/fixtures/legs/ultrahonk-withdraw/Prover.toml" "$C/standard/withdraw/Prover.toml"
(cd "$C/standard/withdraw" && "$NARGO" execute withdraw)
"$BB" prove -b "$C/target/withdraw.json" -w "$C/target/withdraw.gz" -t evm --write_vk --verify -o "$OUT"
python3 -I - "$OUT" "$ROOT/fixtures/legs/ultrahonk-withdraw" <<'PY'
import sys
out, fx = sys.argv[1], sys.argv[2]
vk = "0x" + open(f"{out}/vk_hash", "rb").read().hex()
want_vk = open(f"{fx}/vk_hash.txt").read().strip()
pi = open(f"{out}/public_inputs", "rb").read()
words = ["0x" + pi[i:i + 32].hex() for i in range(0, len(pi), 32)]
want = open(f"{fx}/public_inputs.txt").read().split()
assert vk == want_vk, f"vk hash {vk} != {want_vk}"
assert words == want, "public inputs differ from the fixture"
open(f"{out}/proof.hex", "w").write("0x" + open(f"{out}/proof", "rb").read().hex() + "\n")
print(f"vk hash {vk} and 18 public inputs match the fixtures; proof {len(open(f'{out}/proof','rb').read())} B -> {out}/proof.hex")
PY

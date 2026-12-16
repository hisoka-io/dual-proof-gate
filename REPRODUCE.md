# Reproduce

Requirements: Foundry 1.3.2 (forge; solc 0.8.30 is fetched by forge), Python 3.10 or newer (standard library only),
`git`, `gzip`, `sha256sum`. Network: GitHub for forge-std; a public keyless RPC only for the live simulation (step 4);
GitHub again for re-proving the UltraHonk leg (step 5), which also needs nargo 1.0.0 and bb 5.3.0.

## 1. Fetch and check

```sh
bash scripts/fetch-forge-std.sh      # forge-std v1.9.7 at 77041d2c into lib/ (ignored)
bash scripts/unpack-fixtures.sh      # sha256 of every file under fixtures/legs/, then the WHIR export into runs/
```

## 2. Tests

```sh
forge test                            # 53 tests
forge test --match-contract GateUnit                 # 29 unit tests
forge test --match-path 'test/invariant/*'           # 4 configurations x 4 invariants, 256 runs x 64 calls, seed 0x2a
forge test --match-contract LivenessMatrix           # the 24-cell matrix and two 512-run fuzz tests
forge test --match-contract RealLegs                 # UltraHonk, WHIR and Groth16 legs on Howl's withdraw
```

Outputs: `runs/liveness-matrix.tsv`, `runs/forge-real-legs/*.tsv`, `runs/reach-*.tsv` (one line per invariant run; run
with `--threads 1` to keep lines whole, then `bash scripts/reach.sh`).

Lines per invariant test (forge 1.3.2 writes runs + 1 lines; prints 257, then 11):

```sh
rm -f runs/reach-*.tsv
forge test --threads 1 --match-contract StrictForgedLeg0 --match-test invariant_accounting
wc -l runs/reach-*.tsv                                 # 257 runs/reach-strict-forged0.tsv
rm -f runs/reach-*.tsv
FOUNDRY_INVARIANT_RUNS=10 forge test --threads 1 --match-contract StrictForgedLeg0 --match-test invariant_accounting
wc -l runs/reach-*.tsv                                 # 11 runs/reach-strict-forged0.tsv
```

## 3. Everything offline at once

```sh
bash scripts/reproduce.sh
```

Runs steps 1 and 2 single-threaded, compares `runs/liveness-matrix.tsv` and the forge gas table with `results/` byte for
byte, prints the invariant reach next to the recorded run (its columns move by a few runs between reruns), runs the 25
planted bugs (`scripts/plants.py`: each edit applied, its tests must go red, the file restored and its sha256 checked,
then the full suite green), exports the 16 simulated transactions again (`forge script script/ExportSim.s.sol`), and
checks every saved simulation offline against its saved response and that export (`--check` fails when the export is
missing), requires one saved run for each of Sepolia, Hoodi and mainnet, checks the RESULTS.md gas table and its DERIVED
values against the three saved runs (`scripts/check-sim-table.py`), and runs 11 planted changes to the saved Hoodi run and the table, each
of which must turn its check red and be restored by sha256. It ends with "reproduce: all checks pass" and exit code 0. On a 16-core machine it took 63 s to 209 s across
the recorded passing runs; the longer runs shared the machine with other jobs.

## 4. The live simulation (read only)

```sh
forge script script/ExportSim.s.sol                                       # writes runs/sim/calls.txt
python3 -I scripts/simulate.py --rpc https://rpc.sepolia.ethpandaops.io --out runs/sim-sepolia
SIM_GAS=16777216 python3 -I scripts/simulate.py --rpc https://eth.drpc.org --out runs/sim-mainnet
python3 -I scripts/simulate.py --rpc https://rpc.hoodi.ethpandaops.io --out runs/sim-hoodi --block <recent block> \
  --probe https://rpc.hoodi.ethpandaops.io --probe https://hoodi.drpc.org --probe https://ethereum-hoodi-rpc.publicnode.com
python3 -I scripts/simulate.py --targets runs/sim-hoodi --rpc https://rpc.hoodi.ethpandaops.io  # reads the create targets
python3 -I scripts/simulate.py --check results/sim/20261215T0402Z-sepolia  # offline: saved response and runs/sim/calls.txt
python3 -I scripts/check-sim-table.py                                      # offline: RESULTS.md table against results/sim/
```

`--block` pins the whole run to one block (the saved Hoodi run used block 4,221,745); each `--probe` reads that block on
another endpoint and saves request and response in `probes.json.gz` (`--block` needs `--probe` on 3 distinct endpoints),
and `--check` then requires that file for a pinned run, probes from at least 3 distinct endpoints, and every probe
returning the pinned block's hash and `blockAccessListHash`. `--targets` reads balance, nonce and code of each address
the run's creates deploy to (computed with `cast compute-address`) at the run's block and saves requests and responses in
`create-targets.json.gz`; `--check` requires that file for Sepolia and Hoodi runs and every read empty.

One `eth_simulateV1` call each; nothing is signed or sent. The request is about 1.6 MB (1,582,611 B as sent for the
saved Sepolia run and for the saved Hoodi run); on 2026-12-15 the Sepolia and mainnet endpoints above accepted it, and
on 2026-12-16 `https://rpc.hoodi.ethpandaops.io` accepted the Hoodi request (publicnode's Sepolia and Hoodi endpoints
answered HTTP 503 to the 1.6 MB replay requests of eth-verifier-costs,
[`REPRODUCE.md`](https://github.com/hisoka-io/eth-verifier-costs/blob/bbcf4ae47ab5f8ac794617bbb913edb48c31648f/REPRODUCE.md)).
Gas of the verifier calls is deterministic for these inputs; a live chain's base fee does not enter `gasUsed`.

## 5. Re-prove the UltraHonk leg (optional)

```sh
NARGO=/path/to/nargo-1.0.0 BB=/path/to/bb-5.3.0 bash scripts/prove-ultrahonk.sh
UH_PROOF=runs/uh/proof.hex forge test --match-contract RealLegs
```

The script fetches `packages/circuits` of hisoka-io/darkpool at `b17ae056` (sparse, into `_ext/`, ignored), checks its
tree hash, solves withdraw on `fixtures/legs/ultrahonk-withdraw/Prover.toml`, proves with `bb prove -t evm`, and checks
the VK hash (`0x07a1752a...0ae5`) and the 18 public inputs against the fixtures. Proofs differ run to run (zero
knowledge); every real-leg test passes on a fresh one.

## Where the leg fixtures come from

| File | Origin | sha256 |
|---|---|---|
| `fixtures/legs/ultrahonk-withdraw/verifier.runtime.hex` | runtime code of Howl's `WithdrawVerifier`, the bb 5.3.0 `--optimized` output for Howl's withdraw at `b17ae056`; its `VK_HASH` equals the withdraw entry of `packages/evm-contracts/contracts/verifiers/vk-hashes.golden.json` at that commit; same bytes as the eth-verifier-costs fixture [`fixtures/howl-ultrahonk/withdraw.runtime.hex`](https://github.com/hisoka-io/eth-verifier-costs/blob/bbcf4ae47ab5f8ac794617bbb913edb48c31648f/fixtures/howl-ultrahonk/withdraw.runtime.hex) at `bbcf4ae` | `7d722673...0971` |
| `fixtures/legs/ultrahonk-withdraw/proof.hex`, `public_inputs.txt`, `vk_hash.txt` | `bb prove -t evm --write_vk` (bb 5.3.0) on Howl's withdraw at `b17ae056` compiled by nargo 1.0.0 | in `fixtures/SHA256SUMS` |
| `fixtures/legs/ultrahonk-withdraw/Prover.toml` | the honest withdraw witness from Howl's own Noir test, as written by howl-whir-evm's [`scripts/prepare-inputs.sh`](https://github.com/hisoka-io/howl-research/blob/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm/scripts/prepare-inputs.sh) at `f4122d2` (the build's own file has this sha256); the WHIR export proves the same witness | `cd2c7038...e5f0` |
| `fixtures/legs/whir-withdraw/{accounts,calls}.txt.gz` | [howl-whir-evm](https://github.com/hisoka-io/howl-research/tree/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm) at `f4122d2` (the folder `howl-whir-evm/` of hisoka-io/howl-research): `bash scripts/build.sh` in a copy of the folder, then `FOUNDRY_PROFILE=sized TX_MARGIN=300000 forge test --match-contract '^WithdrawTest$' --match-test export_sim` in its `sol/`; a rebuild draws a fresh proof, and these files pin the one measured here; unpacked sha256 `080ae805...1524` and `67907367...ae80` | in `fixtures/SHA256SUMS` |
| `fixtures/legs/groth16-withdraw/WithdrawVerifier.sol`, `proof.json` | [noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6) (commit `acee1e7`): [`sol/src/WithdrawVerifier.sol`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/src/WithdrawVerifier.sol), [`sol/fixtures/howl_withdraw/proof.json`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/fixtures/howl_withdraw/proof.json) (unchanged copies) | `48531d9f...e453`, `c12ab359...1b1a` |

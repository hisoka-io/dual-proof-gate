# Results

Tags: **MEASURED** (run here; command and output named), **DERIVED** (arithmetic on measured values, formula shown),
**READ** (from a cited source, with date), **INFERRED** (reasoning). Coverage is given as "N of M". Commands are in
REPRODUCE.md; `scripts/reproduce.sh` regenerates every forge table and compares it with the file in `results/`.

## 1. Gas of a dual-verified Howl withdraw, Glamsterdam and Osaka rules (MEASURED)

Method: one read-only `eth_simulateV1` call per network, validation on, one transaction per simulated block from one
sender, the same 16 transactions (`runs/sim/calls.txt`, written by `forge script script/ExportSim.s.sol`):

- Sepolia, Glamsterdam rules: chain id 11155111, block 12,340,376, 2026-12-15T04:02:27Z,
  `https://rpc.sepolia.ethpandaops.io`, transaction gas limit 60M (state gas may exceed EIP-7825's 2^24 there). Sepolia
  runs Glamsterdam since 2026-10-06 13:53:36 UTC (READ: EIP-7773 at ethereum/EIPs `3af21509`, `eip-7773.md` line 69).
  Two values measured here confirm it on their own: the base cost (the two direct verifier calls, `ultrahonk-alone`
  and `groth16-alone`, are each exactly 6,000 below mainnet: 21,000 to EIP-2780's 15,000) and the EIP-7976 floor
  (next paragraph). The three gate rows
  that run past the floor are 5,200 below mainnet, which EIP-8038 accounts for (DERIVED): it raises
  `COLD_ACCOUNT_ACCESS` from 2,600 to 3,000 (READ: ethereum/EIPs at `3af21509`, `eip-8038.md` line 45), and the gate
  makes two cold calls, one into each leg's verifier, so 6,000 - 2 x 400 = 5,200. A direct verifier call touches no
  other account (the transaction's target is warm from the start). The WHIR rows and the creates differ by other
  amounts: calldata pricing, EIP-8037 state gas, and the floor.
- Hoodi, Glamsterdam rules: chain id 560048, block 4,221,745 (hash `0xd4838c64...e8bf`, timestamp 1797390168),
  2026-12-16T03:03:23Z, `https://rpc.hoodi.ethpandaops.io`, transaction gas limit 60M, the whole run pinned to that
  block. Hoodi runs Glamsterdam since 2026-12-15 19:12:24 UTC, timestamp 1797361944 (READ: EIP-7773 at ethereum/EIPs
  `3af21509`, `eip-7773.md` line 70). The pinned block header carries a `blockAccessListHash`, and three endpoints
  return the same block hash and the same `blockAccessListHash` (`0x08f00e33...ee83`) for it: ethpandaops (the
  simulation's own endpoint) and two others, `https://hoodi.drpc.org` and `https://ethereum-hoodi-rpc.publicnode.com`
  (MEASURED, requests and responses in `probes.json.gz`).
- Mainnet, Osaka rules: chain id 1, block 26,633,178, 2026-12-15T04:02:33Z, `https://eth.drpc.org`, transaction gas
  limit 2^24 (EIP-7825).

State overrides: the WHIR matrix data contracts and Howl's UltraHonk withdraw verifier runtime. Both WHIR verifiers,
the Groth16 verifier and both gates are created by simulated transactions, so each network's code rules apply.
Requests, responses, labels and summaries: `results/sim/20261215T0402Z-sepolia/`,
`results/sim/20261216T0303Z-hoodi/` and `results/sim/20261215T0402Z-mainnet/`. Offline check: `scripts/reproduce.sh`
exports the 16 transactions again (`forge script script/ExportSim.s.sol`, `runs/sim/calls.txt` sha256
`41458a37...6c5b`), then `scripts/simulate.py --check <dir>` rebuilds each summary from its saved response, checks that
the saved request carries those exported transactions (16 of 16 equal per network; the check fails when the export is
missing), that the honest calls succeed and return 1, that each flipped call reverts with the expected `LegRejected`
index (16 of 16 per network, 0 problems). For a run pinned to a block (the Hoodi run) it requires `probes.json.gz`
with probes from at least 3 distinct endpoints, each returning the pinned block's hash and `blockAccessListHash` (3 of
3). For the Sepolia and Hoodi runs it requires `create-targets.json.gz`, the saved reads of every create target
(below), and checks that they read the 5 addresses at the run's block and are all empty (15 of 15 per network).
`scripts/check-sim-table.py` then checks that each of the 45 gas cells below equals the summary rebuilt for its network
(45 of 45), that Hoodi and Sepolia use the same gas in all 16 transactions, and that the 10 DERIVED values listed
below, recomputed from the saved runs, appear in this section (10 of 10); `scripts/reproduce.sh` fails when any of the
three networks has no saved run. `scripts/sim-plants.py` plants 11 changes (a gas value in the saved Hoodi response, a
gas value in its summary, one probe's `blockAccessListHash`, the pinned block's `blockAccessListHash`, the probe file
removed, the probes cut to 2 endpoints, the create-target file removed, one create target read with a balance, a Hoodi
cell of the table, a DERIVED sum in this section, the Hoodi run removed): 11 of 11 turn their check red with the
expected problem and are restored sha256-identical, and the checks are green after the restores
(`runs/logs/sim-plants.log`).

| Transaction | Sepolia, Glamsterdam | Hoodi, Glamsterdam | Mainnet, Osaka | Result |
|---|---:|---:|---:|---|
| WHIR `open` (proof in calldata, 116,868 B) | 13,091,141 | 13,091,141 | 12,914,501 | ok |
| WHIR matrix stage 1 | 15,725,079 | 15,725,079 | 15,625,759 | ok |
| WHIR matrix stage 2 | 16,410,426 | 16,410,426 | 16,392,626 | ok |
| WHIR matrix stage 3 (record done) | 5,288,295 | 5,288,295 | 5,273,295 | ok |
| UltraHonk `verify` alone (8,708 B calldata) | 818,175 | 818,175 | 824,175 | returns 1 |
| Groth16/BLS12-381 `verify` alone (1,220 B) | 349,433 | 349,433 | 355,433 | returns 1 |
| WHIR record read alone (740 B) | 62,360 | 62,360 | 41,990 | returns 1 |
| **Gate, UltraHonk + WHIR record, 18 shared words** (8,900 B) | **846,204** | **846,204** | **851,404** | ok |
| Gate, the same with word 9 flipped | 584,600 | 584,600 | 349,400 | reverts `LegRejected(0)` |
| **Gate, UltraHonk + Groth16, 36-word statement (two views)** (9,956 B) | **1,176,088** | **1,176,088** | **1,181,288** | ok |
| Gate, the same with word 27 (a Groth16 word) flipped | 1,175,266 | 1,175,266 | 1,180,466 | reverts `LegRejected(1)` |
| Create: WHIR openings contract | 36,576,206 | 36,576,206 | 5,120,960 | ok |
| Create: WHIR staged verifier | 22,355,236 | 22,355,236 | 3,253,736 | ok |
| Create: Groth16 verifier | 6,193,847 | 6,193,847 | 890,091 | ok |
| Create: gate with two legs (5,526 B runtime) | 8,917,675 | 8,917,675 | 1,323,437 | ok |

DERIVED from the table:

- Dual-verified withdraw, UltraHonk + WHIR, 5 transactions: 13,091,141 + 15,725,079 + 16,410,426 + 5,288,295 +
  846,204 = **51,361,145** (Glamsterdam); 12,914,501 + 15,625,759 + 16,392,626 + 5,273,295 + 851,404 =
  **51,057,585** (Osaka). The four WHIR transactions are 98.4% (Glamsterdam) and 98.3% (Osaka) of the totals.
- UltraHonk + Groth16 in one gate transaction: 1,176,088 (Glamsterdam), 1,181,288 (Osaka). The same two verifiers as
  two direct transactions: 818,175 + 349,433 = 1,167,608 (Glamsterdam), so the gate costs 8,480 more than two direct
  calls (its digest, statement copy and calls, net of one transaction base and the shared calldata).
- The gate with the WHIR record as second leg: 846,204 - 818,175 = 28,029 above UltraHonk alone (Glamsterdam);
  851,404 - 824,175 = 27,229 (Osaka).
- Two rows are bound by the EIP-7976 calldata floor under Glamsterdam, where gasUsed equals calldata bytes x 64 +
  15,000. The flipped UltraHonk word reverts early in execution (349,400 under Osaka), so its Glamsterdam value is the
  floor: 8,900 x 64 + 15,000 = 584,600, the measured value. The WHIR record read alone is floor-bound too: 740 x 64 +
  15,000 = 62,360, the measured value; the read's own cost shows under Osaka (41,990) and in forge (3,861 warm,
  section 2). The other honest rows run above their floors (for example the two-view gate: floor 9,956 x 64 + 15,000
  = 652,184, measured 1,176,088).
- Creates are one-off. Under Glamsterdam a contract's code is billed as EIP-8037 state gas, so each create costs about
  6.7 to 7.1 times its Osaka value here (DERIVED: 36,576,206 / 5,120,960 = 7.14; 8,917,675 / 1,323,437 = 6.74).
- Hoodi and Sepolia under Glamsterdam: all 16 of 16 transactions use the same gas on both networks, the untabled
  second gate create (8,917,687) included, so every Glamsterdam sum and difference above holds on Hoodi as well
  (MEASURED, the two `summary.tsv` files, column `gas_used`). Each source of a difference was checked and is the same
  on both: the fork rules (the same Glamsterdam EIPs, among them EIP-2780's 15,000 base, the EIP-7976 floor, EIP-8037
  state gas at a constant `CPSB` of 1,530 that both networks share, READ: `eip-8037.md` line 35 at
  `3af21509`, and EIP-8038 access costs); the calldata (the same 16 exported transactions, 16 of 16 equal); and the
  state, since every account a call touches is either overridden (the WHIR matrix data, the UltraHonk verifier, the
  sender's balance and nonce 0) or created earlier in the same simulated chain at an address derived from the sender
  and its nonce, so no pool runs warm on one network and fresh on the other. The 5 create targets (the sender's
  addresses at nonces 0, 1, 6, 7 and 8) have balance 0, nonce 0 and no code on Hoodi at block 4,221,745 and on Sepolia
  at block 12,340,376 (MEASURED, 15 of 15 reads per network, requests and responses in each run's
  `create-targets.json.gz`, written by `scripts/simulate.py --targets`), so EIP-8037 charges the new-account state bytes
  alike on both. What differs between the runs is the base fee (Hoodi 627,291,346 wei at block
  4,221,745; Sepolia 931,686 wei at block 12,340,376; DERIVED from each saved request's `maxFeePerGas` = 4 x base fee
  + 10^9) and the block gas limit (199,999,809 on Hoodi, MEASURED in `probes.json.gz`); neither enters `gasUsed`.

Scope: verifier and gate calls only. A pool's own writes (nullifiers, tree, payout) come on top; eth-verifier-costs
measures them for Howl's withdraw (READ: +195,840 state gas for its 2 new slots under Glamsterdam, warm pool,
[`RESULTS.md`](https://github.com/hisoka-io/eth-verifier-costs/blob/bbcf4ae47ab5f8ac794617bbb913edb48c31648f/RESULTS.md)
section 2a, line 150, at `bbcf4ae`).

## 2. Gas in forge (MEASURED, execution of the call frame, Prague rules)

`forge test --match-contract RealLegs` writes `runs/forge-real-legs/*.tsv`; the concatenation is
`results/forge-real-legs.tsv` and `scripts/reproduce.sh` checks it byte for byte (its output prints
"match: results/forge-real-legs.tsv"; the suite log is `runs/logs/forge-test.log`). Warm accesses: all calls share one
test transaction.

| Measurement | Gas |
|---|---:|
| UltraHonk `verify` alone | 671,666 |
| Groth16 `verify` alone | 324,862 |
| WHIR open + 3 matrix stages (4 calls) | 52,368,273 |
| WHIR record read alone (warm) | 3,861 |
| Gate check, UltraHonk + WHIR record | 685,412 |
| Gate check, UltraHonk + Groth16 (36 words) | 1,007,192 |
| Gate check, UltraHonk + WHIR record + Groth16 (36 words, three legs) | 1,011,402 |

DERIVED: the gate check over UltraHonk + Groth16 is 1,007,192 - (671,666 + 324,862) = 10,664 above the two verifiers
alone. The forge WHIR total differs from Sepolia's 50.51M because forge packs the calls in one transaction context and
counts no intrinsic gas; howl-whir-evm reports 51,606,345 for its own forge packing of one fresh withdraw proof (READ,
[`RESULTS.md` section 3, line 140](https://github.com/hisoka-io/howl-research/blob/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm/RESULTS.md#L140) at `f4122d2`, context only).

## 3. The legs and their statement (MEASURED unless tagged)

- UltraHonk: Howl's withdraw verifier, the bb 5.3.0 `--optimized` output for Howl's withdraw at `b17ae056` (runtime
  sha256 `7d722673...`, 16,928 B, carries `VK_HASH 0x07a1752a...0ae5`, equal to the withdraw entry of
  `packages/evm-contracts/contracts/verifiers/vk-hashes.golden.json` at `b17ae056`, READ). The
  proof is new: Howl's withdraw at `b17ae056` (circuit tree sha256 `cc82c932...`), nargo 1.0.0, bb 5.3.0
  `prove -t evm`, on the witness `fixtures/legs/ultrahonk-withdraw/Prover.toml`. bb writes the same VK hash. Re-proved
  from a fresh fetch by `scripts/prove-ultrahonk.sh`: VK hash and 18 public inputs equal the fixtures, and every
  real-leg test passes on the fresh proof (5 of 5).
- WHIR: [howl-whir-evm](https://github.com/hisoka-io/howl-research/tree/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm) at `f4122d2` (the folder `howl-whir-evm/` of hisoka-io/howl-research; the fixture is
  pinned by sha256 in `fixtures/SHA256SUMS`): one run of that folder's `scripts/build.sh` (a fresh proof of 116,123 B,
  13,308 + 102,815) and its `export_sim` test (`FOUNDRY_PROFILE=sized`, `TX_MARGIN=300000`) in a copy of the folder. The
  staged verifier in the fixture carries the pins of
  [`generated/withdraw/WithdrawPins.sol`](https://github.com/hisoka-io/howl-research/blob/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm/sol/src/whir/generated/withdraw/WithdrawPins.sol#L7-L9) (openings code
  hash `b2839bdf...f619`, matrix digest `475d1628...6d2ed`, protocol id words `e4aa08fc...c9b9` and `dad88304...5255`). The export's 18 public
  words equal the UltraHonk proof's 18 words, word for word (18 of 18).
- Groth16: [noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6) (commit `acee1e7`; files pinned by sha256 in REPRODUCE.md),
  [`sol/src/WithdrawVerifier.sol`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/src/WithdrawVerifier.sol) (compiled here, solc 0.8.30, optimizer
  200, Prague) and [`sol/fixtures/howl_withdraw/proof.json`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/fixtures/howl_withdraw/proof.json). Its verifying key is a development key (READ: [its header](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/src/WithdrawVerifier.sol#L5),
  "single-party development setup from OS randomness").
- Tampering (forge): flipping each of the 18 words is refused by UltraHonk, and after UltraHonk's removal by the WHIR
  record (18 of 18 each way); flipping each of the 36 words of the two-view statement is refused by the leg that owns
  the word (36 of 36); a flipped Groth16 proof byte is refused; a WHIR record missing its last stage is refused.

## 4. Invariants (MEASURED, forge)

`test/invariant/GateInvariants.t.sol`, 4 configurations (removal-only and throttle T = 5 ether, the adversary on leg 0
or on leg 1) x 4 invariants, 256 runs x 64 calls each, seed `0x2a`: **16 of 16 hold**.

| Invariant | Holds |
|---|---|
| No statement that no note backs passes two enabled legs (throttle with the adversary on the primary leg: at most T per window) | 4 of 4 |
| Enabled set only shrinks, never empties, leg addresses and count fixed | 4 of 4 |
| Every removal lands in [schedule + notice, schedule + notice + grace]; only governance cancels a scheduled removal | 4 of 4 |
| Balance = deposits - payouts; proven outflow per window under the meter; no nullifier paid twice, by proven exit or exodus in any order; the exodus pays only deposited notes; no proven exit after the exodus starts | 4 of 4 |

The handler's actions: deposits, honest proven exits, forged proven exits (the adversary's leg accepts, the other leg
gets junk or an honest proof of another statement), governance schedule and cancel, cancels by any other address,
execute, time, exit requests and long stalls, exodus exits of every known note (spent ones included), and exodus exits
of notes never deposited (an invented secret, or a real secret with a larger amount).

Reach (one recorded run, `results/invariant-reach.tsv`; columns move by a few runs between reruns because the fuzzer
draws values from contract state): of 1,028 recorded lines per configuration (forge 1.3.2 calls `afterInvariant` runs +
1 times per invariant test, so 4 x 257; MEASURED: 257 lines for one invariant at 256 runs, 11 at 10 runs, command in
REPRODUCE.md section 2),
honest exits landed in 770 to 988, a removal executed in 190 to 263, an exodus exit in 371 and 355 (removal-only), an
exodus exit of an already spent note was tried in 276 and 267 and of a never-deposited note in 413 and 398
(removal-only; the throttle configurations have no exodus), a cancel by an outsider while a removal was pending in 828
to 849, false statements were admitted while one leg was left in 34 to 62 (expected: soundness then rests on that leg),
and under the throttle rule with the adversary on leg 0 false statements passed two enabled legs in 884 runs, with at
most 4.98 ether per window against T = 5 ether.

**Planted bugs** (`scripts/plants.py`): 25 of 25 turn their tests red on an assertion (no compile error, no empty
test filter) and are restored sha256-identical, and the full suite is green after the restores
(`runs/logs/plants.log`). The plants: last-leg check removed; a removed leg
re-enabled by a second schedule; only leg 0 checked; digest made independent of the statement; digest made independent
of the chain; slice offset ignored; notice skipped; grace skipped; governance check dropped; verifier return word
ignored; protected-never ignored; stuck condition ignored; proven exits during the exodus; meter dropped; exodus
nullifier not spent; throttle ignoring its budget; exodus without its delay; digest made independent of the gate
address; digest leg's word not reduced mod r; an empty required set passing `check`; statement length unchecked; cancel
without the governance check; the pool's root check dropped; exodus paying a note never deposited; exodus nullifier
derived differently from the proven one. The two exodus nullifier plants go red in the invariant suite in 2 of 2
configurations that have an exodus.

Unit tests: 29 of 29 (`test/GateUnit.t.sol`). Full suite: 53 of 53 (`forge test`).

## 5. Liveness matrix (MEASURED, forge)

`test_livenessMatrix` runs 6 policies x 4 faults; each of the 24 cells is asserted against the value its policy's
parameters give, and written to `results/liveness-matrix.tsv` (checked byte for byte by `scripts/reproduce.sh`). Each
cell has three columns. Restore time is measured in the 12 refusal cells (a leg refuses honest proofs) and written as
`n/a` in the 12 forgery cells, where nothing halts; honest and forged outflow are measured in all 24. Table
and discussion: [docs/RULES.md](docs/RULES.md) section 4. The two fuzz tests over the same pool pass 512 of 512 runs
each.

## 6. Next measurements

- A binding of two real views of one exit across fields (shared words linked, two roots and two nullifier sets): the
  Groth16 fixture is the port's own witness, so the measured two-view pair binds no words (docs/RULES.md section 2).
- Gas of the gate inside a full pool's withdraw (nullifier and tree writes): eth-verifier-costs measures Howl's pool
  writes ([`RESULTS.md`](https://github.com/hisoka-io/eth-verifier-costs/blob/bbcf4ae47ab5f8ac794617bbb913edb48c31648f/RESULTS.md)
  section 2a at `bbcf4ae`); the gate inside such a pool is the next measurement.

# dual-proof-gate

A small Solidity gate over two to four verifiers, each in its own proof system. It admits a statement only when every
leg the caller requires, among the legs still enabled, accepts a proof of that same statement; the caller's policy
decides how many legs an exit needs (the model pool here requires every enabled leg, or the primary leg alone under an
instant budget), and an empty required set is refused. The legs are fixed when the gate is created: governance can
remove one after a public notice and can never add one, and at least one leg always stays. A model pool around it meters
cumulative outflow per window and keeps a proof-free exit that works when every verifier reverts. The repository states
these properties as Foundry invariants, fuzzes them, measures the liveness rules of three published designs side by
side, and runs the gate on real verifiers of Howl's withdraw statement.

**Status: experimental.** Every number below is MEASURED here unless tagged; tags, commands and logs are in
[RESULTS.md](RESULTS.md). The UltraHonk + Groth16/BLS12-381 pair is measured for gas; binding both proofs to the same
exit is the next milestone.

## Headline results

| Result | Value | Tag |
|---|---|---|
| One Howl withdraw statement checked by UltraHonk and by staged Spartan + WHIR (the same 18 public words) | 51,361,145 gas over 5 transactions under Glamsterdam (WHIR open and 3 stages 50,514,941, then one gate transaction 846,204); 51,057,585 under Osaka | MEASURED, `eth_simulateV1` on Sepolia, Hoodi (equal to Sepolia) and mainnet; DERIVED sum |
| UltraHonk + Groth16 on BLS12-381 (EIP-2537), both legs in one gate transaction (36-word statement, one view per field; this row measures gas, and linking the two views is the next milestone) | 1,176,088 gas (Glamsterdam), 1,181,288 (Osaka) | MEASURED |
| The same two verifiers called in two direct transactions | 818,175 + 349,433 = 1,167,608 gas (Glamsterdam) | MEASURED, DERIVED |
| Gate cost on top of UltraHonk alone when the WHIR record is the second leg | +28,029 gas (Glamsterdam), +27,229 (Osaka) | DERIVED |
| A flipped public word | refused with `LegRejected(0)` (UltraHonk, word 9) and `LegRejected(1)` (Groth16, word 27) | MEASURED |
| Invariants (soundness with one faulty leg, removal-only set, notice and grace, governance-only cancel, accounting, outflow meter, exodus pays only deposited and unspent notes) | 16 of 16 hold over 256 runs x 64 calls each, in 4 configurations | MEASURED, forge |
| Planted bugs caught by the suite (each restored byte for byte by sha256) | 25 of 25 | MEASURED |
| Liveness matrix: 6 policies x 4 faults | 24 of 24 cells match the parameters each policy states: restore time measured in the 12 refusal cells (n/a in the 12 forgery cells, where nothing halts), honest and forged outflow measured in all 24 | MEASURED, forge |

Gas comes from one read-only `eth_simulateV1` call per network: Sepolia (Glamsterdam rules, block 12,340,376) and
mainnet (Osaka rules, block 26,633,178), both on 2026-12-15, and Hoodi (Glamsterdam rules, block 4,221,745, 2026-12-16),
with every verifier and gate created inside the simulation; requests and responses are saved in `results/sim/`. Hoodi
uses the same gas as Sepolia for all 16 of 16 transactions: both run the same Glamsterdam rules on the same simulated
state (RESULTS.md section 1).

## Run it

```sh
bash scripts/fetch-forge-std.sh && bash scripts/unpack-fixtures.sh   # forge-std at a pinned commit; fixture sha256 check
forge test                                                          # 53 tests: unit, invariants, liveness, real legs
bash scripts/reproduce.sh                                           # every table, the 25 plants, the saved simulation check
```

Foundry 1.3.2 and Python 3.10 or newer. [REPRODUCE.md](REPRODUCE.md) also covers the live simulation and re-proving
the UltraHonk leg from Howl's circuits.

## What it covers

- `src/DualProofGate.sol` (252 lines): up to four legs fixed at construction; the caller never passes a leg's
  public inputs, the gate derives them from the statement (`SLICE`: a word range, `DIGEST`: one word, the statement
  digest reduced mod the leg's field), and optional `LINKS` require two statement words to be equal. `check` verifies
  the legs in `required & enabledMask` and refuses an empty set; the number of legs an exit needs is the caller's
  policy. Removal:
  `scheduleRemoval` (governance) then `executeRemoval` (anyone) inside `[notice, notice + grace]`; a protected leg is
  never removable or removable only while the pool reports it is stuck. A verifier that reverts, returns no word or
  returns anything but 1 counts as a rejection.
- `src/GatedPool.sol`: a model ETH pool for the tests: an outflow meter per window, an optional instant budget under
  which only the primary leg is needed, and a proof-free exodus (commit and reveal of the note preimage, no verifier
  call) once an exit request stays unanswered.
- `test/invariant/`: an adversary that controls one leg (makes it accept anything it likes) and borrows honest proofs
  on the other, plus honest users, governance and time.
- `test/LivenessMatrix.t.sol`: six configurations modelled on published designs (this gate's removal-only rule, two
  Tacit-like rules, a ZKsync-like rule, two Howl-like throttle rules) under four faults.
- `test/RealLegs.t.sol`, `script/ExportSim.s.sol`, `scripts/simulate.py`: the real legs.
- [docs/RULES.md](docs/RULES.md): the binding rule for legs in different fields, the privacy rule (every leg must be
  zero knowledge) and the liveness rule (a leg that rejects valid proofs must not lock funds), with the matrix.

The Groth16/BLS12-381 port of withdraw hashes over another field, so its 18 words differ from the BN254 words; that
pair runs on a 36-word statement holding both views, and a shared-value binding between the two views (dual roots and
nullifiers, or a digest input) is the next design milestone (docs/RULES.md section 2).

## Builds on

Tacit STARFISH's `TacitBlocksV2` removal-only verifier governance (z0r0z/tacit, MIT) and ZKsync's verify-once
registry split (matter-labs/era-contracts, MIT), as design references; no code copied. Howl (hisoka-io/darkpool,
Apache-2.0) at `b17ae056`: the withdraw circuit, its UltraHonk verifier (generated by Aztec's barretenberg 5.3.0,
Apache-2.0) and the test witness. The WHIR leg comes from [howl-whir-evm](https://github.com/hisoka-io/howl-research/tree/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm) (Spartan + WHIR verifier, MIT Solidity; the folder `howl-whir-evm/` of
hisoka-io/howl-research at commit f4122d2), and the Groth16 leg from
[noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6) at commit acee1e7 (nbls, MIT OR Apache-2.0; its verifying
key is a single-party development test key); the files of both are pinned here by sha256. forge-std. Full list in
[SOURCES.md](SOURCES.md) and [NOTICE](NOTICE).

## Licence

MIT OR Apache-2.0 ([LICENSE](LICENSE), [LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE)). Verifier code
and proofs under `fixtures/legs/` keep their own licences; see [NOTICE](NOTICE).

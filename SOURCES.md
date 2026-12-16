# Sources

Every source this repository uses or was informed by. Dates are when the source was read (UTC).

## Used (code, bytecode, proofs or data in this repository or fetched by its scripts)

| Source | Licence | What was used |
|---|---|---|
| Howl, hisoka-io/darkpool at `b17ae056530b723506a46d52517793712488f491` | Apache-2.0 | withdraw circuit (`packages/circuits`, fetched by `scripts/prove-ultrahonk.sh`, tree sha256 `cc82c932...`), its UltraHonk verifier runtime, the honest withdraw witness, the `VerifierRegistry` and `docs/design/guards.md` sections 3, 5, 7 and 8 (read for the Howl-like policy and the digest shape), 2026-12-13 |
| Aztec barretenberg 5.3.0 (AztecProtocol/aztec-packages) | Apache-2.0 | generated the UltraHonk withdraw verifier; `bb prove -t evm` made the proof; `bb prove --help` read for the ZK flavour of the `evm` target |
| Noir 1.0.0 (noir-lang/noir) | MIT OR Apache-2.0 | compiled and solved Howl's withdraw for the UltraHonk proof |
| howl-whir-evm, [the folder `howl-whir-evm/` of hisoka-io/howl-research](https://github.com/hisoka-io/howl-research/tree/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm) at `f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445` (companion research repository) | MIT OR Apache-2.0 (Solidity under `sol/`: MIT) | staged Spartan + WHIR verifier, matrix data and a withdraw proof, built by its `scripts/build.sh` and exported by its `export_sim` test (`fixtures/legs/whir-withdraw/`), 2026-12-15 |
| noir-groth16-bls12-381, [hisoka-io/noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381) at `acee1e77ba37ffa7e26e27d06a882894ace4e2a6` (companion research repository) | MIT OR Apache-2.0 | [`sol/src/WithdrawVerifier.sol`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/src/WithdrawVerifier.sol) and [`sol/fixtures/howl_withdraw/proof.json`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/fixtures/howl_withdraw/proof.json), unmodified; [`circuits/howl/PORT.md`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/circuits/howl/PORT.md#L20-L21) and [`nbls/src/groth.rs`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/nbls/src/groth.rs#L57) read for the field change and the prover's randomness |
| eth-verifier-costs, [hisoka-io/eth-verifier-costs](https://github.com/hisoka-io/eth-verifier-costs) at `bbcf4ae47ab5f8ac794617bbb913edb48c31648f` (companion research repository) | MIT OR Apache-2.0 | source of the UltraHonk runtime fixture ([`fixtures/howl-ultrahonk/withdraw.runtime.hex`](https://github.com/hisoka-io/eth-verifier-costs/blob/bbcf4ae47ab5f8ac794617bbb913edb48c31648f/fixtures/howl-ultrahonk/withdraw.runtime.hex)); its Glamsterdam rule probes on Sepolia and its `eth_simulateV1` method; Howl's pool-write state gas for a withdraw on a warm pool (+195,840 under Glamsterdam, [`RESULTS.md`](https://github.com/hisoka-io/eth-verifier-costs/blob/bbcf4ae47ab5f8ac794617bbb913edb48c31648f/RESULTS.md) section 2a), read |
| forge-std v1.9.7 at `77041d2c` (foundry-rs/forge-std) | MIT OR Apache-2.0 | test library, fetched |
| rpc.sepolia.ethpandaops.io and eth.drpc.org | public endpoints | one read-only `eth_simulateV1` call each, 2026-12-13, saved in `results/sim/` |

Companion references. The durable identifier of every file taken from a companion repository is its sha256
(`fixtures/SHA256SUMS` and the table in REPRODUCE.md), checked by `scripts/unpack-fixtures.sh`; the UltraHonk runtime
is also identified by its `VK_HASH`, equal to Howl's public golden file at `b17ae056`. The companion commits above are
secondary: all three companions are cited at their public commits. READ figures from the companions (the Glamsterdam
probes, +195,840, 51,606,345) are context; each result here stands on the measurements in this repository.

## Design references (read; no code copied)

| Source | Licence | What was learned |
|---|---|---|
| Tacit STARFISH, `contracts/starfish/src/TacitBlocksV2.sol`, z0r0z/tacit pull request 267, heads `38bbc3e2`, `a0ba0467`, `84865cc3` (file sha256 `fb326480...`) | MIT | removal-only verifier governance: `scheduleDrop`, `DROP_DELAY = 7 days`, `DROP_GRACE = 30 days`, `_enabledCount() < 2` refused, the hash leg dropped only while `stuck()`, proof-free exodus after `EXODUS_AFTER = 30 days`; lines 134, 138, 152, 545, 573, 587. Its fuzz, invariant, Halmos and Lean work on the same governance predates this repository. https://github.com/z0r0z/tacit/pull/267, 2026-12-13 |
| ZKsync `MultiProofVerifier`, matter-labs/era-contracts pull requests 2745 (head `5c3fb01b`) and 2760, both open on 2026-12-13 | MIT | required and optional sub-verifiers, optional ones switched off by governance |
| era-contracts pull requests 2765 and 2771 (merged 2026-12-11) | MIT | verify-once registry: a large proof verified into a record, a later transaction reads it; the WHIR leg here follows that split |
| Aztec Oxide (aztec-labs-eng/oxide) | Apache-2.0 | a second check by a TEE next to the proof, outflow caps with a usage meter, refunds after a freeze; read for the meter shape |
| Vitalik Buterin, "Hardening rollups with multi-proofs", hackmd.io/@vbuterin/zk_slides_20221010 (Oct 2022) | n/a | dropping a prover after a liveness failure |
| Mopro (PSE), zkmopro.org/blog/bn254-post-quantum-migration, 2026-12-11 | n/a | guards for non-upgradeable verifiers: capped value per proof, rate limits, an independent second check, published exit instructions |
| Taiko multi-proofs (docs.taiko.xyz) and Surge (forum.l2beat.com) | n/a | two-of-three proof rules for rollup state roots |
| EIP-2537, EIP-2780, EIP-7825, EIP-7976, EIP-8037 (ethereum/EIPs) | CC0-1.0 | BLS12-381 precompiles; base cost, gas cap, calldata floor and state gas used to read the simulated figures |
| EIP-8037 (ethereum/EIPs at `3af21509`, `eip-8037.md` line 35) | CC0-1.0 | `CPSB` = 1,530, a constant shared by Sepolia and Hoodi, used to read the equal Hoodi and Sepolia create rows, 2026-12-16 |
| EIP-7773 (ethereum/EIPs at `3af21509`, `eip-7773.md` lines 69 and 70) | CC0-1.0 | Glamsterdam activation: Sepolia 2026-10-06 13:53:36 UTC, Hoodi 2026-12-15 19:12:24 UTC (timestamp 1797361944), 2026-12-14 |
| EIP-8038 (ethereum/EIPs at `3af21509`, `eip-8038.md` line 45) | CC0-1.0 | `COLD_ACCOUNT_ACCESS` 2,600 to 3,000, used to read the 5,200 base gap of the gate rows, 2026-12-14 |

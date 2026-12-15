# Rules for a pool that needs two proofs

Three rules decide whether a two-proof pool keeps the properties it was built for: every leg checks the same
statement, every leg is zero knowledge, and a leg that fails cannot hold funds forever. This note states each rule, how
the gate in `src/` enforces it, and what the tests measure. Tags as in RESULTS.md.

## 1. One statement, every leg

The gate computes each leg's public inputs from the statement; a caller passes only the statement and one proof per leg,
plus the set of legs its policy requires. So a set of proofs is accepted only if every enabled, required leg accepts its
proof of a view of that one statement, and an empty required set is refused (`test_checkRefusesEmptyRequiredSet`). How
many legs an exit needs is the caller's policy: the model pool requires every enabled leg, or the primary leg alone
under an instant budget (section 4). The unit tests show the cases a caller-supplied input would open: proofs of two
different statements, one per leg, are refused in both orders (`test_crossStatementProofsRejected`); with the digest
leg's input made independent of the statement, the invariant suite finds a false statement admitted through two legs
(plant `digest-unbound-from-statement`, red).

Three derivations cover the shapes measured here:

- **SLICE** passes a range of statement words. Two legs that prove the same circuit over the same field share every
  word: UltraHonk and the staged Spartan + WHIR verifier both check Howl's 18 withdraw words, and flipping any one of
  the 18 is refused by the first leg, and after that leg's removal by the second (`test_ultrahonkPlusWhirSameStatement`,
  MEASURED).
- **DIGEST** passes one word, `keccak256(domain, chain id, gate, circuit id, statement) mod r`, for a second system
  that proves the digest of the exit it backs. This is the shape of Howl's `secondProofWord` (`docs/design/guards.md`
  section 7 at `b17ae056`), with the chain id and the gate address added so a proof made for one deployment or chain
  never counts on another: the digest changes with the chain id (`test_digestBindsChain`), and a second gate with the
  same legs, circuit and chain refuses a digest-leg proof made for the original gate (`test_digestBindsGate`). The
  word is the digest reduced mod the leg's field, recomputed outside the gate for a digest above r
  (`test_digestWordIsReducedModR`).
- **LINKS** require two statement words to be equal. They exist for the third case below.

SLICE hands statement words to a leg as they are. So each leg, or the pool before it, must refuse a word at or above
that leg's field modulus; otherwise two byte-different statements could share one proof or one nullifier key
(INFERRED; a design rule for integrators).

## 2. Two fields: two views of one exit

A circuit ported to another field computes every hash in that field. The Groth16 leg here proves the BLS12-381 port of
Howl's withdraw: its tree root, nullifier, owner tags and ciphertext words are Poseidon2 over BLS12-381 and differ from
the BN254 words of the same exit (READ: [`circuits/howl/PORT.md`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/circuits/howl/PORT.md#L20-L21) of noir-groth16-bls12-381, and the withdraw outputs at [`circuits/howl/withdraw/src/main.nr`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/circuits/howl/withdraw/src/main.nr#L66)). Words such as the amount,
the recipient and the asset can be equal across the two views; the hashes cannot.

What this means for a gate over UltraHonk (BN254) and Groth16 (BLS12-381), INFERRED:

- The statement carries both views (36 words here). `LINKS` can bind the words the two views share. The two fixtures in
  this repository come from different witnesses (the Groth16 one is the port's own test witness), so the measured pair
  runs with no links: it measures gas, and the binding of two real views of one exit is the next milestone.
- Each view's tree and nullifier set must be checked by the pool: a pool that tracks only the BN254 root and
  nullifier would let a forger of the BN254 leg pair a false BN254 view with an honest BLS12-381 view of another note.
  So two fields mean two roots and two nullifier sets in the pool, or a leg whose circuit takes the other view's words
  (or a digest of them) as public input and recomputes them. Both are pool and circuit designs, beyond what a gate can
  do alone.
- Two legs that prove the same circuit over one field share every word: UltraHonk and Spartan + WHIR over BN254
  check the same 18 words.

## 3. Privacy: every leg must be zero knowledge

Every proof a user submits is public calldata. A leg whose proof leaks part of the witness leaks it however strong the
other leg's zero knowledge is, so the pool's privacy is that of its weakest leg. The legs measured here:

| Leg | Zero knowledge | Source (READ) |
|---|---|---|
| UltraHonk, bb 5.3.0 target `evm` | yes: "evm: Ethereum/Solidity (keccak, ZK)"; the non-ZK target is `evm-no-zk` | `bb prove --help` |
| Spartan + WHIR, howl-whir-evm profile | yes: zero-knowledge witness commitment with a blinding commitment | howl-whir-evm [README](https://github.com/hisoka-io/howl-research/blob/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm/README.md#L46-L51) and [RESULTS](https://github.com/hisoka-io/howl-research/blob/f4122d2d7a7af3e5b0eb4f204768ccb4ebc98445/howl-whir-evm/RESULTS.md#L9) at `f4122d2` |
| Groth16 on BLS12-381, nbls | yes: each proof draws fresh randomness (`Groth16::<Bls12_381>::prove(pk, Circ(r), &mut OsRng)`) | noir-groth16-bls12-381 [`nbls/src/groth.rs`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/nbls/src/groth.rs#L57) |

A `DIGEST` leg sees only the digest as public input; its witness still holds the exit's private data, so the same rule
applies to it. Zero knowledge is a property of the prover and the parameters, which a verifier contract cannot check;
a deployment states it per leg and pins the parameters, as the three sources above do.

## 4. Liveness: a leg that rejects valid proofs must not lock funds

A faulty leg can fail two ways: it accepts a forgery (a soundness fault) or it refuses honest proofs (a completeness
fault). Requiring every leg on every exit turns a soundness fault in one leg into nothing taken, and a completeness
fault in one leg into a halt. A design then needs a bounded way out of the halt. Three published rules, and this gate's
own, side by side, measured in code (`test/LivenessMatrix.t.sol`, MEASURED; `results/liveness-matrix.tsv`):

- Pool: 100 ether in ten 1-ether and nine 10-ether notes; window 1 day; meter 25 ether per window.
- Columns: hours until a 10-ether note leaves; honest ether out in the fault's first window; forged ether out in the
  first window. The hours are measured for the refusal faults; a forging leg halts nothing, so its cells carry the
  forged outflow only (`n/a` for hours in the TSV). Governance asks for the faulty leg's removal at hour 0 and acts
  as soon as the contracts allow.

| Policy (configuration of the same gate and pool) | leg 0 refuses | leg 1 refuses | leg 0 forges | leg 1 forges |
|---|---|---|---|---|
| removal-only, 7-day notice, exodus after 30 days | 168 h; 0 out | 168 h; 0 out | 0 forged | 0 forged |
| Tacit-like: leg 0 protected, exodus after 30 days | 721 h (exodus); 0 out | 168 h; 0 out | 0 forged | 0 forged |
| Tacit-like: leg 0 removable only while stuck 8 days | 192 h; 0 out | 168 h; 0 out | 0 forged | 0 forged |
| ZKsync-like: leg 0 required, other legs off at once | no exit within 60 days | 0 h; 0 out | 0 forged | 0 forged |
| Howl-like: instant budget T = 5% of the pool, 7-day delay | 168 h; 0 out | 168 h; 5 ether out | 5 ether forged | 0 forged |
| Howl-like: T = 2%, 1-hour delay | 1 h; 0 out | 1 h; 2 ether out | 2 ether forged | 0 forged |

What the policies stand for (READ, 2026-12-13): Tacit STARFISH `TacitBlocksV2.sol` (z0r0z/tacit pull request 267,
file sha256 `fb326480...` at heads `a0ba0467` and `84865cc3`): `DROP_DELAY = 7 days`, `DROP_GRACE = 30 days`,
`_enabledCount() < 2` refused at schedule and drop (lines 134, 138, 545, 573), the hash leg dropped only while
`stuck()` (line 587), `EXODUS_AFTER = 30 days` (line 152). ZKsync `MultiProofVerifier` (matter-labs/era-contracts pull
request 2745, head `5c3fb01b`, open on 2026-12-13): a required sub-verifier no chain admin can disable, an optional
one switched off by governance with no delay stated. Howl at `b17ae056`, `docs/design/guards.md` sections 3, 5, 7
and 8: the second proof is needed only on outflow above the instant budget, whose floor is 2% of the balance per
window, and the governor removes the second verifier through its delay.

The models are simplifications, INFERRED from the sources: Tacit's stuck rule also needs the chain retired to a
successor, and its exodus delay counts from a forced entry's due time; ZKsync governance may also upgrade a verifier
outside this model; Howl's registry can add a second verifier through the governor's delay (this gate cannot add, so
Howl's rule is modelled without adds) and Howl's hash-only exit sits outside this model, so the Howl-like rows model no
exodus. The model pool's exit request is open to anyone and names no note, so in a pool where no proven exit lands for
`exodusAfter`, anyone can start the exodus even with both legs healthy; Tacit ties its exodus to a forced queue entry,
the shape a production pool would follow.

What the matrix shows (DERIVED from the table):

- Every rule with every leg required (rows 1 to 4) takes nothing from a forger of one leg and halts on a refusing leg
  until a removal or an exodus; only the bound differs: the notice (168 h), the stuck time (192 h), the exodus (721 h),
  or, for a required leg with no exodus, no bound inside the protocol.
- The throttle rule (rows 5 and 6) keeps paying T per window under a leg-1 fault and lets a forger of leg 0 take T per
  window. Both figures are T: the budget is one dial for throughput under a fault and exposure under a forgery.
- A protected leg (rows 2 and 3) makes removing that leg slower or impossible; that is the point of protecting a leg
  whose assumptions are the ones a deployment wants to keep.

Fuzzed with no governance at all (`testFuzz_noLockWithoutGovernance`, 512 runs): under the three policies with an
exodus, a note leaves within the exodus delay plus the reveal delay whether the faulty leg returns false or reverts,
on either leg. Under the throttle policy, a leg-1 fault never stops notes at or under T
(`testFuzz_throttleKeepsPayingWithoutGovernance`, 512 runs).

## 5. A record from another transaction

The WHIR leg checks a proof across five transactions (open, three matrix stages, then the read). Its staged verifier
records `done` under `keccak256(ticket, keccak256(publicInputs))`, and its `verify(ticket, publicInputs)` reads that
record. As a leg of the gate, the read is small: 3,861 gas warm in forge, and as its own transaction 41,990 under
Osaka; under Glamsterdam that transaction is bound by the EIP-7976 calldata floor, 740 B x 64 + 15,000 = 62,360
(MEASURED, DERIVED). The record counts only once every stage has run (`test_whirRecordIncompleteRejected`). The
split follows ZKsync's verify-once registry (era-contracts pull requests 2765 and 2771). The gate does not consume
the record: the pool's nullifier set stops a second payout, and a removed leg's records stop counting because the gate
no longer calls it.

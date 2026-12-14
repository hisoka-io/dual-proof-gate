#!/usr/bin/env python3
"""Plants one bug at a time in src/, runs the tests that must catch it, and restores the file byte for byte.

Each plant is an exact text replacement that must match once. A plant passes when its tests go red; after the
restore the file's sha256 must equal the original. Run from the repository root: python3 -I scripts/plants.py
Writes one log per plant under runs/plants/ and a summary to stdout. Exit 0 only when every plant goes red and every
restore matches.
"""
import hashlib
import os
import shutil
import subprocess
import sys

GATE = "src/DualProofGate.sol"
POOL = "src/GatedPool.sol"

PLANTS = [
    ("last-leg-check", GATE, [
        ("        if (enabledCount() < 2) revert LastLeg();\n        if (protectedMask & (1 << leg) != 0 && protectedRule",
         "        if (protectedMask & (1 << leg) != 0 && protectedRule"),
        ("        if (enabledCount() < 2) revert LastLeg();\n        if (protectedMask & (1 << leg) != 0 && !stuck",
         "        if (protectedMask & (1 << leg) != 0 && !stuck"),
    ], ["--match-test", "test_lastLegStays|invariant_enabledOnlyShrinks"]),
    ("re-add-removed-leg", GATE, [
        ("        if (leg >= legCount || enabledMask & (1 << leg) == 0) revert LegDisabled(leg);\n",
         "        if (leg >= legCount) revert LegDisabled(leg);\n"),
        ("        if (enabledCount() < 2) revert LastLeg();\n        if (protectedMask & (1 << leg) != 0 && protectedRule",
         "        if (enabledMask & (1 << leg) != 0 && enabledCount() < 2) revert LastLeg();\n        if (protectedMask & (1 << leg) != 0 && protectedRule"),
        ("        if (enabledCount() < 2) revert LastLeg();\n        if (protectedMask & (1 << leg) != 0 && !stuck",
         "        if (enabledMask & (1 << leg) != 0 && enabledCount() < 2) revert LastLeg();\n        if (protectedMask & (1 << leg) != 0 && !stuck"),
        ("        enabledMask &= ~uint8(1 << leg);", "        enabledMask ^= uint8(1 << leg);"),
    ], ["--match-test", "invariant_enabledOnlyShrinks"]),
    ("check-leg-0-only", GATE, [
        ("        for (uint256 i; i < legCount; ++i) {\n            if (mask & (1 << i) == 0) continue;",
         "        for (uint256 i; i < 1; ++i) {\n            if (mask & (1 << i) == 0) continue;"),
    ], ["--match-test", "test_legZeroAloneRejected|invariant_soundWhileTwoLegs"]),
    ("digest-unbound-from-statement", GATE, [
        ("            out[0] = bytes32(uint256(statementDigest(statement)) % modulus);",
         "            out[0] = bytes32(uint256(keccak256(abi.encode(DOMAIN, circuitId))) % modulus);"),
    ], ["--match-test", "test_crossStatementProofsRejected|invariant_soundWhileTwoLegs"]),
    ("digest-unbound-from-chain", GATE, [
        ("        return keccak256(abi.encode(DOMAIN, block.chainid, address(this), circuitId, statement));",
         "        return keccak256(abi.encode(DOMAIN, address(this), circuitId, statement));"),
    ], ["--match-test", "test_digestBindsChain"]),
    ("slice-offset-ignored", GATE, [
        ("            out = statement[offset:offset + length];", "            out = statement[0:length];"),
    ], ["--match-test", "test_ultrahonkPlusGroth16TwoViews|test_linksMustHold"]),
    ("notice-skipped", GATE, [
        ("        if (block.timestamp < eta) revert NoticeRunning(eta);\n", ""),
    ], ["--match-test", "test_removalWaitsForNotice|invariant_removalsRespectNotice"]),
    ("grace-skipped", GATE, [
        ("        if (block.timestamp > uint256(eta) + grace) revert RemovalLapsed(eta + grace);\n", ""),
    ], ["--match-test", "test_removalLapsesAfterGrace|invariant_removalsRespectNotice"]),
    ("governance-check-dropped", GATE, [
        ("    function scheduleRemoval(uint8 leg) external {\n        if (msg.sender != governance) revert NotGovernance();\n",
         "    function scheduleRemoval(uint8 leg) external {\n"),
    ], ["--match-test", "test_removalNeedsGovernance"]),
    ("return-word-ignored", GATE, [
        ("        return ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1;", "        return ok || ret.length == 32;"),
    ], ["--match-test", "test_oddReturnWordCountsAsRejection|test_revertingLegCountsAsRejection|invariant_soundWhileTwoLegs"]),
    ("protected-never-ignored", GATE, [
        ("        if (protectedMask & (1 << leg) != 0 && protectedRule == ProtectedRule.NEVER) revert ProtectedLeg(leg);\n", ""),
    ], ["--match-test", "test_protectedNeverRemovable|test_livenessMatrix"]),
    ("stuck-condition-ignored", GATE, [
        ("        if (protectedMask & (1 << leg) != 0 && !stuckOracle.stuck()) revert ProtectedLeg(leg);\n", ""),
    ], ["--match-test", "test_protectedRemovableOnlyWhenStuck|test_livenessMatrix"]),
    ("proven-exit-during-exodus", POOL, [
        ("    function provenExit(bytes32[] calldata statement, bytes[] calldata proofs) external {\n        if (exodus) revert ExodusOn();\n",
         "    function provenExit(bytes32[] calldata statement, bytes[] calldata proofs) external {\n"),
    ], ["--match-test", "test_provenExitStopsInExodus|invariant_accounting"]),
    ("meter-dropped", POOL, [
        ("        if (out + amount > windowLimit) revert OutflowLimit(out, amount, windowLimit);\n", ""),
    ], ["--match-test", "test_outflowMeterHolds|invariant_accounting"]),
    ("exodus-nullifier-not-spent", POOL, [
        ("        spent[nf] = true;\n        totalOut += amount;\n        _pay(recipient, amount);\n        emit ExodusExit",
         "        totalOut += amount;\n        _pay(recipient, amount);\n        emit ExodusExit"),
    ], ["--match-test", "test_exodusNeedsNoVerifier|invariant_accounting"]),
    ("throttle-ignores-budget", POOL, [
        ("        if (out + amount > instantBudget) return enabled;\n", ""),
    ], ["--match-test", "invariant_soundWhileTwoLegs|test_livenessMatrix"]),
    ("exodus-without-delay", POOL, [
        ("        if (exodusAfter == 0 || overdueFor() < exodusAfter) revert NotOverdue();",
         "        if (exodusAfter == 0) revert NotOverdue();"),
    ], ["--match-test", "test_livenessMatrix"]),
    ("digest-unbound-from-gate", GATE, [
        ("        return keccak256(abi.encode(DOMAIN, block.chainid, address(this), circuitId, statement));",
         "        return keccak256(abi.encode(DOMAIN, block.chainid, circuitId, statement));"),
    ], ["--match-test", "test_digestBindsGate"]),
    ("digest-not-reduced", GATE, [
        ("            out[0] = bytes32(uint256(statementDigest(statement)) % modulus);",
         "            out[0] = statementDigest(statement);"),
    ], ["--match-test", "test_digestWordIsReducedModR"]),
    ("empty-required-set-passes", GATE, [
        ("        if (mask == 0) revert LegDisabled(required);\n", ""),
    ], ["--match-test", "test_checkRefusesEmptyRequiredSet"]),
    ("statement-length-unchecked", GATE, [
        ("        if (statement.length != statementLength) revert StatementLength(statement.length, statementLength);\n", ""),
    ], ["--match-test", "test_statementLengthChecked"]),
    ("cancel-without-governance", GATE, [
        ("    function cancelRemoval() external {\n        if (msg.sender != governance) revert NotGovernance();\n",
         "    function cancelRemoval() external {\n"),
    ], ["--match-test", "test_cancelNeedsGovernance|invariant_removalsRespectNotice"]),
    ("pool-root-check-dropped", POOL, [
        ("        if (!knownRoot[statement[0]]) revert UnknownRoot();\n", ""),
    ], ["--match-test", "test_poolRefusesUnknownRoot"]),
    ("exodus-unknown-note-accepted", POOL, [
        ("        if (!noteExists[keccak256(abi.encode(secret, amount))]) revert UnknownNote();\n", ""),
    ], ["--match-test", "test_exodusRefusesUnknownNote|invariant_accounting"]),
    ("exodus-nullifier-other-derivation", POOL, [
        ("        bytes32 nf = keccak256(abi.encode(NULLIFIER_TAG, secret));\n        if (spent[nf]) revert Spent();\n        spent[nf] = true;\n        totalOut += amount;",
         "        bytes32 nf = keccak256(abi.encode(secret));\n        if (spent[nf]) revert Spent();\n        spent[nf] = true;\n        totalOut += amount;"),
    ], ["--match-test", "invariant_accounting"]),
]


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def forge(args, log):
    env = dict(os.environ, SKIP_DOTENV="1")
    with open(log, "w") as f:
        r = subprocess.run(["forge", "test", *args], stdout=f, stderr=subprocess.STDOUT, env=env)
    return r.returncode


def main():
    os.makedirs("runs/plants", exist_ok=True)
    bad = 0
    caught = 0
    for name, path, edits, args in PLANTS:
        with open(path, "rb") as f:
            original = f.read()
        before = hashlib.sha256(original).hexdigest()
        text = original.decode()
        for old, new in edits:
            if text.count(old) != 1:
                print(f"{name}: edit text found {text.count(old)} times, expected 1")
                return 2
            text = text.replace(old, new)
        with open(path, "w") as f:
            f.write(text)
        try:
            rc = forge(args, f"runs/plants/{name}.log")
        finally:
            with open(path, "wb") as f:
                f.write(original)
            shutil.rmtree("cache/invariant/failures", ignore_errors=True)
        after = sha(path)
        red = rc != 0
        restored = after == before
        bad += (not red) + (not restored)
        caught += red
        print(f"{name}\t{path}\t{'red' if red else 'GREEN (not caught)'}\trestored={'yes' if restored else 'NO'}\t{after}")
    rc = forge([], "runs/plants/final-green.log")
    print(f"final full suite after restores: {'green' if rc == 0 else 'RED'}")
    bad += rc != 0
    print(f"plants caught: {caught} of {len(PLANTS)}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())

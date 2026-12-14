// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {DualProofGate, IStuckOracle} from "../src/DualProofGate.sol";
import {GatedPool} from "../src/GatedPool.sol";
import {IProofVerifier} from "../src/IProofVerifier.sol";
import {MockLeg} from "./mocks/MockLeg.sol";

/// @notice Shared setup: a GatedPool behind a two-leg gate. Leg 0 checks the whole statement (SLICE), leg 1 checks
///         one word, the statement digest reduced mod the BLS12-381 scalar field (DIGEST), as a second system would.
abstract contract Base is Test {
    uint256 internal constant BLS_R = 0x73eda753299d7d483339d80809a1d80553bda402fffe5bfeffffffff00000001;
    bytes32 internal constant CIRCUIT = keccak256("model-withdraw");

    struct Policy {
        string name;
        uint64 notice;
        uint64 grace;
        uint8 protectedMask;
        DualProofGate.ProtectedRule protectedRule;
        uint256 instantBudget;
        uint64 stuckAfter;
        uint64 exodusAfter;
    }

    address internal gov = makeAddr("governance");
    GatedPool internal pool;
    DualProofGate internal gate;
    MockLeg internal leg0;
    MockLeg internal leg1;

    uint64 internal constant WINDOW = 1 days;
    uint256 internal constant WINDOW_LIMIT = 25 ether;
    uint64 internal constant REVEAL_DELAY = 1 hours;

    function strictPolicy() internal pure returns (Policy memory) {
        return Policy("removal-only, 7 d notice", 7 days, 30 days, 0, DualProofGate.ProtectedRule.NEVER, 0, 0, 30 days);
    }

    function deploy(Policy memory p) internal {
        leg0 = new MockLeg();
        leg1 = new MockLeg();
        pool = new GatedPool(
            GatedPool.Params({
                window: WINDOW,
                windowLimit: WINDOW_LIMIT,
                instantBudget: p.instantBudget,
                stuckAfter: p.stuckAfter,
                exodusAfter: p.exodusAfter,
                revealDelay: REVEAL_DELAY
            })
        );
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](2);
        legs[0] = DualProofGate.Leg(IProofVerifier(address(leg0)), DualProofGate.Mode.SLICE, 0, 4, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(address(leg1)), DualProofGate.Mode.DIGEST, 0, 0, BLS_R);
        gate = new DualProofGate(
            legs,
            new uint16[2][](0),
            DualProofGate.Config({
                governance: gov,
                notice: p.notice,
                grace: p.grace,
                protectedMask: p.protectedMask,
                protectedRule: p.protectedRule,
                stuckOracle: IStuckOracle(address(pool)),
                circuitId: CIRCUIT,
                statementLength: 4
            })
        );
        pool.bindGate(gate);
    }

    function noteOf(bytes32 secret, uint256 amount) internal pure returns (bytes32) {
        return keccak256(abi.encode(secret, amount));
    }

    function nullifierOf(bytes32 secret) internal pure returns (bytes32) {
        return keccak256(abi.encode(keccak256("nf"), secret));
    }

    function depositNote(bytes32 secret, uint256 amount) internal {
        vm.deal(address(this), amount);
        pool.deposit{value: amount}(noteOf(secret, amount));
    }

    function statementOf(bytes32 r, bytes32 nf, uint256 amount, address to) internal pure returns (bytes32[] memory s) {
        s = new bytes32[](4);
        s[0] = r;
        s[1] = nf;
        s[2] = bytes32(amount);
        s[3] = bytes32(uint256(uint160(to)));
    }

    function proofFor(uint256 legIndex, bytes32[] memory s) internal pure returns (bytes memory) {
        return abi.encode("proof", legIndex, s);
    }

    /// @dev The honest prover of leg `i`: it proves only true statements, so it registers on its own leg.
    function proveOn(uint256 i, bytes32[] memory s) internal returns (bytes memory p) {
        p = proofFor(i, s);
        MockLeg l = i == 0 ? leg0 : leg1;
        l.register(p, gate.legInputs(i, s));
    }

    function proofs(bytes32[] memory s) internal returns (bytes[] memory ps) {
        ps = new bytes[](2);
        ps[0] = proveOn(0, s);
        ps[1] = proveOn(1, s);
    }
}

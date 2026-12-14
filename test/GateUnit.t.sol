// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Base} from "./Base.sol";
import {DualProofGate, IStuckOracle} from "../src/DualProofGate.sol";
import {GatedPool} from "../src/GatedPool.sol";
import {IProofVerifier} from "../src/IProofVerifier.sol";
import {MockLeg} from "./mocks/MockLeg.sol";

contract GateUnitTest is Base {
    bytes32 internal constant SECRET = keccak256("alice");
    address internal alice = makeAddr("alice");

    function setUp() public {
        deploy(strictPolicy());
        depositNote(SECRET, 3 ether);
    }

    function honestStatement() internal view returns (bytes32[] memory) {
        return statementOf(pool.root(), nullifierOf(SECRET), 3 ether, alice);
    }

    function test_honestExitPasses() public {
        bytes32[] memory s = honestStatement();
        pool.provenExit(s, proofs(s));
        assertEq(alice.balance, 3 ether);
    }

    function test_legOneAloneRejected() public {
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = new bytes[](2);
        ps[1] = proveOn(1, s);
        ps[0] = proofFor(0, s);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 0));
        pool.provenExit(s, ps);
    }

    function test_legZeroAloneRejected() public {
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = new bytes[](2);
        ps[0] = proveOn(0, s);
        ps[1] = proofFor(1, s);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
        pool.provenExit(s, ps);
    }

    /// Proofs of two different statements, one per leg, never combine into an admission.
    function test_crossStatementProofsRejected() public {
        bytes32[] memory s = honestStatement();
        bytes32[] memory t = statementOf(pool.root(), nullifierOf(SECRET), 3 ether, makeAddr("mallory"));
        bytes[] memory ps = new bytes[](2);
        ps[0] = proveOn(0, s);
        ps[1] = proveOn(1, t);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 0));
        pool.provenExit(t, ps);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
        pool.provenExit(s, ps);
    }

    function test_digestBindsChain() public {
        bytes32[] memory s = honestStatement();
        bytes32 d = gate.statementDigest(s);
        vm.chainId(block.chainid + 1);
        assertTrue(gate.statementDigest(s) != d);
    }

    function twinGate() internal returns (DualProofGate) {
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](2);
        legs[0] = DualProofGate.Leg(IProofVerifier(address(leg0)), DualProofGate.Mode.SLICE, 0, 4, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(address(leg1)), DualProofGate.Mode.DIGEST, 0, 0, BLS_R);
        return new DualProofGate(
            legs,
            new uint16[2][](0),
            DualProofGate.Config(gov, 7 days, 30 days, 0, DualProofGate.ProtectedRule.NEVER, IStuckOracle(address(pool)), CIRCUIT, 4)
        );
    }

    /// A second gate with the same legs, circuit and chain: a digest-leg proof made for the first never counts on it.
    function test_digestBindsGate() public {
        bytes32[] memory s = honestStatement();
        DualProofGate twin = twinGate();
        assertTrue(twin.statementDigest(s) != gate.statementDigest(s));
        bytes[] memory ps = proofs(s);
        gate.check(s, ps, 3);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
        twin.check(s, ps, 3);
    }

    /// The digest and the digest leg's word, recomputed outside the gate, for a statement whose digest is at least r.
    function test_digestWordIsReducedModR() public view {
        bytes32[] memory s = honestStatement();
        uint256 d;
        for (uint256 i;; ++i) {
            s[3] = bytes32(i);
            d = uint256(keccak256(abi.encode(gate.DOMAIN(), block.chainid, address(gate), CIRCUIT, s)));
            if (d >= BLS_R) break;
        }
        assertEq(uint256(gate.statementDigest(s)), d);
        bytes32[] memory w = gate.legInputs(1, s);
        assertEq(w.length, 1);
        assertEq(uint256(w[0]), d % BLS_R);
    }

    function test_checkRefusesEmptyRequiredSet() public {
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = proofs(s);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegDisabled.selector, 0));
        gate.check(s, ps, 0);
        vm.prank(gov);
        gate.scheduleRemoval(1);
        vm.warp(block.timestamp + 7 days);
        gate.executeRemoval();
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegDisabled.selector, 2));
        gate.check(s, ps, 2);
    }

    function test_statementLengthChecked() public {
        bytes32[] memory s = new bytes32[](5);
        bytes32[] memory h = honestStatement();
        for (uint256 i; i < 4; ++i) s[i] = h[i];
        s[4] = bytes32(uint256(1));
        bytes[] memory ps = proofs(s);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.StatementLength.selector, 5, 4));
        gate.check(s, ps, 3);
    }

    /// Both legs accept, yet the pool refuses a root it never produced.
    function test_poolRefusesUnknownRoot() public {
        bytes32[] memory s = statementOf(keccak256("no such root"), nullifierOf(SECRET), 3 ether, alice);
        bytes[] memory ps = proofs(s);
        gate.check(s, ps, 3);
        vm.expectRevert(GatedPool.UnknownRoot.selector);
        pool.provenExit(s, ps);
    }

    function test_revertingLegCountsAsRejection() public {
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = proofs(s);
        leg1.setFault(MockLeg.Fault.REVERT);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
        pool.provenExit(s, ps);
    }

    function test_oddReturnWordCountsAsRejection() public {
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = proofs(s);
        leg0.setFault(MockLeg.Fault.ODD);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 0));
        pool.provenExit(s, ps);
    }

    function test_noAddFunctionExists() public {
        (bool ok,) = address(gate).call(abi.encodeWithSignature("addLeg(address)", address(leg0)));
        assertFalse(ok);
        assertEq(gate.legCount(), 2);
        assertEq(gate.enabledMask(), 3);
    }

    function test_removalNeedsGovernance() public {
        vm.expectRevert(DualProofGate.NotGovernance.selector);
        gate.scheduleRemoval(1);
    }

    function test_cancelNeedsGovernance() public {
        vm.prank(gov);
        gate.scheduleRemoval(1);
        vm.expectRevert(DualProofGate.NotGovernance.selector);
        gate.cancelRemoval();
        assertEq(gate.pendingLeg(), 1);
    }

    function test_removalWaitsForNotice() public {
        vm.prank(gov);
        gate.scheduleRemoval(1);
        vm.warp(block.timestamp + 7 days - 1);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.NoticeRunning.selector, uint64(1 + 7 days)));
        gate.executeRemoval();
        vm.warp(block.timestamp + 1);
        gate.executeRemoval();
        assertEq(gate.enabledMask(), 1);
    }

    function test_removalLapsesAfterGrace() public {
        vm.prank(gov);
        gate.scheduleRemoval(1);
        vm.warp(block.timestamp + 37 days + 1);
        vm.expectRevert();
        gate.executeRemoval();
        assertEq(gate.enabledMask(), 3);
    }

    function test_cancelStopsRemoval() public {
        vm.startPrank(gov);
        gate.scheduleRemoval(1);
        gate.cancelRemoval();
        vm.stopPrank();
        vm.warp(block.timestamp + 8 days);
        vm.expectRevert(DualProofGate.NoRemovalPending.selector);
        gate.executeRemoval();
    }

    function test_lastLegStays() public {
        vm.prank(gov);
        gate.scheduleRemoval(1);
        vm.warp(block.timestamp + 7 days);
        gate.executeRemoval();
        vm.prank(gov);
        vm.expectRevert(DualProofGate.LastLeg.selector);
        gate.scheduleRemoval(0);
    }

    function test_afterRemovalOneLegSuffices() public {
        vm.prank(gov);
        gate.scheduleRemoval(1);
        vm.warp(block.timestamp + 7 days);
        gate.executeRemoval();
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = new bytes[](2);
        ps[0] = proveOn(0, s);
        pool.provenExit(s, ps);
        assertEq(alice.balance, 3 ether);
    }

    function test_linksMustHold() public {
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](2);
        legs[0] = DualProofGate.Leg(IProofVerifier(address(leg0)), DualProofGate.Mode.SLICE, 0, 2, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(address(leg1)), DualProofGate.Mode.SLICE, 2, 2, 0);
        uint16[2][] memory links = new uint16[2][](1);
        links[0] = [uint16(1), uint16(3)];
        DualProofGate g = new DualProofGate(
            legs,
            links,
            DualProofGate.Config(gov, 1 days, 1 days, 0, DualProofGate.ProtectedRule.NEVER, IStuckOracle(address(0)), CIRCUIT, 4)
        );
        leg0.setFault(MockLeg.Fault.FORGE);
        leg1.setFault(MockLeg.Fault.FORGE);
        bytes32[] memory s = statementOf(bytes32(uint256(1)), bytes32(uint256(7)), 2, address(7));
        g.check(s, new bytes[](2), 3);
        s[3] = bytes32(uint256(8));
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LinkBroken.selector, 1, 3));
        g.check(s, new bytes[](2), 3);
    }

    function test_constructorRefusesBadConfig() public {
        DualProofGate.Leg[] memory one = new DualProofGate.Leg[](1);
        one[0] = DualProofGate.Leg(IProofVerifier(address(leg0)), DualProofGate.Mode.SLICE, 0, 4, 0);
        DualProofGate.Config memory c =
            DualProofGate.Config(gov, 1 days, 1 days, 0, DualProofGate.ProtectedRule.NEVER, IStuckOracle(address(0)), CIRCUIT, 4);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.BadConfig.selector, "leg count"));
        new DualProofGate(one, new uint16[2][](0), c);
        DualProofGate.Leg[] memory dup = new DualProofGate.Leg[](2);
        dup[0] = one[0];
        dup[1] = one[0];
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.BadConfig.selector, "duplicate verifier"));
        new DualProofGate(dup, new uint16[2][](0), c);
        DualProofGate.Leg[] memory eoa = new DualProofGate.Leg[](2);
        eoa[0] = one[0];
        eoa[1] = DualProofGate.Leg(IProofVerifier(makeAddr("eoa")), DualProofGate.Mode.SLICE, 0, 4, 0);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.BadConfig.selector, "verifier code"));
        new DualProofGate(eoa, new uint16[2][](0), c);
        DualProofGate.Leg[] memory wide = new DualProofGate.Leg[](2);
        wide[0] = one[0];
        wide[1] = DualProofGate.Leg(IProofVerifier(address(leg1)), DualProofGate.Mode.SLICE, 2, 3, 0);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.BadConfig.selector, "slice"));
        new DualProofGate(wide, new uint16[2][](0), c);
    }

    function test_protectedNeverRemovable() public {
        Policy memory p = strictPolicy();
        p.protectedMask = 1;
        deploy(p);
        vm.prank(gov);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.ProtectedLeg.selector, 0));
        gate.scheduleRemoval(0);
    }

    function test_protectedRemovableOnlyWhenStuck() public {
        Policy memory p = strictPolicy();
        p.protectedMask = 1;
        p.protectedRule = DualProofGate.ProtectedRule.WHEN_STUCK;
        p.stuckAfter = 8 days;
        deploy(p);
        vm.prank(gov);
        gate.scheduleRemoval(0);
        vm.warp(block.timestamp + 7 days);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.ProtectedLeg.selector, 0));
        gate.executeRemoval();
        pool.requestExit();
        vm.warp(block.timestamp + 8 days);
        gate.executeRemoval();
        assertEq(gate.enabledMask(), 2);
    }

    function test_exodusNeedsNoVerifier() public {
        leg0.setFault(MockLeg.Fault.REVERT);
        leg1.setFault(MockLeg.Fault.REVERT);
        pool.requestExit();
        vm.warp(block.timestamp + 30 days);
        pool.startExodus();
        pool.commitExodus(keccak256(abi.encode(SECRET, alice)));
        vm.warp(block.timestamp + 1 hours);
        pool.exodusExit(SECRET, 3 ether, alice);
        assertEq(alice.balance, 3 ether);
        vm.expectRevert(GatedPool.Spent.selector);
        pool.exodusExit(SECRET, 3 ether, alice);
    }

    function test_provenExitStopsInExodus() public {
        bytes32[] memory s = honestStatement();
        bytes[] memory ps = proofs(s);
        pool.requestExit();
        vm.warp(block.timestamp + 30 days);
        pool.startExodus();
        vm.expectRevert(GatedPool.ExodusOn.selector);
        pool.provenExit(s, ps);
    }

    /// The exodus pays only a deposited note: an invented secret, or a real one with a larger amount, is refused.
    function test_exodusRefusesUnknownNote() public {
        depositNote(keccak256("float"), 50 ether);
        pool.requestExit();
        vm.warp(block.timestamp + 30 days);
        pool.startExodus();
        bytes32 fake = keccak256("never deposited");
        pool.commitExodus(keccak256(abi.encode(fake, alice)));
        pool.commitExodus(keccak256(abi.encode(SECRET, alice)));
        vm.warp(block.timestamp + 1 hours);
        vm.expectRevert(GatedPool.UnknownNote.selector);
        pool.exodusExit(fake, 3 ether, alice);
        vm.expectRevert(GatedPool.UnknownNote.selector);
        pool.exodusExit(SECRET, 4 ether, alice);
        assertEq(alice.balance, 0);
    }

    function test_exodusRevealWaitsForCommit() public {
        pool.requestExit();
        vm.warp(block.timestamp + 30 days);
        pool.startExodus();
        vm.expectRevert(GatedPool.NoCommit.selector);
        pool.exodusExit(SECRET, 3 ether, alice);
        pool.commitExodus(keccak256(abi.encode(SECRET, alice)));
        vm.expectRevert(GatedPool.RevealTooSoon.selector);
        pool.exodusExit(SECRET, 3 ether, alice);
    }

    function test_outflowMeterHolds() public {
        depositNote(keccak256("big"), 30 ether);
        bytes32[] memory s = statementOf(pool.root(), nullifierOf(keccak256("big")), 30 ether, alice);
        bytes[] memory ps = proofs(s);
        vm.expectRevert(abi.encodeWithSelector(GatedPool.OutflowLimit.selector, 0, 30 ether, WINDOW_LIMIT));
        pool.provenExit(s, ps);
    }
}

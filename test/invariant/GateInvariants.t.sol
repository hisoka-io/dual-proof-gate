// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Base} from "../Base.sol";
import {GateHandler} from "./GateHandler.sol";
import {IProofVerifier} from "../../src/IProofVerifier.sol";

/// @notice The properties, checked after every call of a random sequence:
///         - soundness: while two legs are enabled, no statement that no note backs is admitted (strict rule), or at
///           most the instant budget of them per window (throttle rule, adversary on the primary leg);
///         - governance: the enabled set only shrinks, never empties, the leg addresses never change, and every
///           removal lands inside [schedule + notice, schedule + notice + grace], and only governance cancels one;
///         - accounting: the pool's ETH equals deposits minus payouts, proven outflow per window stays under the
///           meter, no nullifier pays twice (proven or exodus, in any order), the exodus pays only deposited notes,
///           and no proven exit lands once the exodus has started.
abstract contract GateInvariants is Base {
    GateHandler internal h;
    address internal v0;
    address internal v1;

    function policy() internal pure virtual returns (Policy memory);
    function forged() internal pure virtual returns (uint256);

    function tag() internal view returns (string memory) {
        return pool.instantBudget() == 0 ? "strict" : "throttle";
    }

    function setUp() public {
        deploy(policy());
        h = new GateHandler(pool, gate, leg0, leg1, gov, forged());
        v0 = address(gate.legVerifier(0));
        v1 = address(gate.legVerifier(1));
        vm.deal(address(this), 1000 ether);
        pool.deposit{value: 1000 ether}(keccak256("float"));
        targetContract(address(h));
    }

    function invariant_soundWhileTwoLegs() public view {
        uint256 budget = pool.instantBudget();
        if (budget == 0 || forged() != 0) {
            assertEq(h.falseAdmitsTwoLegs(), 0, "a false statement passed two enabled legs");
        } else {
            assertLe(h.forgedOutTwoLegsMaxWindow(), budget, "forged outflow above the instant budget");
        }
    }

    function invariant_enabledOnlyShrinks() public view {
        assertEq(h.maskGrew(), 0, "enabled set grew");
        assertTrue(gate.enabledMask() != 0, "no leg left");
        assertEq(gate.enabledMask() & ~uint8(3), 0, "unknown leg bit");
        assertEq(address(gate.legVerifier(0)), v0);
        assertEq(address(gate.legVerifier(1)), v1);
        assertEq(gate.legCount(), 2);
    }

    function invariant_removalsRespectNotice() public view {
        assertEq(h.removalsEarly(), 0, "removal before notice");
        assertEq(h.removalsLate(), 0, "removal after grace");
        assertEq(h.outsiderCancels(), 0, "removal cancelled by someone other than governance");
    }

    function invariant_accounting() public view {
        assertEq(address(pool).balance, pool.totalIn() - pool.totalOut(), "balance drift");
        assertLe(h.provenOutMaxWindow(), pool.windowLimit(), "meter exceeded");
        assertEq(h.doublePays(), 0, "nullifier paid twice");
        assertEq(h.provenAfterExodus(), 0, "proven exit during exodus");
        assertEq(h.exodusFalsePays(), 0, "exodus paid a note that was never deposited");
    }

    /// Writes how far each run got (honest admits, forged attempts, false admits, removals, exodus exits, exodus
    /// re-spend and forged-note attempts, outsider cancels while a removal is pending), so the
    /// suite's reach is on record next to its verdict.
    function afterInvariant() public {
        string memory line = string.concat(
            vm.toString(h.honestAdmits()), "\t", vm.toString(h.forgedAttempts()), "\t",
            vm.toString(h.falseAdmitsTwoLegs()), "\t", vm.toString(h.falseAdmitsOneLeg()), "\t",
            vm.toString(h.removalsDone()), "\t", vm.toString(h.exodusExits()), "\t",
            vm.toString(h.forgedOutTwoLegsMaxWindow()), "\t", vm.toString(h.exodusRespendTries()), "\t",
            vm.toString(h.exodusForgeTries()), "\t", vm.toString(h.outsiderCancelTries())
        );
        vm.writeLine(string.concat("runs/reach-", tag(), "-forged", vm.toString(forged()), ".tsv"), line);
    }
}

contract StrictForgedLeg0 is GateInvariants {
    function policy() internal pure override returns (Policy memory) {
        return strictPolicy();
    }

    function forged() internal pure override returns (uint256) {
        return 0;
    }
}

contract StrictForgedLeg1 is GateInvariants {
    function policy() internal pure override returns (Policy memory) {
        return strictPolicy();
    }

    function forged() internal pure override returns (uint256) {
        return 1;
    }
}

contract ThrottleForgedLeg0 is GateInvariants {
    function policy() internal pure override returns (Policy memory p) {
        p = strictPolicy();
        p.name = "throttle, T = 5 ether";
        p.instantBudget = 5 ether;
        p.exodusAfter = 0;
    }

    function forged() internal pure override returns (uint256) {
        return 0;
    }
}

contract ThrottleForgedLeg1 is GateInvariants {
    function policy() internal pure override returns (Policy memory p) {
        p = strictPolicy();
        p.name = "throttle, T = 5 ether";
        p.instantBudget = 5 ether;
        p.exodusAfter = 0;
    }

    function forged() internal pure override returns (uint256) {
        return 1;
    }
}

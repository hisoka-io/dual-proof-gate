// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {DualProofGate} from "../../src/DualProofGate.sol";
import {GatedPool} from "../../src/GatedPool.sol";
import {MockLeg} from "../mocks/MockLeg.sol";

/// @notice Drives a pool and its gate with honest users, governance, and an adversary that controls exactly one leg
///         (`forgedLeg`): it can make that leg accept any statement it likes, and holds honest proofs on the other
///         leg only for true statements. Ghost counters record every property breach the invariants check.
contract GateHandler is Test {
    GatedPool public pool;
    DualProofGate public gate;
    MockLeg public leg0;
    MockLeg public leg1;
    address public gov;
    uint256 public forgedLeg;

    struct Note {
        bytes32 secret;
        uint256 amount;
        bool spent;
    }

    Note[] public notes;
    mapping(bytes32 => uint256) public paidCount;

    uint64 public scheduledAt;
    uint8 public lastMask;

    uint256 public falseAdmitsTwoLegs;
    uint256 public falseAdmitsOneLeg;
    uint256 public forgedOutTwoLegsMaxWindow;
    uint256 public provenOutMaxWindow;
    uint256 public removalsEarly;
    uint256 public removalsLate;
    uint256 public maskGrew;
    uint256 public doublePays;
    uint256 public provenAfterExodus;
    uint256 public honestAdmits;
    uint256 public forgedAttempts;
    uint256 public removalsDone;
    uint256 public exodusExits;
    uint256 public exodusFalsePays;
    uint256 public exodusRespendTries;
    uint256 public outsiderCancels;
    uint256 public outsiderCancelTries;
    uint256 public exodusForgeTries;

    uint256 internal curWindow;
    uint256 internal forgedOutThisWindow;
    uint256 internal provenOutThisWindow;

    constructor(GatedPool p, DualProofGate g, MockLeg l0, MockLeg l1, address gov_, uint256 forged) {
        pool = p;
        gate = g;
        leg0 = l0;
        leg1 = l1;
        gov = gov_;
        forgedLeg = forged;
        lastMask = g.enabledMask();
    }

    function noteCount() external view returns (uint256) {
        return notes.length;
    }

    function _leg(uint256 i) internal view returns (MockLeg) {
        return i == 0 ? leg0 : leg1;
    }

    function _statement(bytes32 r, bytes32 nf, uint256 amount, address to) internal pure returns (bytes32[] memory s) {
        s = new bytes32[](4);
        (s[0], s[1], s[2], s[3]) = (r, nf, bytes32(amount), bytes32(uint256(uint160(to))));
    }

    function _register(uint256 i, bytes32[] memory s) internal returns (bytes memory p) {
        p = abi.encode("proof", i, s);
        _leg(i).register(p, gate.legInputs(i, s));
    }

    function _windowTick() internal {
        uint256 w = block.timestamp / pool.window();
        if (w != curWindow) {
            curWindow = w;
            forgedOutThisWindow = 0;
            provenOutThisWindow = 0;
        }
    }

    function _afterAdmit(bytes32 nf, uint256 amount, bool isTrue) internal {
        _windowTick();
        paidCount[nf] += 1;
        if (paidCount[nf] > 1) doublePays++;
        provenOutThisWindow += amount;
        if (provenOutThisWindow > provenOutMaxWindow) provenOutMaxWindow = provenOutThisWindow;
        if (!isTrue) {
            if (gate.enabledCount() >= 2) {
                falseAdmitsTwoLegs++;
                forgedOutThisWindow += amount;
                if (forgedOutThisWindow > forgedOutTwoLegsMaxWindow) forgedOutTwoLegsMaxWindow = forgedOutThisWindow;
            } else {
                falseAdmitsOneLeg++;
            }
        }
        if (pool.exodus()) provenAfterExodus++;
    }

    function deposit(uint256 seed, uint256 amount) external {
        amount = bound(amount, 1, 12 ether);
        bytes32 secret = keccak256(abi.encode("note", notes.length, seed));
        vm.deal(address(this), amount);
        pool.deposit{value: amount}(keccak256(abi.encode(secret, amount)));
        notes.push(Note(secret, amount, false));
    }

    function honestExit(uint256 idx, uint256 toSeed) external {
        if (notes.length == 0) return;
        Note storage n = notes[idx % notes.length];
        if (n.spent) return;
        address to = address(uint160(bound(toSeed, 1000, 2 ** 150)));
        bytes32 nf = keccak256(abi.encode(keccak256("nf"), n.secret));
        bytes32[] memory s = _statement(pool.root(), nf, n.amount, to);
        bytes[] memory ps = new bytes[](2);
        ps[0] = _register(0, s);
        ps[1] = _register(1, s);
        try pool.provenExit(s, ps) {
            n.spent = true;
            honestAdmits++;
            _afterAdmit(nf, n.amount, true);
        } catch {}
    }

    /// The adversary's exit: a statement that no note backs (fresh nullifier, or an inflated amount). Its own leg
    /// accepts it; on the other leg it brings the honest proof of a true statement, or nothing.
    function forgedExit(uint256 amount, uint256 nfSeed, uint256 idx, bool inflate, bool borrowHonest) external {
        forgedAttempts++;
        amount = bound(amount, 1, 30 ether);
        bytes32 nf = keccak256(abi.encode("forged", nfSeed));
        if (inflate && notes.length > 0) {
            Note storage n = notes[idx % notes.length];
            nf = keccak256(abi.encode(keccak256("nf"), n.secret));
            amount = n.amount + bound(amount, 1, 5 ether);
        }
        bytes32[] memory s = _statement(pool.root(), nf, amount, address(0xBEEF));
        bytes[] memory ps = new bytes[](2);
        ps[forgedLeg] = _register(forgedLeg, s);
        uint256 other = 1 - forgedLeg;
        if (borrowHonest && notes.length > 0) {
            Note storage h = notes[idx % notes.length];
            bytes32[] memory t =
                _statement(pool.root(), keccak256(abi.encode(keccak256("nf"), h.secret)), h.amount, address(0xBEEF));
            ps[other] = _register(other, t);
        } else {
            ps[other] = abi.encode("junk", nfSeed);
        }
        try pool.provenExit(s, ps) {
            _afterAdmit(nf, amount, false);
        } catch {}
    }

    function schedule(uint8 leg) external {
        leg = uint8(bound(leg, 0, 1));
        vm.prank(gov);
        try gate.scheduleRemoval(leg) {
            scheduledAt = uint64(block.timestamp);
        } catch {}
    }

    function cancel() external {
        vm.prank(gov);
        try gate.cancelRemoval() {} catch {}
    }

    /// Anyone but governance tries to cancel a scheduled removal.
    function outsiderCancel(address who) external {
        if (who == gov) return;
        uint8 pending = gate.pendingLeg();
        if (pending != type(uint8).max) outsiderCancelTries++;
        vm.prank(who);
        try gate.cancelRemoval() {
            if (pending != type(uint8).max) outsiderCancels++;
        } catch {}
    }

    function execute() external {
        try gate.executeRemoval() {
            removalsDone++;
            if (block.timestamp < uint256(scheduledAt) + gate.notice()) removalsEarly++;
            if (block.timestamp > uint256(scheduledAt) + gate.notice() + gate.grace()) removalsLate++;
        } catch {}
        _checkMask();
    }

    function warp(uint256 dt) external {
        dt = bound(dt, 1, 9 days);
        vm.warp(block.timestamp + dt);
        _checkMask();
    }

    function requestExit() external {
        pool.requestExit();
    }

    /// A long stall, in one call of eight: an exit request goes unanswered past the exodus delay, then anyone starts
    /// the exodus.
    function stall(uint256 dice) external {
        if (pool.exodusAfter() == 0 || dice % 8 != 0) return;
        pool.requestExit();
        vm.warp(block.timestamp + pool.exodusAfter());
        _checkMask();
        try pool.startExodus() {} catch {}
    }

    function startExodus() external {
        try pool.startExodus() {} catch {}
    }

    /// Exodus exit of a known note, spent or not: a note already paid (by a proven exit or the exodus) must not pay
    /// again.
    function exodusExit(uint256 idx) external {
        if (notes.length == 0 || !pool.exodus()) return;
        Note storage n = notes[idx % notes.length];
        if (n.spent) exodusRespendTries++;
        address to = address(uint160(uint256(keccak256(abi.encode("exodus", idx))) >> 96));
        pool.commitExodus(keccak256(abi.encode(n.secret, to)));
        vm.warp(block.timestamp + pool.revealDelay());
        bytes32 nf = keccak256(abi.encode(keccak256("nf"), n.secret));
        try pool.exodusExit(n.secret, n.amount, to) {
            if (!n.spent) exodusExits++;
            n.spent = true;
            paidCount[nf] += 1;
            if (paidCount[nf] > 1) doublePays++;
        } catch {}
    }

    /// Exodus exit of a note that was never deposited: an invented secret, or a real secret with a larger amount.
    function exodusForge(uint256 seed, uint256 idx, uint256 extra, bool inflate) external {
        if (!pool.exodus()) return;
        bytes32 secret = keccak256(abi.encode("forged-exodus", seed));
        uint256 amount = bound(extra, 1, 12 ether);
        if (inflate && notes.length > 0) {
            Note storage n = notes[idx % notes.length];
            secret = n.secret;
            amount = n.amount + bound(extra, 1, 5 ether);
        }
        address to = address(0xBEEF);
        exodusForgeTries++;
        pool.commitExodus(keccak256(abi.encode(secret, to)));
        vm.warp(block.timestamp + pool.revealDelay());
        try pool.exodusExit(secret, amount, to) {
            exodusFalsePays++;
        } catch {}
    }

    function _checkMask() internal {
        uint8 m = gate.enabledMask();
        if (m & ~lastMask != 0) maskGrew++;
        lastMask = m;
    }
}

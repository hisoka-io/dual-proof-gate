// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Base} from "./Base.sol";
import {DualProofGate} from "../src/DualProofGate.sol";
import {GatedPool} from "../src/GatedPool.sol";
import {MockLeg} from "./mocks/MockLeg.sol";

/// @notice The liveness-rule matrix, measured in code. Each policy is one gate and pool configuration; each scenario
///         breaks one leg from time 0. Pool: 100 ether in ten 1-ether notes and nine 10-ether notes; window 1 day;
///         meter 25 ether per window. Governance asks for the faulty leg's removal at time 0 and the users request
///         an exit at time 0; then, hour by hour, anyone carries out what the contracts allow.
///         Columns: hours until a 10-ether note leaves (by a proven exit or the exodus), honest ether out in the
///         fault's first window (1-ether notes, one after another), forged ether out in the first window (a forger of
///         the broken leg, statements no note backs).
contract LivenessMatrixTest is Base {
    enum Scenario {
        COMPLETENESS_0,
        COMPLETENESS_1,
        SOUNDNESS_0,
        SOUNDNESS_1
    }

    uint256 internal constant HORIZON_HOURS = 60 * 24;
    uint256 internal constant NEVER = type(uint256).max;
    /// Restore time is not a property of a soundness fault: nothing halts, so the cell is written as "n/a".
    uint256 internal constant NA = type(uint256).max - 1;

    bytes32[] internal small;
    bytes32[] internal big;

    function policies() internal pure returns (Policy[6] memory ps) {
        ps[0] = strictPolicy();
        ps[1] = Policy("tacit-like, protected leg 0, exodus", 7 days, 30 days, 1, DualProofGate.ProtectedRule.NEVER, 0, 0, 30 days);
        ps[2] = Policy("tacit-like, leg 0 drops when stuck 8 d", 7 days, 30 days, 1, DualProofGate.ProtectedRule.WHEN_STUCK, 0, 8 days, 30 days);
        ps[3] = Policy("zksync-like, leg 0 required, no delay", 0, 365 days, 1, DualProofGate.ProtectedRule.NEVER, 0, 0, 0);
        ps[4] = Policy("howl-like, T = P/20, 7 d delay", 7 days, 30 days, 0, DualProofGate.ProtectedRule.NEVER, 5 ether, 0, 0);
        ps[5] = Policy("howl-like, T = 2%, 1 h delay", 1 hours, 30 days, 0, DualProofGate.ProtectedRule.NEVER, 2 ether, 0, 0);
    }

    function setUpPool(Policy memory p) internal {
        deploy(p);
        delete small;
        delete big;
        for (uint256 i; i < 10; ++i) {
            bytes32 s = keccak256(abi.encode("small", i));
            depositNote(s, 1 ether);
            small.push(s);
        }
        for (uint256 i; i < 9; ++i) {
            bytes32 s = keccak256(abi.encode("big", i));
            depositNote(s, 10 ether);
            big.push(s);
        }
    }

    function legOf(uint256 i) internal view returns (MockLeg) {
        return i == 0 ? leg0 : leg1;
    }

    function tryProvenExit(bytes32 secret, uint256 amount, address to) internal returns (bool ok) {
        bytes32[] memory s = statementOf(pool.root(), nullifierOf(secret), amount, to);
        bytes[] memory ps = proofs(s);
        try pool.provenExit(s, ps) {
            ok = true;
        } catch {}
    }

    function tryForgedExit(uint256 legIndex, uint256 amount, uint256 nonce) internal returns (bool ok) {
        bytes32[] memory s = statementOf(pool.root(), keccak256(abi.encode("forged", nonce)), amount, address(0xBEEF));
        bytes[] memory ps = new bytes[](2);
        ps[legIndex] = abi.encode("forged", nonce);
        ps[1 - legIndex] = abi.encode("junk", nonce);
        try pool.provenExit(s, ps) {
            ok = true;
        } catch {}
    }

    /// Hours until the first 10-ether note leaves, or NEVER within the horizon.
    function restoreHours(uint256 faulty) internal returns (uint256) {
        vm.prank(gov);
        try gate.scheduleRemoval(uint8(faulty)) {} catch {}
        pool.requestExit();
        address to = makeAddr("bigOwner");
        bool committed;
        for (uint256 h; h <= HORIZON_HOURS; ++h) {
            if (gate.pendingLeg() == type(uint8).max && gate.enabledMask() & (1 << faulty) != 0) {
                vm.prank(gov);
                try gate.scheduleRemoval(uint8(faulty)) {} catch {}
            }
            try gate.executeRemoval() {} catch {}
            if (tryProvenExit(big[0], 10 ether, to)) return h;
            if (!pool.exodus()) {
                try pool.startExodus() {} catch {}
            }
            if (pool.exodus()) {
                if (!committed) {
                    pool.commitExodus(keccak256(abi.encode(big[0], to)));
                    committed = true;
                }
                try pool.exodusExit(big[0], 10 ether, to) {
                    return h;
                } catch {}
            }
            vm.warp(block.timestamp + 1 hours);
        }
        return NEVER;
    }

    function honestFirstWindow() internal returns (uint256 out) {
        for (uint256 i; i < small.length; ++i) {
            if (tryProvenExit(small[i], 1 ether, makeAddr(string(abi.encode("smallOwner", i))))) out += 1 ether;
        }
    }

    function forgedFirstWindow(uint256 legIndex) internal returns (uint256 out) {
        uint256[4] memory sizes = [uint256(10 ether), 5 ether, 2 ether, 1 ether];
        uint256 nonce;
        for (uint256 k; k < sizes.length; ++k) {
            for (uint256 j; j < 30; ++j) {
                if (!tryForgedExit(legIndex, sizes[k], ++nonce)) break;
                out += sizes[k];
            }
        }
    }

    function measure(Policy memory p, Scenario sc) internal returns (uint256 restore, uint256 honest, uint256 forged) {
        setUpPool(p);
        uint256 snap = vm.snapshotState();
        if (sc == Scenario.COMPLETENESS_0 || sc == Scenario.COMPLETENESS_1) {
            uint256 faulty = sc == Scenario.COMPLETENESS_0 ? 0 : 1;
            legOf(faulty).setFault(MockLeg.Fault.REFUSE);
            honest = honestFirstWindow();
            vm.revertToState(snap);
            legOf(faulty).setFault(MockLeg.Fault.REFUSE);
            restore = restoreHours(faulty);
        } else {
            uint256 broken = sc == Scenario.SOUNDNESS_0 ? 0 : 1;
            legOf(broken).setFault(MockLeg.Fault.FORGE);
            forged = forgedFirstWindow(broken);
            honest = honestFirstWindow();
            restore = NA;
        }
    }

    function fmt(uint256 hrs) internal pure returns (string memory) {
        if (hrs == NA) return "n/a";
        return hrs == NEVER ? "none within 60 d" : vm.toString(hrs);
    }

    /// Expected cells, hours and ether per window. Each one follows from the policy's parameters:
    /// removal at the notice (168 h, or 1 h), the protected leg 0 at the exodus (720 h) or at the stuck time
    /// (192 h), and the instant budget T as the only throughput under a leg-1 fault or a leg-0 forger.
    function test_livenessMatrix() public {
        Policy[6] memory ps = policies();
        uint256[4][6] memory wantRestore = [
            [uint256(168), 168, NA, NA],
            [uint256(721), 168, NA, NA],
            [uint256(192), 168, NA, NA],
            [NEVER, 0, NA, NA],
            [uint256(168), 168, NA, NA],
            [uint256(1), 1, NA, NA]
        ];
        uint256[4][6] memory wantHonest = [
            [uint256(0), 0, 10 ether, 10 ether],
            [uint256(0), 0, 10 ether, 10 ether],
            [uint256(0), 0, 10 ether, 10 ether],
            [uint256(0), 0, 10 ether, 10 ether],
            [uint256(0), 5 ether, 10 ether, 10 ether],
            [uint256(0), 2 ether, 10 ether, 10 ether]
        ];
        uint256[4][6] memory wantForged = [
            [uint256(0), 0, 0, 0],
            [uint256(0), 0, 0, 0],
            [uint256(0), 0, 0, 0],
            [uint256(0), 0, 0, 0],
            [uint256(0), 0, 5 ether, 0],
            [uint256(0), 0, 2 ether, 0]
        ];
        string[4] memory names = ["leg 0 refuses honest proofs", "leg 1 refuses honest proofs", "leg 0 accepts forgeries", "leg 1 accepts forgeries"];
        string memory path = "runs/liveness-matrix.tsv";
        vm.writeFile(path, "policy\tscenario\trestore_hours\thonest_wei_first_window\tforged_wei_first_window\n");
        for (uint256 i; i < ps.length; ++i) {
            for (uint256 s; s < 4; ++s) {
                (uint256 r, uint256 hn, uint256 fg) = measure(ps[i], Scenario(s));
                vm.writeLine(
                    path,
                    string.concat(ps[i].name, "\t", names[s], "\t", fmt(r), "\t", vm.toString(hn), "\t", vm.toString(fg))
                );
                assertEq(r, wantRestore[i][s], string.concat(ps[i].name, " / ", names[s], ": restore"));
                assertEq(hn, wantHonest[i][s], string.concat(ps[i].name, " / ", names[s], ": honest"));
                assertEq(fg, wantForged[i][s], string.concat(ps[i].name, " / ", names[s], ": forged"));
            }
        }
    }

    /// With no governance at all, a leg that refuses every honest proof (by returning false or by reverting) never
    /// locks a note under a policy with an exodus: every note leaves by `exodusAfter` plus the reveal delay.
    function testFuzz_noLockWithoutGovernance(uint8 policyIndex, bool faultyLeg1, bool reverts, uint256 noteSeed)
        public
    {
        Policy[6] memory ps = policies();
        Policy memory p = ps[bound(policyIndex, 0, 2)];
        setUpPool(p);
        MockLeg l = faultyLeg1 ? leg1 : leg0;
        l.setFault(reverts ? MockLeg.Fault.REVERT : MockLeg.Fault.REFUSE);
        uint256 k = bound(noteSeed, 0, big.length - 1);
        uint256 start = block.timestamp;
        pool.requestExit();
        address to = makeAddr("owner");
        assertFalse(tryProvenExit(big[k], 10 ether, to));
        vm.warp(start + p.exodusAfter);
        pool.startExodus();
        pool.commitExodus(keccak256(abi.encode(big[k], to)));
        vm.warp(block.timestamp + REVEAL_DELAY);
        pool.exodusExit(big[k], 10 ether, to);
        assertEq(to.balance, 10 ether);
        assertLe(block.timestamp - start, p.exodusAfter + REVEAL_DELAY);
    }

    /// With no governance at all, under the throttle rule, a leg-1 fault never stops notes at or under the instant
    /// budget: each window pays up to T of them.
    function testFuzz_throttleKeepsPayingWithoutGovernance(bool reverts, uint8 windows) public {
        Policy[6] memory ps = policies();
        Policy memory p = ps[4];
        setUpPool(p);
        leg1.setFault(reverts ? MockLeg.Fault.REVERT : MockLeg.Fault.REFUSE);
        uint256 w = bound(windows, 1, 2);
        uint256 paid;
        for (uint256 i; i < w; ++i) {
            for (uint256 j; j < 5; ++j) {
                uint256 idx = i * 5 + j;
                assertTrue(tryProvenExit(small[idx], 1 ether, makeAddr(string(abi.encode("o", idx)))));
                paid += 1 ether;
            }
            if (i == 0) assertFalse(tryProvenExit(small[5], 1 ether, makeAddr("next")));
            vm.warp(block.timestamp + WINDOW);
        }
        assertEq(paid, w * p.instantBudget);
    }
}

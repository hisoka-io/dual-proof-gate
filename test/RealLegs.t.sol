// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {DualProofGate, IStuckOracle} from "../src/DualProofGate.sol";
import {IProofVerifier} from "../src/IProofVerifier.sol";
import {WithdrawVerifier as Groth16WithdrawVerifier} from "../fixtures/legs/groth16-withdraw/WithdrawVerifier.sol";

/// @notice The gate over real verifiers of Howl's withdraw statement (hisoka-io/darkpool at b17ae056):
///         - UltraHonk: Howl's withdraw verifier, the bb 5.3.0 `--optimized` output for Howl's withdraw at b17ae056
///           (VK_HASH 0x07a1...0ae5, equal to Howl's golden file at that commit), with a proof of the same witness the
///           WHIR leg proves;
///         - Spartan + WHIR: the staged verify-and-record flow of howl-whir-evm, created and run here from its own
///           export (openings contract, staged verifier, open, three matrix stages), then read as a one-word record;
///         - Groth16 on BLS12-381: the nbls verifier of the BLS12-381 port of withdraw (EIP-2537), with its own proof.
///         UltraHonk and WHIR check the same 18 words. The Groth16 port computes its hashes over another field, so its
///         18 words differ; that pair runs on a 36-word statement whose halves are the two views.
///         Needs `bash scripts/unpack-fixtures.sh` first (writes runs/whir-withdraw/).
contract RealLegsTest is Test {
    address internal constant UH = address(0xA11CE0001);
    address internal constant WHIR_SENDER = 0x000000000000000000000000000000000000dEaD;
    string internal constant LEGS = "fixtures/legs/";
    string internal constant OUT = "runs/forge-real-legs/";

    bytes internal uhProof;
    bytes32[] internal pis;
    bytes internal g16Proof;
    bytes32[] internal g16Pis;
    address internal g16;
    address internal whir;
    bytes internal whirTicket;
    address internal gov = makeAddr("governance");
    uint256 internal whirStagedGas;

    function setUp() public {
        vm.etch(UH, vm.parseBytes(_trim(vm.readFile(string.concat(LEGS, "ultrahonk-withdraw/verifier.runtime.hex")))));
        string memory proofPath = vm.envOr("UH_PROOF", string.concat(LEGS, "ultrahonk-withdraw/proof.hex"));
        uhProof = vm.parseBytes(_trim(vm.readFile(proofPath)));
        string memory pl = vm.readFile(string.concat(LEGS, "ultrahonk-withdraw/public_inputs.txt"));
        for (uint256 i; i < 18; ++i) {
            pis.push(vm.parseBytes32(_slice(pl, i * 67, 66)));
        }
        g16 = address(new Groth16WithdrawVerifier());
        string memory gj = vm.readFile(string.concat(LEGS, "groth16-withdraw/proof.json"));
        g16Proof = vm.parseBytes(string.concat("0x", vm.parseJsonString(gj, ".proof")));
        string[] memory gp = vm.parseJsonStringArray(gj, ".public_inputs");
        for (uint256 i; i < gp.length; ++i) {
            g16Pis.push(vm.parseBytes32(string.concat("0x", gp[i])));
        }
    }

    function _trim(string memory s) internal pure returns (string memory) {
        bytes memory b = bytes(s);
        uint256 n = b.length;
        while (n > 0 && (b[n - 1] == 0x0a || b[n - 1] == 0x0d || b[n - 1] == 0x20)) --n;
        bytes memory o = new bytes(n);
        for (uint256 i; i < n; ++i) o[i] = b[i];
        return string(o);
    }

    function _slice(string memory s, uint256 from, uint256 len) internal pure returns (string memory) {
        bytes memory b = bytes(s);
        bytes memory o = new bytes(len);
        for (uint256 i; i < len; ++i) o[i] = b[from + i];
        return string(o);
    }

    /// Creates the WHIR verifiers from the export and runs open plus every matrix stage, as the staged flow's
    /// transactions do; returns the staged verifier and the gas of open and the stages.
    function _whirFlow(uint256 lastStage) internal returns (address sv, uint256 gasStaged) {
        string memory acc = vm.readFile("runs/whir-withdraw/accounts.txt");
        string[] memory lines = vm.split(acc, "\n");
        for (uint256 i; i < lines.length; ++i) {
            if (bytes(lines[i]).length == 0) continue;
            string[] memory f = vm.split(lines[i], " ");
            vm.etch(vm.parseAddress(f[0]), vm.parseBytes(f[1]));
        }
        string[] memory calls = vm.split(vm.readFile("runs/whir-withdraw/calls.txt"), "\n");
        address[2] memory made;
        uint256 creates;
        for (uint256 i; i < calls.length; ++i) {
            if (bytes(calls[i]).length == 0) continue;
            string[] memory f = vm.split(calls[i], " ");
            bytes memory data = vm.parseBytes(f[2]);
            if (keccak256(bytes(f[1])) == keccak256("-")) {
                address expect = vm.computeCreateAddress(WHIR_SENDER, creates);
                vm.prank(WHIR_SENDER);
                address a;
                assembly {
                    a := create(0, add(data, 0x20), mload(data))
                }
                assertEq(a, expect, "create address");
                made[creates++] = a;
                continue;
            }
            if (keccak256(bytes(f[0])) == keccak256("verify")) {
                (, bytes memory args) = _split4(data);
                (whirTicket,) = abi.decode(args, (bytes, bytes32[]));
                continue;
            }
            if (bytes(f[0])[0] == "s" && vm.parseUint(_slice(f[0], 5, bytes(f[0]).length - 5)) > lastStage) continue;
            uint256 g = gasleft();
            vm.prank(WHIR_SENDER);
            (bool ok,) = vm.parseAddress(f[1]).call(data);
            gasStaged += g - gasleft();
            emit log_named_uint(f[0], g - gasleft());
            assertTrue(ok, f[0]);
        }
        sv = made[1];
    }

    function _split4(bytes memory data) internal pure returns (bytes4 sel, bytes memory rest) {
        sel = bytes4(data);
        rest = new bytes(data.length - 4);
        for (uint256 i; i < rest.length; ++i) rest[i] = data[i + 4];
    }

    function _gate(DualProofGate.Leg[] memory legs, uint16 len) internal returns (DualProofGate) {
        return new DualProofGate(
            legs,
            new uint16[2][](0),
            DualProofGate.Config(gov, 7 days, 30 days, 0, DualProofGate.ProtectedRule.NEVER, IStuckOracle(address(0)), keccak256("howl-withdraw"), len)
        );
    }

    function _verifyGas(address v, bytes memory proof, bytes32[] memory inputs) internal view returns (uint256 g, bool ok) {
        g = gasleft();
        ok = IProofVerifier(v).verify(proof, inputs);
        g -= gasleft();
    }

    function _checkGas(DualProofGate gate, bytes32[] memory s, bytes[] memory proofs, uint8 req)
        internal
        view
        returns (uint256 g)
    {
        g = gasleft();
        gate.check(s, proofs, req);
        g -= gasleft();
    }

    function _row(string memory file, string memory what, uint256 gas_) internal {
        vm.writeLine(string.concat(OUT, file, ".tsv"), string.concat(what, "\t", vm.toString(gas_)));
    }

    function test_legsAloneAcceptTheirProofs() public {
        (uint256 gu, bool okU) = _verifyGas(UH, uhProof, pis);
        (uint256 gg, bool okG) = _verifyGas(g16, g16Proof, g16Pis);
        assertTrue(okU, "ultrahonk");
        assertTrue(okG, "groth16");
        (address sv, uint256 staged) = _whirFlow(3);
        (uint256 gw, bool okW) = _verifyGas(sv, whirTicket, pis);
        assertTrue(okW, "whir record");
        vm.writeFile(string.concat(OUT, "legs.tsv"), "");
        _row("legs", "ultrahonk verify alone", gu);
        _row("legs", "groth16 verify alone", gg);
        _row("legs", "whir open + 3 matrix stages (4 calls)", staged);
        _row("legs", "whir record read alone", gw);
    }

    function test_ultrahonkPlusWhirSameStatement() public {
        (address sv,) = _whirFlow(3);
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](2);
        legs[0] = DualProofGate.Leg(IProofVerifier(UH), DualProofGate.Mode.SLICE, 0, 18, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(sv), DualProofGate.Mode.SLICE, 0, 18, 0);
        DualProofGate gate = _gate(legs, 18);
        bytes[] memory proofs = new bytes[](2);
        (proofs[0], proofs[1]) = (uhProof, whirTicket);
        uint256 g = _checkGas(gate, pis, proofs, 3);
        vm.writeFile(string.concat(OUT, "uh-whir.tsv"), "");
        _row("uh-whir", "gate check, ultrahonk + whir record, 18 shared words", g);
        for (uint256 w; w < 18; ++w) {
            bytes32[] memory bad = pis;
            bad[w] = bytes32(uint256(bad[w]) ^ 1);
            vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 0));
            gate.check(bad, proofs, 3);
            bad[w] = bytes32(uint256(bad[w]) ^ 1);
        }
        vm.prank(gov);
        gate.scheduleRemoval(0);
        vm.warp(block.timestamp + 7 days);
        gate.executeRemoval();
        for (uint256 w; w < 18; ++w) {
            bytes32[] memory bad = pis;
            bad[w] = bytes32(uint256(bad[w]) ^ 1);
            vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
            gate.check(bad, proofs, 3);
            bad[w] = bytes32(uint256(bad[w]) ^ 1);
        }
    }

    /// The WHIR record counts only once every matrix stage has run.
    function test_whirRecordIncompleteRejected() public {
        (address sv,) = _whirFlow(2);
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](2);
        legs[0] = DualProofGate.Leg(IProofVerifier(UH), DualProofGate.Mode.SLICE, 0, 18, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(sv), DualProofGate.Mode.SLICE, 0, 18, 0);
        DualProofGate gate = _gate(legs, 18);
        bytes[] memory proofs = new bytes[](2);
        (proofs[0], proofs[1]) = (uhProof, whirTicket);
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
        gate.check(pis, proofs, 3);
    }

    function test_ultrahonkPlusGroth16TwoViews() public {
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](2);
        legs[0] = DualProofGate.Leg(IProofVerifier(UH), DualProofGate.Mode.SLICE, 0, 18, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(g16), DualProofGate.Mode.SLICE, 18, 18, 0);
        DualProofGate gate = _gate(legs, 36);
        bytes32[] memory s = new bytes32[](36);
        for (uint256 i; i < 18; ++i) (s[i], s[18 + i]) = (pis[i], g16Pis[i]);
        bytes[] memory proofs = new bytes[](2);
        (proofs[0], proofs[1]) = (uhProof, g16Proof);
        uint256 g = _checkGas(gate, s, proofs, 3);
        vm.writeFile(string.concat(OUT, "uh-g16.tsv"), "");
        _row("uh-g16", "gate check, ultrahonk + groth16, 36 words (two views)", g);
        for (uint256 w; w < 36; ++w) {
            bytes32[] memory bad = s;
            bad[w] = bytes32(uint256(bad[w]) ^ 1);
            vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, w < 18 ? 0 : 1));
            gate.check(bad, proofs, 3);
            bad[w] = bytes32(uint256(bad[w]) ^ 1);
        }
        bytes memory badProof = bytes.concat(g16Proof);
        badProof[100] = bytes1(uint8(badProof[100]) ^ 1);
        proofs[1] = badProof;
        vm.expectRevert(abi.encodeWithSelector(DualProofGate.LegRejected.selector, 1));
        gate.check(s, proofs, 3);
    }

    function test_threeLegs() public {
        (address sv,) = _whirFlow(3);
        DualProofGate.Leg[] memory legs = new DualProofGate.Leg[](3);
        legs[0] = DualProofGate.Leg(IProofVerifier(UH), DualProofGate.Mode.SLICE, 0, 18, 0);
        legs[1] = DualProofGate.Leg(IProofVerifier(sv), DualProofGate.Mode.SLICE, 0, 18, 0);
        legs[2] = DualProofGate.Leg(IProofVerifier(g16), DualProofGate.Mode.SLICE, 18, 18, 0);
        DualProofGate gate = _gate(legs, 36);
        bytes32[] memory s = new bytes32[](36);
        for (uint256 i; i < 18; ++i) (s[i], s[18 + i]) = (pis[i], g16Pis[i]);
        bytes[] memory proofs = new bytes[](3);
        (proofs[0], proofs[1], proofs[2]) = (uhProof, whirTicket, g16Proof);
        uint256 g = _checkGas(gate, s, proofs, 7);
        vm.writeFile(string.concat(OUT, "uh-whir-g16.tsv"), "");
        _row("uh-whir-g16", "gate check, ultrahonk + whir record + groth16, 36 words", g);
    }
}

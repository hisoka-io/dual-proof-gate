// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {Script} from "forge-std/Script.sol";
import {DualProofGate, IStuckOracle} from "../src/DualProofGate.sol";
import {IProofVerifier} from "../src/IProofVerifier.sol";
import {WithdrawVerifier as Groth16WithdrawVerifier} from "../fixtures/legs/groth16-withdraw/WithdrawVerifier.sol";

/// @notice Writes runs/sim/calls.txt: the transactions scripts/simulate.py sends through eth_simulateV1, one per line
///         as `label to data` (`-` for a create). The sender is 0x...dEaD from nonce 0, as in the WHIR export, so the
///         WHIR verifiers land at the addresses its stage calls name. Order: the WHIR creates, open and stages; the
///         Groth16 verifier and two gates; then each leg alone and each gate check, honest and with one word flipped.
///         The UltraHonk runtime code is a state override at UH (Howl deploys it the same way, by create, elsewhere).
contract ExportSim is Script {
    address internal constant UH = address(0xA11CE0001);
    address internal constant SENDER = 0x000000000000000000000000000000000000dEaD;
    address internal constant GOV = address(0x6000);
    string internal constant DIR = "runs/sim/";

    function _line(string memory label, address to, bytes memory data) internal {
        string memory t = to == address(0) ? "-" : vm.toString(to);
        vm.writeLine(string.concat(DIR, "calls.txt"), string.concat(label, " ", t, " ", vm.toString(data)));
    }

    function _gateInit(DualProofGate.Leg[] memory legs, uint16 len) internal pure returns (bytes memory) {
        return abi.encodePacked(
            type(DualProofGate).creationCode,
            abi.encode(
                legs,
                new uint16[2][](0),
                DualProofGate.Config(GOV, 7 days, 30 days, 0, DualProofGate.ProtectedRule.NEVER, IStuckOracle(address(0)), keccak256("howl-withdraw"), len)
            )
        );
    }

    function _flip(bytes32[] memory s, uint256 w) internal pure returns (bytes32[] memory b) {
        b = new bytes32[](s.length);
        for (uint256 i; i < s.length; ++i) b[i] = s[i];
        b[w] = bytes32(uint256(b[w]) ^ 1);
    }

    bytes internal ticket;
    uint256 internal nonce;
    address internal sv;
    bytes internal uhProof;
    bytes32[] internal pis;
    bytes internal g16Proof;
    bytes32[] internal g16Pis;
    bytes32[] internal s36;

    function run() external {
        vm.createDir(DIR, true);
        vm.writeFile(string.concat(DIR, "calls.txt"), "");
        _whir();
        _load();
        _rest();
    }

    function _whir() internal {
        string[] memory whir = vm.split(vm.readFile("runs/whir-withdraw/calls.txt"), "\n");
        for (uint256 i; i < whir.length; ++i) {
            if (bytes(whir[i]).length == 0) continue;
            string[] memory f = vm.split(whir[i], " ");
            if (keccak256(bytes(f[0])) == keccak256("verify")) {
                bytes memory d = vm.parseBytes(f[2]);
                bytes memory args = new bytes(d.length - 4);
                for (uint256 k; k < args.length; ++k) args[k] = d[k + 4];
                (ticket,) = abi.decode(args, (bytes, bytes32[]));
                continue;
            }
            vm.writeLine(string.concat(DIR, "calls.txt"), string.concat("whir-", whir[i]));
            ++nonce;
        }
        sv = vm.computeCreateAddress(SENDER, 1);
    }

    function _load() internal {
        uhProof = vm.parseBytes(vm.trim(vm.readFile("fixtures/legs/ultrahonk-withdraw/proof.hex")));
        string[] memory pl = vm.split(vm.trim(vm.readFile("fixtures/legs/ultrahonk-withdraw/public_inputs.txt")), "\n");
        for (uint256 i; i < pl.length; ++i) pis.push(vm.parseBytes32(pl[i]));
        string memory gj = vm.readFile("fixtures/legs/groth16-withdraw/proof.json");
        g16Proof = vm.parseBytes(string.concat("0x", vm.parseJsonString(gj, ".proof")));
        string[] memory gp = vm.parseJsonStringArray(gj, ".public_inputs");
        for (uint256 i; i < 18; ++i) g16Pis.push(vm.parseBytes32(string.concat("0x", gp[i])));
        for (uint256 i; i < 18; ++i) s36.push(pis[i]);
        for (uint256 i; i < 18; ++i) s36.push(g16Pis[i]);
    }

    function _create(string memory label, bytes memory init) internal returns (address a) {
        a = vm.computeCreateAddress(SENDER, nonce);
        _line(label, address(0), init);
        ++nonce;
    }

    function _rest() internal {
        address g16 = _create("create-groth16", type(Groth16WithdrawVerifier).creationCode);
        DualProofGate.Leg[] memory a = new DualProofGate.Leg[](2);
        a[0] = DualProofGate.Leg(IProofVerifier(UH), DualProofGate.Mode.SLICE, 0, 18, 0);
        a[1] = DualProofGate.Leg(IProofVerifier(sv), DualProofGate.Mode.SLICE, 0, 18, 0);
        address gateA = _create("create-gate-uh-whir", _gateInit(a, 18));
        DualProofGate.Leg[] memory b = new DualProofGate.Leg[](2);
        b[0] = DualProofGate.Leg(IProofVerifier(UH), DualProofGate.Mode.SLICE, 0, 18, 0);
        b[1] = DualProofGate.Leg(IProofVerifier(g16), DualProofGate.Mode.SLICE, 18, 18, 0);
        address gateB = _create("create-gate-uh-g16", _gateInit(b, 36));

        _line("ultrahonk-alone", UH, abi.encodeCall(IProofVerifier.verify, (uhProof, pis)));
        _line("groth16-alone", g16, abi.encodeCall(IProofVerifier.verify, (g16Proof, g16Pis)));
        _line("whir-record-alone", sv, abi.encodeCall(IProofVerifier.verify, (ticket, pis)));

        bytes[] memory pa = new bytes[](2);
        (pa[0], pa[1]) = (uhProof, ticket);
        _line("gate-uh-whir", gateA, abi.encodeCall(DualProofGate.check, (pis, pa, 3)));
        _line("gate-uh-whir-flipped", gateA, abi.encodeCall(DualProofGate.check, (_flip(pis, 9), pa, 3)));
        bytes[] memory pb = new bytes[](2);
        (pb[0], pb[1]) = (uhProof, g16Proof);
        _line("gate-uh-g16", gateB, abi.encodeCall(DualProofGate.check, (s36, pb, 3)));
        _line("gate-uh-g16-flipped", gateB, abi.encodeCall(DualProofGate.check, (_flip(s36, 27), pb, 3)));
    }
}

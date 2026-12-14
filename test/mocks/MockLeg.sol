// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {IProofVerifier} from "../../src/IProofVerifier.sol";

/// @notice A verifier stand-in. HONEST accepts exactly the (proof, inputs) pairs its honest prover registered, so it
///         is sound and complete by construction. The fault modes model a broken leg: REFUSE and REVERT reject honest
///         proofs (a completeness fault), FORGE accepts anything (a soundness fault), ODD returns a word other than 1.
contract MockLeg is IProofVerifier {
    enum Fault {
        HONEST,
        REFUSE,
        REVERT,
        FORGE,
        ODD
    }

    Fault public fault;
    mapping(bytes32 => bool) public registered;

    function setFault(Fault f) external {
        fault = f;
    }

    function pairKey(bytes calldata proof, bytes32[] calldata inputs) public pure returns (bytes32) {
        return keccak256(abi.encode(proof, inputs));
    }

    function register(bytes calldata proof, bytes32[] calldata inputs) external {
        registered[keccak256(abi.encode(proof, inputs))] = true;
    }

    function verify(bytes calldata proof, bytes32[] calldata inputs) external view returns (bool) {
        Fault f = fault;
        if (f == Fault.REVERT) revert("leg down");
        if (f == Fault.REFUSE) return false;
        if (f == Fault.FORGE) return true;
        if (f == Fault.ODD) {
            assembly {
                mstore(0, 2)
                return(0, 32)
            }
        }
        return registered[keccak256(abi.encode(proof, inputs))];
    }
}

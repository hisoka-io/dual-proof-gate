// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

/// @notice One proof system's verifier for one circuit. The interface Howl's pool calls, which the UltraHonk (bb),
///         Groth16/BLS12-381 (nbls) and staged Spartan + WHIR verifiers measured here all implement.
interface IProofVerifier {
    function verify(bytes calldata proof, bytes32[] calldata publicInputs) external view returns (bool);
}

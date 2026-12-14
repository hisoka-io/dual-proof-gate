// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {IProofVerifier} from "./IProofVerifier.sol";

/// @notice Answers whether the pool is stuck: used only to release a protected leg for removal.
interface IStuckOracle {
    function stuck() external view returns (bool);
}

/// @title DualProofGate
/// @notice Admits a statement only when every required leg, each a verifier in its own proof system, accepts a proof
///         of that statement. The legs are fixed at construction; governance can only remove one, after a public
///         notice, and at least one leg always stays.
/// @dev The caller never supplies a leg's public inputs: the gate derives them from the statement, so every leg is
///      bound to the same statement by construction. Three derivations exist:
///      - SLICE: the leg checks words [offset, offset + length) of the statement (the whole vector when the legs share
///        a field and a circuit);
///      - DIGEST: the leg checks one word, `statementDigest mod modulus`, for a second system that proves a digest;
///      - LINKS: pairs of statement words that must be equal, for two views of one exit in different fields.
contract DualProofGate {
    enum Mode {
        SLICE,
        DIGEST
    }

    /// @notice How a protected leg may be removed.
    enum ProtectedRule {
        NEVER,
        WHEN_STUCK
    }

    struct Leg {
        IProofVerifier verifier;
        Mode mode;
        uint16 offset;
        uint16 length;
        uint256 modulus;
    }

    struct Config {
        address governance;
        uint64 notice;
        uint64 grace;
        uint8 protectedMask;
        ProtectedRule protectedRule;
        IStuckOracle stuckOracle;
        bytes32 circuitId;
        uint16 statementLength;
    }

    uint256 public constant MAX_LEGS = 4;
    bytes32 public constant DOMAIN = keccak256("dual-proof-gate.statement.v1");

    IProofVerifier internal immutable V0;
    IProofVerifier internal immutable V1;
    IProofVerifier internal immutable V2;
    IProofVerifier internal immutable V3;
    uint256 internal immutable LEG_SHAPE;
    uint256 internal immutable M0;
    uint256 internal immutable M1;
    uint256 internal immutable M2;
    uint256 internal immutable M3;

    uint256 public immutable legCount;
    address public immutable governance;
    uint64 public immutable notice;
    uint64 public immutable grace;
    uint8 public immutable protectedMask;
    ProtectedRule public immutable protectedRule;
    IStuckOracle public immutable stuckOracle;
    bytes32 public immutable circuitId;
    uint16 public immutable statementLength;

    uint16[2][] internal links;

    uint8 public enabledMask;
    uint8 public pendingLeg;
    uint64 public pendingEta;

    uint8 internal constant NONE = type(uint8).max;

    event RemovalScheduled(uint8 indexed leg, uint64 eta, uint64 expiry);
    event RemovalCancelled(uint8 indexed leg);
    event LegRemoved(uint8 indexed leg, uint8 enabledMask);

    error BadConfig(string what);
    error NotGovernance();
    error StatementLength(uint256 got, uint256 want);
    error ProofCount(uint256 got, uint256 want);
    error LinkBroken(uint256 a, uint256 b);
    error LegRejected(uint256 leg);
    error LegDisabled(uint256 leg);
    error LastLeg();
    error RemovalPending(uint8 leg);
    error NoRemovalPending();
    error NoticeRunning(uint64 eta);
    error RemovalLapsed(uint64 expiry);
    error ProtectedLeg(uint256 leg);

    constructor(Leg[] memory legs_, uint16[2][] memory links_, Config memory c) {
        uint256 n = legs_.length;
        if (n < 2 || n > MAX_LEGS) revert BadConfig("leg count");
        if (c.governance == address(0)) revert BadConfig("governance");
        if (c.statementLength == 0) revert BadConfig("statement length");
        if (c.protectedMask >> n != 0) revert BadConfig("protected mask");
        if (c.protectedRule == ProtectedRule.WHEN_STUCK && address(c.stuckOracle) == address(0)) {
            revert BadConfig("stuck oracle");
        }
        uint256 shape;
        uint256[MAX_LEGS] memory mods;
        IProofVerifier[MAX_LEGS] memory vs;
        for (uint256 i; i < n; ++i) {
            Leg memory l = legs_[i];
            if (address(l.verifier).code.length == 0) revert BadConfig("verifier code");
            for (uint256 j; j < i; ++j) {
                if (vs[j] == l.verifier) revert BadConfig("duplicate verifier");
            }
            if (l.mode == Mode.SLICE) {
                if (l.length == 0 || uint256(l.offset) + l.length > c.statementLength) revert BadConfig("slice");
            } else if (l.modulus < 2) {
                revert BadConfig("modulus");
            }
            vs[i] = l.verifier;
            mods[i] = l.modulus;
            shape |= (uint256(l.mode) | (uint256(l.offset) << 8) | (uint256(l.length) << 24)) << (64 * i);
        }
        for (uint256 k; k < links_.length; ++k) {
            if (links_[k][0] >= c.statementLength || links_[k][1] >= c.statementLength) revert BadConfig("link");
            links.push(links_[k]);
        }
        (V0, V1, V2, V3) = (vs[0], vs[1], vs[2], vs[3]);
        (M0, M1, M2, M3) = (mods[0], mods[1], mods[2], mods[3]);
        LEG_SHAPE = shape;
        legCount = n;
        governance = c.governance;
        notice = c.notice;
        grace = c.grace;
        protectedMask = c.protectedMask;
        protectedRule = c.protectedRule;
        stuckOracle = c.stuckOracle;
        circuitId = c.circuitId;
        statementLength = c.statementLength;
        enabledMask = uint8((1 << n) - 1);
        pendingLeg = NONE;
    }

    /// @notice The digest every leg is bound to: domain, chain, this gate, the circuit and the statement words.
    function statementDigest(bytes32[] calldata statement) public view returns (bytes32) {
        return keccak256(abi.encode(DOMAIN, block.chainid, address(this), circuitId, statement));
    }

    function legVerifier(uint256 i) public view returns (IProofVerifier) {
        if (i == 0) return V0;
        if (i == 1) return V1;
        if (i == 2) return V2;
        if (i == 3) return V3;
        return IProofVerifier(address(0));
    }

    function legShape(uint256 i) public view returns (Mode mode, uint16 offset, uint16 length, uint256 modulus) {
        uint256 s = LEG_SHAPE >> (64 * i);
        mode = Mode(uint8(s));
        offset = uint16(s >> 8);
        length = uint16(s >> 24);
        modulus = i == 0 ? M0 : i == 1 ? M1 : i == 2 ? M2 : M3;
    }

    function linkCount() external view returns (uint256) {
        return links.length;
    }

    function enabledCount() public view returns (uint256 k) {
        for (uint8 m = enabledMask; m != 0; m &= m - 1) ++k;
    }

    /// @notice The public inputs leg `i` checks for `statement`.
    function legInputs(uint256 i, bytes32[] calldata statement) public view returns (bytes32[] memory out) {
        (Mode mode, uint16 offset, uint16 length, uint256 modulus) = legShape(i);
        if (mode == Mode.DIGEST) {
            out = new bytes32[](1);
            out[0] = bytes32(uint256(statementDigest(statement)) % modulus);
        } else {
            out = statement[offset:offset + length];
        }
    }

    /// @notice Reverts unless every leg in `required & enabledMask` accepts its proof of `statement`.
    /// @param proofs One entry per leg, by leg index; entries of legs not checked are ignored.
    /// @param required The legs the caller's policy needs; the gate checks only enabled ones among them.
    /// @return digest The statement digest, for the caller's records.
    function check(bytes32[] calldata statement, bytes[] calldata proofs, uint8 required)
        public
        view
        returns (bytes32 digest)
    {
        if (statement.length != statementLength) revert StatementLength(statement.length, statementLength);
        if (proofs.length != legCount) revert ProofCount(proofs.length, legCount);
        for (uint256 k; k < links.length; ++k) {
            if (statement[links[k][0]] != statement[links[k][1]]) revert LinkBroken(links[k][0], links[k][1]);
        }
        uint8 mask = enabledMask & required;
        if (mask == 0) revert LegDisabled(required);
        for (uint256 i; i < legCount; ++i) {
            if (mask & (1 << i) == 0) continue;
            if (!_accepts(legVerifier(i), proofs[i], legInputs(i, statement))) revert LegRejected(i);
        }
        digest = statementDigest(statement);
    }

    /// @dev A verifier that reverts, returns no word, or returns anything but exactly 1 counts as a rejection.
    function _accepts(IProofVerifier v, bytes calldata proof, bytes32[] memory inputs) internal view returns (bool) {
        (bool ok, bytes memory ret) = address(v).staticcall(abi.encodeCall(IProofVerifier.verify, (proof, inputs)));
        return ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1;
    }

    function scheduleRemoval(uint8 leg) external {
        if (msg.sender != governance) revert NotGovernance();
        if (pendingLeg != NONE) revert RemovalPending(pendingLeg);
        if (leg >= legCount || enabledMask & (1 << leg) == 0) revert LegDisabled(leg);
        if (enabledCount() < 2) revert LastLeg();
        if (protectedMask & (1 << leg) != 0 && protectedRule == ProtectedRule.NEVER) revert ProtectedLeg(leg);
        uint64 eta = uint64(block.timestamp) + notice;
        pendingLeg = leg;
        pendingEta = eta;
        emit RemovalScheduled(leg, eta, eta + grace);
    }

    function cancelRemoval() external {
        if (msg.sender != governance) revert NotGovernance();
        uint8 leg = pendingLeg;
        if (leg == NONE) revert NoRemovalPending();
        pendingLeg = NONE;
        pendingEta = 0;
        emit RemovalCancelled(leg);
    }

    /// @notice Anyone may carry out a scheduled removal once its notice has run and before it lapses.
    function executeRemoval() external {
        uint8 leg = pendingLeg;
        if (leg == NONE) revert NoRemovalPending();
        uint64 eta = pendingEta;
        if (block.timestamp < eta) revert NoticeRunning(eta);
        if (block.timestamp > uint256(eta) + grace) revert RemovalLapsed(eta + grace);
        if (enabledCount() < 2) revert LastLeg();
        if (protectedMask & (1 << leg) != 0 && !stuckOracle.stuck()) revert ProtectedLeg(leg);
        pendingLeg = NONE;
        pendingEta = 0;
        enabledMask &= ~uint8(1 << leg);
        emit LegRemoved(leg, enabledMask);
    }
}

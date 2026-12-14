// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.30;

import {DualProofGate, IStuckOracle} from "./DualProofGate.sol";

/// @title GatedPool
/// @notice A minimal ETH note pool around a DualProofGate, for the invariant suite and the liveness matrix. It is a
///         model: a note is `keccak256(secret, amount)`, its nullifier is `keccak256("nf", secret)`, and the statement
///         a proven exit carries is `[root, nullifier, amount, recipient]`. It keeps three properties a real pool needs:
///         - a cumulative outflow meter per window over proven exits;
///         - an instant budget: under it a proven exit needs only the primary leg, above it every enabled leg
///           (0 means every enabled leg on every exit);
///         - a proof-free exodus: once an exit request stays unserved for `exodusAfter`, proven exits stop and each
///           note leaves by revealing its preimage through commit and reveal, with no verifier call.
contract GatedPool is IStuckOracle {
    struct Params {
        uint64 window;
        uint256 windowLimit;
        uint256 instantBudget;
        uint64 stuckAfter;
        uint64 exodusAfter;
        uint64 revealDelay;
    }

    bytes32 public constant NULLIFIER_TAG = keccak256("nf");

    DualProofGate public gate;
    uint64 public immutable window;
    uint256 public immutable windowLimit;
    uint256 public immutable instantBudget;
    uint64 public immutable stuckAfter;
    uint64 public immutable exodusAfter;
    uint64 public immutable revealDelay;

    bytes32 public root;
    mapping(bytes32 => bool) public knownRoot;
    mapping(bytes32 => bool) public noteExists;
    mapping(bytes32 => bool) public spent;

    uint64 public windowStart;
    uint256 public windowOut;
    uint256 public totalIn;
    uint256 public totalOut;

    uint64 public lastLanding;
    uint64 public requestAt;
    bool public exodus;
    mapping(bytes32 => uint64) public exodusCommitAt;

    event Deposited(bytes32 indexed note, uint256 amount, bytes32 root);
    event ProvenExit(bytes32 indexed nullifier, bytes32 digest, uint256 amount, address recipient, uint8 legsChecked);
    event ExitRequested(uint64 at);
    event ExodusStarted(uint64 at);
    event ExodusExit(bytes32 indexed nullifier, uint256 amount, address recipient);

    error ZeroAmount();
    error DuplicateNote();
    error UnknownRoot();
    error Spent();
    error OutflowLimit(uint256 windowOut, uint256 amount, uint256 limit);
    error ExodusOn();
    error ExodusOff();
    error NotOverdue();
    error NoCommit();
    error RevealTooSoon();
    error UnknownNote();
    error PayFailed();
    error BadParams();

    constructor(Params memory p) {
        if (p.window == 0 || p.windowLimit == 0 || p.instantBudget > p.windowLimit || p.revealDelay == 0) {
            revert BadParams();
        }
        window = p.window;
        windowLimit = p.windowLimit;
        instantBudget = p.instantBudget;
        stuckAfter = p.stuckAfter;
        exodusAfter = p.exodusAfter;
        revealDelay = p.revealDelay;
        knownRoot[bytes32(0)] = true;
        lastLanding = uint64(block.timestamp);
    }

    /// @notice Binds the gate once; the gate may name this pool as its stuck oracle.
    function bindGate(DualProofGate g) external {
        if (address(gate) != address(0) || address(g) == address(0)) revert BadParams();
        gate = g;
    }

    function deposit(bytes32 note) external payable {
        if (msg.value == 0) revert ZeroAmount();
        if (noteExists[note]) revert DuplicateNote();
        noteExists[note] = true;
        root = keccak256(abi.encode(root, note));
        knownRoot[root] = true;
        totalIn += msg.value;
        emit Deposited(note, msg.value, root);
    }

    /// @notice The legs a proven exit of `amount` needs now.
    function requiredLegs(uint256 amount) public view returns (uint8) {
        uint8 enabled = gate.enabledMask();
        if (instantBudget == 0) return enabled;
        (, uint256 out) = _window();
        if (out + amount > instantBudget) return enabled;
        return enabled & (~enabled + 1);
    }

    function provenExit(bytes32[] calldata statement, bytes[] calldata proofs) external {
        if (exodus) revert ExodusOn();
        bytes32 nf = statement[1];
        uint256 amount = uint256(statement[2]);
        address recipient = address(uint160(uint256(statement[3])));
        if (!knownRoot[statement[0]]) revert UnknownRoot();
        if (spent[nf]) revert Spent();
        if (amount == 0) revert ZeroAmount();
        (uint64 start, uint256 out) = _window();
        if (out + amount > windowLimit) revert OutflowLimit(out, amount, windowLimit);
        uint8 req = requiredLegs(amount);
        bytes32 digest = gate.check(statement, proofs, req);
        spent[nf] = true;
        windowStart = start;
        windowOut = out + amount;
        totalOut += amount;
        lastLanding = uint64(block.timestamp);
        _pay(recipient, amount);
        emit ProvenExit(nf, digest, amount, recipient, req);
    }

    /// @notice Anyone records that an exit is waiting. A proven exit landing in a later second answers it.
    function requestExit() external {
        if (requestAt == 0 || lastLanding > requestAt) {
            requestAt = uint64(block.timestamp);
            emit ExitRequested(requestAt);
        }
    }

    function overdueFor() public view returns (uint256) {
        if (requestAt == 0 || lastLanding > requestAt) return 0;
        return block.timestamp - requestAt;
    }

    /// @inheritdoc IStuckOracle
    function stuck() external view returns (bool) {
        return overdueFor() >= stuckAfter && stuckAfter != 0;
    }

    function startExodus() external {
        if (exodus) revert ExodusOn();
        if (exodusAfter == 0 || overdueFor() < exodusAfter) revert NotOverdue();
        exodus = true;
        emit ExodusStarted(uint64(block.timestamp));
    }

    function commitExodus(bytes32 binding) external {
        if (!exodus) revert ExodusOff();
        if (exodusCommitAt[binding] == 0) exodusCommitAt[binding] = uint64(block.timestamp);
    }

    /// @notice Proof-free exit: reveal the note preimage bound earlier to `recipient`. No verifier is called.
    function exodusExit(bytes32 secret, uint256 amount, address recipient) external {
        if (!exodus) revert ExodusOff();
        uint64 at = exodusCommitAt[keccak256(abi.encode(secret, recipient))];
        if (at == 0) revert NoCommit();
        if (block.timestamp < uint256(at) + revealDelay) revert RevealTooSoon();
        if (!noteExists[keccak256(abi.encode(secret, amount))]) revert UnknownNote();
        bytes32 nf = keccak256(abi.encode(NULLIFIER_TAG, secret));
        if (spent[nf]) revert Spent();
        spent[nf] = true;
        totalOut += amount;
        _pay(recipient, amount);
        emit ExodusExit(nf, amount, recipient);
    }

    function _window() internal view returns (uint64 start, uint256 out) {
        start = windowStart;
        out = windowOut;
        if (block.timestamp >= uint256(start) + window) {
            start = uint64(block.timestamp - (block.timestamp - start) % window);
            out = 0;
        }
    }

    function _pay(address to, uint256 amount) internal {
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert PayFailed();
    }
}

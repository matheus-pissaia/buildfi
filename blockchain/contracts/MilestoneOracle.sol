// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.30;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IMilestoneOracle} from "./IMilestoneOracle.sol";

/// @notice Stores milestone approvals reported by the backend. Escrow reads them.
/// @dev Project-agnostic: Escrow validates project and milestone existence on release.
contract MilestoneOracle is IMilestoneOracle, Ownable2Step {
    address public approver;

    /// @notice projectId => milestoneId => approved
    mapping(uint256 => mapping(uint256 => bool)) internal _approved;

    event MilestoneApproved(uint256 projectId, uint256 milestoneId, address approver, bytes32 evidenceHash);
    event ApproverChanged(address approver);

    error Unauthorized();
    error AlreadyApproved();

    constructor(address owner_, address approver_) Ownable(owner_) {
        approver = approver_;
        emit ApproverChanged(approver_);
    }

    function isApproved(uint256 projectId, uint256 milestoneId) external view returns (bool) {
        return _approved[projectId][milestoneId];
    }

    /// @param evidenceHash Hash of the off-chain approval record, only emitted for auditing
    function approveMilestone(uint256 projectId, uint256 milestoneId, bytes32 evidenceHash) external {
        if (msg.sender != approver)
            revert Unauthorized();

        if (_approved[projectId][milestoneId])
            revert AlreadyApproved();

        _approved[projectId][milestoneId] = true;

        emit MilestoneApproved(projectId, milestoneId, msg.sender, evidenceHash);
    }

    function setApprover(address newApprover) external onlyOwner {
        approver = newApprover;

        emit ApproverChanged(newApprover);
    }
}

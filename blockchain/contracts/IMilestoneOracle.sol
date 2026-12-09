// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.30;

interface IMilestoneOracle {
    /// @notice Whether a milestone was approved off-chain and reported by the approver.
    function isApproved(uint256 projectId, uint256 milestoneId) external view returns (bool);
}

// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.30;

import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {BuildToken} from "./BuildToken.sol";
import {IMilestoneOracle} from "./IMilestoneOracle.sol";

/// @dev Assumes a standard stablecoin: no fee-on-transfer and no rebasing.
contract Escrow {
    using SafeERC20 for IERC20Metadata;

    enum MilestoneStatus {
        PENDING,
        RELEASED
    }

    struct Milestone {
        uint256 allocatedAmount;
        MilestoneStatus status;
    }

    struct Project {
        // Account that created the project
        address owner;
        // Target amount in stable to be funded
        uint256 fundingGoal;
        // Timestamp where funding phase ends
        uint256 fundingDeadline;
        // Amount in stable funded so far
        uint256 totalFunded;
        // Amount in stable released from completing milestones
        uint256 totalReleased;
        // Amount in stable already collected by the owner
        uint256 totalCollected;
        Milestone[] milestones;
    }

    /// @notice projectId => project
    mapping(uint256 => Project) public projects;

    /// @notice projectId => investor => amount in stable invested
    mapping(uint256 => mapping(address => uint256)) public contributions;

    IERC20Metadata public immutable stable;
    BuildToken public immutable buildToken;

    IMilestoneOracle public immutable oracle;
    uint256 internal _nextProjectId;

    event ProjectCreated(address owner, uint256 projectId);
    event Invested(uint256 projectId, address investor, uint256 amount);
    event Refunded(uint256 projectId, address investor, uint256 amount);
    event MilestoneReleased(uint256 projectId, uint256 milestoneId);
    event Collected(uint256 projectId, uint256 amount);

    error InvalidParam();
    error Unauthorized();
    error FundingPhaseEnded();
    error FundingStillOpen();
    error FundingGoalReached();
    error FundingNotSuccessful();
    error FundingNotFailed();
    error MilestoneNotPending();
    error MilestoneNotApproved();
    error NothingToRefund();
    error NothingToCollect();

    constructor(IMilestoneOracle _oracle, IERC20Metadata _stable) {
        oracle = _oracle;
        stable = _stable;
        buildToken = new BuildToken(_stable.decimals());
    }

    /// @notice Creates a new project with provided inputs.
    /// @param _fundingGoal Target amount in stable to be funded
    /// @param _fundingDeadline Timestamp where funding phase ends
    /// @param _milestonesAmounts An array of milestone amounts, adding up to the funding goal
    function createProject(
        uint256 _fundingGoal,
        uint256 _fundingDeadline,
        uint256[] calldata _milestonesAmounts
    ) external returns (uint256 projectId) {
        if (_fundingDeadline <= block.timestamp)
            revert InvalidParam();

        _validateMilestones(_fundingGoal, _milestonesAmounts);

        projectId = _nextProjectId++;

        Project storage project = projects[projectId];
        project.owner = msg.sender;
        project.fundingGoal = _fundingGoal;
        project.fundingDeadline = _fundingDeadline;

        for (uint256 i; i < _milestonesAmounts.length; i++) {
            project.milestones.push(Milestone({
                allocatedAmount: _milestonesAmounts[i],
                status: MilestoneStatus.PENDING
            }));
        }

        emit ProjectCreated(msg.sender, projectId);
    }

    /// @notice Invests in a project and mints participation tokens 1:1.
    /// @dev Only takes what is still missing to reach the goal. Requires prior stable approval.
    /// @param projectId The project to invest in
    /// @param amount Maximum amount in stable to invest
    function invest(uint256 projectId, uint256 amount) external {
        if (projectId >= _nextProjectId || amount == 0)
            revert InvalidParam();

        Project storage project = projects[projectId];

        if (block.timestamp > project.fundingDeadline)
            revert FundingPhaseEnded();

        uint256 remaining = project.fundingGoal - project.totalFunded;

        if (remaining == 0)
            revert FundingGoalReached();

        if (amount > remaining)
            amount = remaining;

        project.totalFunded += amount;
        contributions[projectId][msg.sender] += amount;

        stable.safeTransferFrom(msg.sender, address(this), amount);
        buildToken.mint(msg.sender, amount);

        emit Invested(projectId, msg.sender, amount);
    }

    /// @notice Returns the caller's investment if the project missed its funding goal.
    /// @dev Burns the same amount of participation tokens, so the caller must still hold them.
    /// @param projectId The failed project
    function refund(uint256 projectId) external {
        Project storage project = projects[projectId];

        if (block.timestamp <= project.fundingDeadline)
            revert FundingStillOpen();

        if (project.totalFunded >= project.fundingGoal)
            revert FundingNotFailed();

        uint256 amount = contributions[projectId][msg.sender];

        if (amount == 0)
            revert NothingToRefund();

        contributions[projectId][msg.sender] = 0;

        buildToken.burn(msg.sender, amount);
        stable.safeTransfer(msg.sender, amount);

        emit Refunded(projectId, msg.sender, amount);
    }

    /// @notice Releases a milestone to be collected. Callable by anyone once the oracle approved it.
    /// @param projectId The project ID where the milestone belongs
    /// @param milestoneId The milestone position index
    function releaseMilestone(uint256 projectId, uint256 milestoneId) external {
        Project storage project = projects[projectId];

        if (project.totalFunded != project.fundingGoal)
            revert FundingNotSuccessful();

        Milestone storage milestone = project.milestones[milestoneId];

        if (milestone.status != MilestoneStatus.PENDING)
            revert MilestoneNotPending();

        if (!oracle.isApproved(projectId, milestoneId))
            revert MilestoneNotApproved();

        milestone.status = MilestoneStatus.RELEASED;
        project.totalReleased += milestone.allocatedAmount;

        emit MilestoneReleased(projectId, milestoneId);
    }

    /// @notice Sends the project owner everything released and not yet collected.
    /// @param projectId The project to collect from
    function collect(uint256 projectId) external {
        Project storage project = projects[projectId];

        if (msg.sender != project.owner)
            revert Unauthorized();

        uint256 amount = project.totalReleased - project.totalCollected;

        if (amount == 0)
            revert NothingToCollect();

        project.totalCollected = project.totalReleased;

        stable.safeTransfer(msg.sender, amount);

        emit Collected(projectId, amount);
    }

    function _validateMilestones(uint256 fundingGoal, uint256[] calldata amounts) private pure {
        // An empty array sums to 0, so a non-zero goal also requires at least one milestone
        if (fundingGoal == 0)
            revert InvalidParam();

        uint256 sum;

        for (uint256 i; i < amounts.length; i++) {
            if (amounts[i] == 0)
                revert InvalidParam();

            sum += amounts[i];
        }

        if (sum != fundingGoal)
            revert InvalidParam();
    }
}

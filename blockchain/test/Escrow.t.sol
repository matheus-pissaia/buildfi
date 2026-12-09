// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {MilestoneOracle} from "../contracts/MilestoneOracle.sol";
import {Escrow} from "../contracts/Escrow.sol";
import {BuildToken} from "../contracts/BuildToken.sol";

contract MockStable is ERC20("Mock Stable", "MOCK") {
    function decimals() public pure override returns (uint8) {
        return 6;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract EscrowTest is Test {
    uint256 constant GOAL = 1_000e6;

    address approver = makeAddr("approver");
    address contractor = makeAddr("contractor");
    address investor = makeAddr("investor");

    MockStable stable;
    MilestoneOracle oracle;
    Escrow escrow;
    BuildToken token;
    uint256 deadline;
    uint256 id;

    function setUp() public {
        stable = new MockStable();
        oracle = new MilestoneOracle(address(this), approver);
        escrow = new Escrow(oracle, stable);
        token = escrow.buildToken();
        deadline = block.timestamp + 30 days;
        id = _create(GOAL, 400e6, 600e6);

        stable.mint(investor, type(uint128).max);
        vm.prank(investor);
        stable.approve(address(escrow), type(uint256).max);
    }

    function testTokenMirrorsStableDecimals() public view {
        assertEq(token.decimals(), 6);
    }

    function testFuzzInvestIsCappedAtGoal(uint128 first, uint128 second) public {
        vm.assume(first > 0 && first < GOAL && second > 0);
        uint256 balanceBefore = stable.balanceOf(investor);

        _invest(first);
        _invest(second);

        uint256 expected = uint256(first) + second > GOAL ? GOAL : uint256(first) + second;
        assertEq(escrow.contributions(id, investor), expected);
        assertEq(token.balanceOf(investor), expected);
        assertEq(stable.balanceOf(address(escrow)), expected);
        assertEq(balanceBefore - stable.balanceOf(investor), expected);
    }

    function testInvestRevertsOnceGoalReached() public {
        _invest(GOAL);

        vm.expectRevert(Escrow.FundingGoalReached.selector);
        _invest(1);
    }

    function testInvestRevertsAfterDeadline() public {
        vm.warp(deadline + 1);

        vm.expectRevert(Escrow.FundingPhaseEnded.selector);
        _invest(1);
    }

    function testFuzzRefundAfterFailedFunding(uint256 amount) public {
        amount = bound(amount, 1, GOAL - 1);
        uint256 balanceBefore = stable.balanceOf(investor);
        _invest(amount);

        vm.expectRevert(Escrow.FundingStillOpen.selector);
        vm.prank(investor);
        escrow.refund(id);

        vm.warp(deadline + 1);
        vm.prank(investor);
        escrow.refund(id);

        assertEq(stable.balanceOf(investor), balanceBefore);
        assertEq(token.balanceOf(investor), 0);
        assertEq(token.totalSupply(), 0);

        vm.expectRevert(Escrow.NothingToRefund.selector);
        vm.prank(investor);
        escrow.refund(id);
    }

    function testRefundRevertsIfTokensWereTransferred() public {
        _invest(100e6);
        vm.prank(investor);
        token.transfer(contractor, 1);
        vm.warp(deadline + 1);

        vm.expectRevert();
        vm.prank(investor);
        escrow.refund(id);
    }

    function testRefundRevertsWhenFundingSucceeded() public {
        _invest(GOAL);
        vm.warp(deadline + 1);

        vm.expectRevert(Escrow.FundingNotFailed.selector);
        vm.prank(investor);
        escrow.refund(id);
    }

    function testFuzzCollectApprovedMilestones(uint256 first) public {
        first = bound(first, 1, GOAL - 1);
        id = _create(GOAL, first, GOAL - first);
        _invest(GOAL);

        _approve(0);
        vm.startPrank(contractor);
        escrow.collect(id, _ids(0));
        assertEq(stable.balanceOf(contractor), first);

        vm.expectRevert(Escrow.MilestoneNotPending.selector);
        escrow.collect(id, _ids(0));
        vm.stopPrank();

        _approve(1);
        vm.prank(contractor);
        escrow.collect(id, _ids(1));

        assertEq(stable.balanceOf(contractor), GOAL);
        assertEq(stable.balanceOf(address(escrow)), 0);
    }

    function testCollectGuards() public {
        _approve(0);

        vm.expectRevert(Escrow.FundingNotSuccessful.selector);
        vm.prank(contractor);
        escrow.collect(id, _ids(0));

        _invest(GOAL);

        vm.startPrank(contractor);
        vm.expectRevert(Escrow.MilestoneNotApproved.selector);
        escrow.collect(id, _ids(1));

        vm.expectRevert(Escrow.NothingToCollect.selector);
        escrow.collect(id, new uint256[](0));

        // duplicate id: first one is collected, second one is no longer pending
        vm.expectRevert(Escrow.MilestoneNotPending.selector);
        escrow.collect(id, new uint256[](2));
        vm.stopPrank();
    }

    function testFuzzOnlyOwnerCollects(address caller) public {
        vm.assume(caller != contractor);

        vm.expectRevert(Escrow.Unauthorized.selector);
        vm.prank(caller);
        escrow.collect(id, _ids(0));
    }

    function testFuzzOnlyEscrowMintsAndBurns(address caller) public {
        vm.assume(caller != address(escrow));
        vm.startPrank(caller);

        vm.expectRevert(BuildToken.Unauthorized.selector);
        token.mint(caller, 1);
        vm.expectRevert(BuildToken.Unauthorized.selector);
        token.burn(investor, 1);
    }

    function testFuzzMilestonesMustAddUpToGoal(uint128 goal, uint128 a, uint128 b) public {
        vm.assume(uint256(a) + b != goal);

        vm.expectRevert(Escrow.InvalidParam.selector);
        _create(goal, a, b);
    }

    function _create(uint256 goal, uint256 a, uint256 b) internal returns (uint256) {
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = a;
        amounts[1] = b;

        vm.prank(contractor);
        return escrow.createProject(goal, deadline, amounts);
    }

    function _invest(uint256 amount) internal {
        vm.prank(investor);
        escrow.invest(id, amount);
    }

    function _approve(uint256 milestoneId) internal {
        vm.prank(approver);
        oracle.approveMilestone(id, milestoneId, bytes32(0));
    }

    function _ids(uint256 a) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = a;
    }
}

// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.30;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {MilestoneOracle} from "../contracts/MilestoneOracle.sol";

contract MilestoneOracleTest is Test {
    address owner = makeAddr("owner");
    address approver = makeAddr("approver");

    MilestoneOracle oracle;

    function setUp() public {
        oracle = new MilestoneOracle(owner, approver);
    }

    function testFuzzApproverApproves(uint256 projectId, uint256 milestoneId, bytes32 evidence) public {
        projectId = bound(projectId, 0, type(uint256).max - 1);
        milestoneId = bound(milestoneId, 0, type(uint256).max - 1);
        assertFalse(oracle.isApproved(projectId, milestoneId));

        vm.expectEmit();
        emit MilestoneOracle.MilestoneApproved(projectId, milestoneId, approver, evidence);
        vm.prank(approver);
        oracle.approveMilestone(projectId, milestoneId, evidence);

        assertTrue(oracle.isApproved(projectId, milestoneId));
        assertFalse(oracle.isApproved(projectId, milestoneId + 1));
        assertFalse(oracle.isApproved(projectId + 1, milestoneId));
    }

    function testFuzzOnlyApproverApproves(address caller, uint256 projectId, uint256 milestoneId) public {
        vm.assume(caller != approver);

        vm.expectRevert(MilestoneOracle.Unauthorized.selector);
        vm.prank(caller);
        oracle.approveMilestone(projectId, milestoneId, bytes32(0));
    }

    function testFuzzApprovalIsOneWay(uint256 projectId, uint256 milestoneId) public {
        vm.startPrank(approver);
        oracle.approveMilestone(projectId, milestoneId, bytes32(0));

        vm.expectRevert(MilestoneOracle.AlreadyApproved.selector);
        oracle.approveMilestone(projectId, milestoneId, bytes32(0));
    }

    function testFuzzOwnerRotatesApprover(address newApprover) public {
        vm.assume(newApprover != approver);

        vm.prank(owner);
        oracle.setApprover(newApprover);

        vm.expectRevert(MilestoneOracle.Unauthorized.selector);
        vm.prank(approver);
        oracle.approveMilestone(0, 0, bytes32(0));

        vm.prank(newApprover);
        oracle.approveMilestone(0, 0, bytes32(0));
        assertTrue(oracle.isApproved(0, 0));
    }

    function testFuzzOnlyOwnerRotatesApprover(address caller, address newApprover) public {
        vm.assume(caller != owner);

        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, caller));
        vm.prank(caller);
        oracle.setApprover(newApprover);
    }
}

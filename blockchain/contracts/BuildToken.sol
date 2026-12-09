// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.30;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @notice Participation token. Only the Escrow that deployed it can mint and burn.
contract BuildToken is ERC20 {
    address public immutable escrow;
    uint8 private immutable _decimals;

    error Unauthorized();

    modifier onlyEscrow() {
        if (msg.sender != escrow)
            revert Unauthorized();
        _;
    }

    constructor(uint8 decimals_) ERC20("BuildFi Participation", "BUILD") {
        escrow = msg.sender;
        _decimals = decimals_;
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function mint(address to, uint256 amount) external onlyEscrow {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external onlyEscrow {
        _burn(from, amount);
    }
}

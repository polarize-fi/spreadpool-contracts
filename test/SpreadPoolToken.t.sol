// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SpreadPoolToken} from "../src/SpreadPoolToken.sol";

/// @title SpreadPoolTokenTest
/// @notice Tests for the hook-controlled ERC-20 token.
contract SpreadPoolTokenTest is Test {
    SpreadPoolToken token;
    address hook = address(0xBEEF);
    address alice = address(0xA11CE);
    address bob = address(0xB0B);

    function setUp() public {
        token = new SpreadPoolToken("SpreadPool BTC>ETH A", "spBTCETH-A", hook);
    }

    // ------------------------------------------------------------------
    // Metadata
    // ------------------------------------------------------------------

    function test_name() public view {
        assertEq(token.name(), "SpreadPool BTC>ETH A");
    }

    function test_symbol() public view {
        assertEq(token.symbol(), "spBTCETH-A");
    }

    function test_decimals() public view {
        assertEq(token.decimals(), 18);
    }

    function test_hookAddress() public view {
        assertEq(token.HOOK(), hook);
    }

    // ------------------------------------------------------------------
    // Mint: access control
    // ------------------------------------------------------------------

    function test_mint_byHook() public {
        vm.prank(hook);
        token.mint(alice, 1000e18);
        assertEq(token.balanceOf(alice), 1000e18);
        assertEq(token.totalSupply(), 1000e18);
    }

    function test_mint_revert_notHook() public {
        vm.prank(alice);
        vm.expectRevert(SpreadPoolToken.OnlyHook.selector);
        token.mint(alice, 1000e18);
    }

    function test_mint_revert_notHook_randomAddress() public {
        vm.prank(address(0x1234));
        vm.expectRevert(SpreadPoolToken.OnlyHook.selector);
        token.mint(alice, 1000e18);
    }

    function test_mint_zeroAmount() public {
        vm.prank(hook);
        token.mint(alice, 0);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.totalSupply(), 0);
    }

    function test_mint_multiple() public {
        vm.startPrank(hook);
        token.mint(alice, 500e18);
        token.mint(bob, 300e18);
        token.mint(alice, 200e18);
        vm.stopPrank();

        assertEq(token.balanceOf(alice), 700e18);
        assertEq(token.balanceOf(bob), 300e18);
        assertEq(token.totalSupply(), 1000e18);
    }

    // ------------------------------------------------------------------
    // Burn: access control
    // ------------------------------------------------------------------

    function test_burn_byHook() public {
        vm.startPrank(hook);
        token.mint(alice, 1000e18);
        token.burn(alice, 400e18);
        vm.stopPrank();

        assertEq(token.balanceOf(alice), 600e18);
        assertEq(token.totalSupply(), 600e18);
    }

    function test_burn_revert_notHook() public {
        vm.prank(hook);
        token.mint(alice, 1000e18);

        vm.prank(alice);
        vm.expectRevert(SpreadPoolToken.OnlyHook.selector);
        token.burn(alice, 500e18);
    }

    function test_burn_fullBalance() public {
        vm.startPrank(hook);
        token.mint(alice, 1000e18);
        token.burn(alice, 1000e18);
        vm.stopPrank();

        assertEq(token.balanceOf(alice), 0);
        assertEq(token.totalSupply(), 0);
    }

    function test_burn_revert_insufficientBalance() public {
        vm.startPrank(hook);
        token.mint(alice, 100e18);
        vm.expectRevert(); // Solady ERC20 reverts on underflow
        token.burn(alice, 101e18);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------
    // ERC-20 transfers
    // ------------------------------------------------------------------

    function test_transfer() public {
        vm.prank(hook);
        token.mint(alice, 1000e18);

        vm.prank(alice);
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transfer(bob, 300e18);

        assertEq(token.balanceOf(alice), 700e18);
        assertEq(token.balanceOf(bob), 300e18);
    }

    function test_transfer_revert_insufficientBalance() public {
        vm.prank(hook);
        token.mint(alice, 100e18);

        vm.prank(alice);
        vm.expectRevert(); // Solady ERC20 reverts
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transfer(bob, 101e18);
    }

    // ------------------------------------------------------------------
    // ERC-20 approve + transferFrom
    // ------------------------------------------------------------------

    function test_approve_and_transferFrom() public {
        vm.prank(hook);
        token.mint(alice, 1000e18);

        vm.prank(alice);
        token.approve(bob, 500e18);
        assertEq(token.allowance(alice, bob), 500e18);

        vm.prank(bob);
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transferFrom(alice, bob, 300e18);

        assertEq(token.balanceOf(alice), 700e18);
        assertEq(token.balanceOf(bob), 300e18);
        assertEq(token.allowance(alice, bob), 200e18);
    }

    function test_transferFrom_revert_insufficientAllowance() public {
        vm.prank(hook);
        token.mint(alice, 1000e18);

        vm.prank(alice);
        token.approve(bob, 100e18);

        vm.prank(bob);
        vm.expectRevert(); // Solady ERC20 reverts
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        token.transferFrom(alice, bob, 101e18);
    }

    // ------------------------------------------------------------------
    // Fuzz
    // ------------------------------------------------------------------

    function testFuzz_mint_burn_balance(uint128 amount) public {
        vm.startPrank(hook);
        token.mint(alice, amount);
        assertEq(token.balanceOf(alice), amount);
        assertEq(token.totalSupply(), amount);

        token.burn(alice, amount);
        assertEq(token.balanceOf(alice), 0);
        assertEq(token.totalSupply(), 0);
        vm.stopPrank();
    }
}

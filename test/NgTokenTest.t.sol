// SPDX-License-Identifier: MIT

pragma solidity ^0.8.16;

import {Test} from "forge-std/Test.sol";
import {NgToken} from "../src/NgToken.sol";

contract NgTokenTest is Test {
    NgToken private ngToken;

    address private admin = makeAddr("admin");
    address private minter = makeAddr("minter");
    address private pauser = makeAddr("pauser");
    address private user1 = makeAddr("user1");
    address private user2 = makeAddr("user2");
    address private user3 = makeAddr("user3");

    bytes32 private constant MINTER_ROLE = keccak256("MINTER_ROLE");
    bytes32 private constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    bytes32 private constant DEFAULT_ADMIN_ROLE = 0x00;

    uint256 mintAmount = 1000 * 10 ** 18; // 1000 NGT with 18 decimals

    function setUp() public {
        vm.prank(admin);
        ngToken = new NgToken(admin);
    }

    function testInitialSupplyIsZero() public view {
        uint256 totalSupply = ngToken.totalSupply();
        assertEq(totalSupply, 0);
    }

    function testDeploymentGrantsRoles() public view{
        assertTrue(ngToken.hasRole(DEFAULT_ADMIN_ROLE, admin));
        assertTrue(ngToken.hasRole(MINTER_ROLE, admin));
        assertTrue(ngToken.hasRole(PAUSER_ROLE, admin));
    }

    function testDeploymentDoesntGrantRolesToOtherAddresses() public view {
        assertFalse(ngToken.hasRole(DEFAULT_ADMIN_ROLE, user1));
        assertFalse(ngToken.hasRole(MINTER_ROLE, user1));
        assertFalse(ngToken.hasRole(PAUSER_ROLE, user1));
    }

    function testDeployingWithZeroAddressAsAdminReverts() public {
        vm.expectRevert(NgToken.NgToken__NotAdmin.selector);
        new NgToken(address(0));
    }

    function testMintByAdminIncreasesBalance() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount); // Admin can mint
        assertEq(ngToken.balanceOf(user1), mintAmount);
    }

    function testMintIncreasesTotalSupply() public {
        uint256 initialSupply = ngToken.totalSupply();
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        uint256 newSupply = ngToken.totalSupply();
        assertEq(newSupply, initialSupply + mintAmount);
    }

    function testMintRevertsForZeroAddress() public {
        vm.prank(admin);
        vm.expectRevert(); // OpenZeppelin revert for ERC20
        ngToken.mint(address(0), mintAmount);
    }

    function testMintRevertsForZeroAmount() public {
        vm.prank(admin);
        vm.expectRevert();
        ngToken.mint(user1, 0);
    }

    function testMintToMultipleAddresses() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        vm.prank(admin);
        ngToken.mint(user2, mintAmount);
        assertEq(ngToken.balanceOf(user1), mintAmount);
        assertEq(ngToken.balanceOf(user2), mintAmount);
    }

    function testMintByNonMinterReverts() public {
        vm.prank(user1);
        vm.expectRevert();
        ngToken.mint(user1, mintAmount);
    }

    function testMintByDelegatedMinterWorks() public {
        vm.prank(admin);
        ngToken.grantRole(MINTER_ROLE, minter);
        vm.prank(minter);
        ngToken.mint(user1, mintAmount);
        assertEq(ngToken.balanceOf(user1), mintAmount);
    }

    function testRevertWhenRevokedMinterTriesToMint() public {
        vm.prank(admin);
        ngToken.grantRole(MINTER_ROLE, minter);
        vm.prank(admin);
        ngToken.revokeRole(MINTER_ROLE, minter);
        vm.prank(minter);
        vm.expectRevert();
        ngToken.mint(user1, mintAmount);
    }

    function testMinterCanRenounceRole() public {
        vm.prank(admin);
        ngToken.grantRole(MINTER_ROLE, minter);
        vm.prank(minter);
        ngToken.renounceRole(MINTER_ROLE, minter);
        vm.prank(minter);
        vm.expectRevert();
        ngToken.mint(user1, mintAmount);
    }

    function testBurningTokensReducesBalance() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);

        uint256 burnAmount = mintAmount / 2;
        vm.prank(user1);
        ngToken.burn(burnAmount);
        assertEq(ngToken.balanceOf(user1), mintAmount - burnAmount);
    }

    function testBurnEmitsEvent() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);

        uint256 burnAmount = mintAmount / 2;
        
        vm.expectEmit(true, true, false, true);
        emit NgToken.TokensBurned(user1, burnAmount, block.timestamp);

        vm.prank(user1);
        ngToken.burn(burnAmount);
    }

    function testBurnRevertsForZeroAmount() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        vm.prank(user1);
        vm.expectRevert("Amount must be greater than zero");
        ngToken.burn(0);
    }

    function testBurnRevertsWhenAmountExceedsBalance() public {
        vm.prank(admin);
        ngToken.mint(user1, 100);
        vm.prank(user1);
        vm.expectRevert(NgToken.NgToken__BurnAmountExceedsBalance.selector);
        ngToken.burn(200);
    }

    function testBurnFromWorksAndUpdatesAllowance() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        uint256 burnAmount = 100 * 10**18;
        vm.prank(user1);
        ngToken.approve(user3, burnAmount);
        vm.prank(user3);
        vm.expectEmit(true, true, false, true);
        emit NgToken.TokensBurned(user1, burnAmount, block.timestamp);
        ngToken.burnFrom(user1, burnAmount);
        assertEq(ngToken.balanceOf(user1), mintAmount - burnAmount);
        assertEq(ngToken.allowance(user1, user3), 0);
    }

    function testBurnFromRevertsForZeroAmount() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        vm.prank(user1);
        ngToken.approve(user3, mintAmount);
        vm.prank(user3);
        vm.expectRevert(NgToken.NgToken__AmountMustBeGreaterThanZero.selector);
        ngToken.burnFrom(user1, 0);
    }

    function testBurnFromRevertsWhenAllowanceInsufficient() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        vm.prank(user1);
        ngToken.approve(user3, 1);
        vm.prank(user3);
        vm.expectRevert();
        ngToken.burnFrom(user1, 2);
    }

    function testBurnFromRevertsWhenBalanceInsufficient() public {
        vm.prank(admin);
        ngToken.mint(user1, 50);
        vm.prank(user1);
        ngToken.approve(user3, 100);
        vm.prank(user3);
        vm.expectRevert(NgToken.NgToken__BurnAmountExceedsBalance.selector);
        ngToken.burnFrom(user1, 100);
    }

    function testTransferTokens() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);

        uint256 transferAmount = mintAmount / 2;
        vm.prank(user1);
        ngToken.transfer(user2, transferAmount);
        assertEq(ngToken.balanceOf(user1), mintAmount - transferAmount);
        assertEq(ngToken.balanceOf(user2), transferAmount);
    }

    function testRevertWhenTranferExceedsBalance() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);

        uint256 transferAmount = mintAmount + 1;
        vm.prank(user1);
        vm.expectRevert();
        ngToken.transfer(user2, transferAmount);
    }

    function testTransferFrom() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);

        uint256 transferAmount = mintAmount / 2;
        vm.prank(user1);
        ngToken.approve(user3, transferAmount);
        vm.prank(user3);
        ngToken.transferFrom(user1, user2, transferAmount);
        assertEq(ngToken.balanceOf(user1), mintAmount - transferAmount);
        assertEq(ngToken.balanceOf(user2), transferAmount);
        assertEq(ngToken.allowance(user1, user3), 0);
    }

    function testTransferFromRevertsWhenAllowanceInsufficient() public {
        vm.prank(admin);
        ngToken.mint(user1, mintAmount);
        vm.prank(user1);
        ngToken.approve(user3, 1);
        vm.prank(user3);
        vm.expectRevert();
        ngToken.transferFrom(user1, user2, 2);
    }

    function testPauseByAdmin() public {
        vm.prank(admin);
        ngToken.pause();
        
        assertTrue(ngToken.paused());
    }

    function testRevertWhenNonPauserAttemptsToPause() public {
        vm.prank(user1);
        vm.expectRevert();
        ngToken.pause();
    }

    function testRevertWhenNonPauserAttemptsToUnpause() public {
        vm.prank(admin);
        ngToken.pause();
        vm.prank(user1);
        vm.expectRevert();
        ngToken.unpause();
    }

    function testRevertWhenMintingWhilePaused() public {
        vm.prank(admin);
        ngToken.pause();
        
        vm.prank(admin);
        vm.expectRevert();
        ngToken.mint(user1, 1000 * 10**18);
    }


    function testRevertWhenBurningWhilePaused() public {
        vm.prank(admin);
        ngToken.mint(user1, 1000 * 10**18);
        
        vm.prank(admin);
        ngToken.pause();
        
        vm.prank(user1);
        vm.expectRevert();
        ngToken.burn(100 * 10**18);
    }

    function testUnpauseRestoresFunctionality() public {
        // Pause
        vm.prank(admin);
        ngToken.pause();
        
        // Unpause
        vm.prank(admin);
        ngToken.unpause();
        
        assertFalse(ngToken.paused(), "Contract should not be paused");
        
        // Minting should work again
        vm.prank(admin);
        ngToken.mint(user1, 1000 * 10**18);
        
        assertEq(ngToken.balanceOf(user1), 1000 * 10**18);
    }

    function testSetReserveManagerByAdmin() public {
        address newReserveManager = makeAddr("reserveManager");
        
        vm.prank(admin);
        ngToken.updateReserveManager(newReserveManager);
        
        assertEq(ngToken.reserveManager(), newReserveManager);
    }

    function testUpdateReserveManagerEmitsEvent() public {
        address oldManager = ngToken.reserveManager();
        address newReserveManager = makeAddr("rm2");

        vm.prank(admin);
        vm.expectEmit(true, true, true, true);
        emit NgToken.ReserveManagerUpdated(oldManager, newReserveManager);
        ngToken.updateReserveManager(newReserveManager);
    }

    function testUpdateReserveManagerRevertsForZeroAddress() public {
        vm.prank(admin);
        vm.expectRevert(NgToken.NgToken__ReserveManagerCannotBeAddressZero.selector);
        ngToken.updateReserveManager(address(0));
    }

    function testUpdateReserveManagerRevertsForNonAdmin() public {
        address newReserveManager = makeAddr("rm3");
        vm.prank(user1);
        vm.expectRevert();
        ngToken.updateReserveManager(newReserveManager);
    }
}
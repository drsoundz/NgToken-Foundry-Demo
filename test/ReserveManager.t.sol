// SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {Test, console} from "forge-std/Test.sol";
import {NgToken} from "../src/NgToken.sol";
import {ReserveManager} from "../src/ReserveManager.sol";


contract ReserveManagerTest is Test {
    NgToken ngToken;
    ReserveManager reserveManager;

    address public admin = makeAddr("admin");
    address public attestor = makeAddr("attestor");
    address public minter = makeAddr("minter");
    address public user = makeAddr("user");

    bytes32 public constant ATTESTOR_ROLE = keccak256("ATTESTOR_ROLE");
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");

    uint256 constant BASIS_POINT = 10000;
    uint256 constant DEFAULT_MIN_RATIO = 10500; // 105%

    event ReservesUpdated(uint256 indexed newReserveAmount, uint256 oldReserveAmount, uint256 reserveRatio, address indexed attestor, uint256 timestamp);

    function setUp() public {
        vm.prank(admin);
        ngToken = new NgToken(admin);
        vm.prank(admin);
        reserveManager = new ReserveManager(admin, address(ngToken), DEFAULT_MIN_RATIO);
        vm.prank(admin);
        ngToken.updateReserveManager(address(reserveManager));

        // Grant roles
        vm.startPrank(admin);
        ngToken.grantRole(MINTER_ROLE, minter);
        reserveManager.grantRole(ATTESTOR_ROLE, attestor);
        vm.stopPrank();
    }

    function testInitialState() public view {
        assertEq(reserveManager.totalReserve(), 0);
        assertEq(reserveManager.minimumReserveRatio(), DEFAULT_MIN_RATIO);
        assertEq(reserveManager.ngTokenAddress(), address(ngToken));
    }

    function testRolesAssignment() public view {
        assertTrue(ngToken.hasRole(MINTER_ROLE, minter));
        assertTrue(reserveManager.hasRole(reserveManager.DEFAULT_ADMIN_ROLE(), admin));
    }

    function testUpdateReserveByAttestor() public {
        uint256 reserveAmount = 1000 * 1e18; // 1000 Naira

        vm.expectEmit(true, false, false, true);
        emit ReservesUpdated(reserveAmount, 0, type(uint256).max, attestor, block.timestamp);
        vm.prank(attestor);
        reserveManager.updateReserves(reserveAmount);
        assertEq(reserveManager.totalReserve(), reserveAmount);
    }

    function testRevertWhenNonAttestorUpdatesReserve() public {
        vm.prank(user);
        vm.expectRevert();
        reserveManager.updateReserves(1000 * 1e18);
    }

    function testRevertWhenUpdatingWhilePaused() public {
        vm.prank(admin);
        reserveManager.pause();
        vm.prank(attestor);
        vm.expectRevert("paused");
        reserveManager.updateReserves(1000 * 1e18);
    }

    function testGetReserveRation() public {
        vm.prank(attestor);
        reserveManager.updateReserves(1000 * 10**18);

        uint256 ratio = reserveManager.getReserveRatio();
        assertEq(ratio, type(uint256).max);
    }

    function testCanMintWithSufficientReserves() public {
        uint256 reserves = 1050000 * 10**18;
        vm.prank(attestor);
        reserveManager.updateReserves(reserves);

        (bool allowed, string memory reason) = reserveManager.canMint(1000000 * 10**18);
        assertTrue(allowed);
        assertEq(bytes(reason).length, 0);
    }

    function testCanMintBlockedWithInsufficientReserve() public {
        uint256 reserves = 1000000 * 10**18;
        vm.prank(attestor);
        reserveManager.updateReserves(reserves);

        (bool allowed, string memory reason) = reserveManager.canMint(reserves);
        assertFalse(allowed);
        assertTrue(bytes(reason).length > 0);
    }

    function testCanMintBlockedWhenPaused() public {
        vm.prank(attestor);
        reserveManager.updateReserves(1_000_000 * 10**18);
        
        vm.prank(admin);
        reserveManager.pause();
        
        (bool allowed, string memory reason) = reserveManager.canMint(100 * 10**18);
        
        assertFalse(allowed);
        assertEq(reason, "Reserve updates paused");
    }

    function testCanMintBlockedWhenStale() public {
        vm.prank(attestor);
        reserveManager.updateReserves(1_000_000 * 10**18);
        
        // Fast forward >24 hours
        vm.warp(block.timestamp + 25 hours);
        
        (bool allowed, string memory reason) = reserveManager.canMint(100 * 10**18);
        
        assertFalse(allowed);
        assertEq(reason, "Reserve data stale (>24h)");
    }

    function testAttestMintChecksRatio() public {
        uint256 reserves = 1050000 * 10e18;
        uint256 mintAmount = 1000000 * 10e18;

        vm.prank(attestor);
        reserveManager.updateReserves(reserves);

        vm.prank(minter);
        ngToken.mint(user, mintAmount);

        assertEq(ngToken.balanceOf(user), mintAmount);
        assertEq(ngToken.totalSupply(), mintAmount);
        assertEq(reserveManager.getReserveRatio(), 10500);
    }

    function testMintFailsWithoutReserve() public {
        uint256 mintAmount = 10000 * 10e18;
        vm.prank(minter);
        vm.expectRevert();
        ngToken.mint(user, mintAmount);
    }

    function testBurnImprovesReserveRatio() public {
        uint256 reserves = 1050000 * 10e18;
        uint256 mintAmount = 1000000 * 10e18;

        vm.prank(attestor);
        reserveManager.updateReserves(reserves);
        vm.prank(minter);
        ngToken.mint(user, mintAmount);

        uint256 ratioBefore = reserveManager.getReserveRatio();

        vm.prank(user);
        ngToken.burn(100000 * 10e18);

        uint256 ratioAfter = reserveManager.getReserveRatio();

        assertTrue(ratioAfter > ratioBefore);
    }

    function testAdminCanSetMinimumReserveRatio() public {
        uint256 newRatio = 11000; // 110%

        vm.prank(admin);
        reserveManager.setMinimumReserveRatio(newRatio);

        assertEq(reserveManager.getMinimumReserveRatio(), newRatio);
    }

    function testRevertWhenNonAdmintSetRatio() public {
        vm.prank(user);
        vm.expectRevert();
        reserveManager.setMinimumReserveRatio(11000);
    }

    function testRevertWhenSettingBelowOrAboveMinimumAndMaximumRatio() public {
        vm.prank(admin);
        vm.expectRevert();
        reserveManager.setMinimumReserveRatio(9999);

        vm.prank(admin);
        vm.expectRevert();
        reserveManager.setMinimumReserveRatio(20001);
    }
}
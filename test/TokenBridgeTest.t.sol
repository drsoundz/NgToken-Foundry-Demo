//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {Test, console} from "forge-std/Test.sol";
import {TokenBridge} from "../src/TokenBridge.sol";
import {NgToken} from "../src/NgToken.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";

contract TokenBridgeTest is Test {
    TokenBridge public bridge;
    NgToken public ngToken;
    ERC20Mock public usdc;

    address public admin = makeAddr("admin");
    address public oracle = makeAddr("oracle");
    address public user = makeAddr("user1");
    address public feeCollector = makeAddr("feeCollector");

    uint256 constant EXCHANGE_RATE = 15000000; // 1500.0000 NGN per usd

    function setUp() public {
        // Deploy mock tokens
        ngToken = new NgToken(admin);
        usdc = new ERC20Mock();

        // Deploy bridge 
        vm.prank(admin);
        bridge = new TokenBridge(admin, address(ngToken), feeCollector);

        // Grant roles
        vm.startPrank(admin);
        bridge.grantRole(bridge.ORACLE_ROLE(), oracle);
        ngToken.grantRole(ngToken.MINTER_ROLE(), address(bridge));
        vm.stopPrank();

        // configure usdc
        vm.prank(admin);
        bridge.configureToken(address(usdc), true, EXCHANGE_RATE, 10 * 10**6, 10000 * 10**6, 100000 * 10**6);
        // Mint tokens to admin and users for liquidity operations
        usdc.mint(admin, 10000 * 10**6); // 10,000 USDC for admin
        usdc.mint(user, 10000 * 10**6); // 10,000 USDC for user
    }


    // Test constructor
    function testConstructor() public {
        vm.expectRevert("Admin address cannot be zero");
        new TokenBridge(address(0), address(ngToken), feeCollector);

        vm.expectRevert("NgToken address cannot be zero");
        new TokenBridge(admin, address(0), feeCollector);

        vm.expectRevert("Fee collector address cannot be zero");
        new TokenBridge(admin, address(ngToken), address(0));

        // Valid constructor
        TokenBridge newBridge = new TokenBridge(admin, address(ngToken), feeCollector);
        assertEq(newBridge.ngToken(), address(ngToken));
        assertEq(newBridge.feeCollector(), feeCollector);
        assertTrue(newBridge.hasRole(newBridge.DEFAULT_ADMIN_ROLE(), admin));
        assertEq(newBridge.swapFeeBps(), 30);
        assertEq(newBridge.maxRateChangeBps(), 1000);
    }

    // Test swapToNGT
    function testSwapToNGTHappyPath() public {
        uint256 amountIn = 100 * 10**6; // 100 units of the 18-decimal mock token
        uint256 expectedBase = (amountIn * EXCHANGE_RATE) / 10000; // RATE_PRECISION = 10000
        uint256 fee = (expectedBase * 30) / 10000;
        uint256 expectedOut = expectedBase - fee;

        vm.startPrank(user);
        usdc.approve(address(bridge), amountIn);
        uint256 amountOut = bridge.swapToNGT(address(usdc), amountIn);
        vm.stopPrank();

        assertEq(amountOut, expectedOut);
        assertEq(ngToken.balanceOf(user), expectedOut);
        assertEq(ngToken.balanceOf(feeCollector), fee);
        assertEq(usdc.balanceOf(address(bridge)), amountIn);
        assertEq(bridge.getTokenConfig(address(usdc)).liquidityBalance, amountIn);
    }

    function testSwapToNGTReverts() public {
        // Unsupported token
        vm.expectRevert("Token not supported for swapping");
        bridge.swapToNGT(address(0), 100);

        // Amount below min
        vm.prank(user);
        vm.expectRevert("Amount below minimum swap limit");
        bridge.swapToNGT(address(usdc), 5 * 10**6);

        // Amount above max
        vm.prank(user);
        vm.expectRevert("Amount above maximum swap limit");
        bridge.swapToNGT(address(usdc), 20000 * 10**6);

        // Insufficient approval
        vm.prank(user);
        vm.expectRevert(); // SafeERC20 revert
        bridge.swapToNGT(address(usdc), 100 * 10**6);

        // Paused
        vm.prank(admin);
        bridge.pause();
        vm.prank(user);
        usdc.approve(address(bridge), 100 * 10**6);
        vm.expectRevert();
        bridge.swapToNGT(address(usdc), 100 * 10**6);
    }

    // Test swapFromNGT
    function testSwapFromNGTHappyPath() public {
        // First add liquidity
        vm.startPrank(admin);
        usdc.approve(address(bridge), 1000 * 10**6);
        bridge.addLiquidity(address(usdc), 1000 * 10**6);
        vm.stopPrank();

        // Mint NGT to user
        uint256 amountIn = (100 * 10**6 * EXCHANGE_RATE) / 10000; // matches 100 token units out
        vm.prank(admin);
        ngToken.mint(user, amountIn);
        uint256 expectedBase = 100 * 10**6;
        uint256 fee = (expectedBase * 30) / 10000;
        uint256 expectedOut = expectedBase - fee;

        vm.startPrank(user);
        ngToken.approve(address(bridge), amountIn);
        uint256 amountOut = bridge.swapFromNGT(address(usdc), amountIn);
        vm.stopPrank();

        assertEq(amountOut, expectedOut);
        assertEq(usdc.balanceOf(user), 10000 * 10**6 + expectedOut);
        assertEq(usdc.balanceOf(feeCollector), fee);
        assertEq(ngToken.balanceOf(user), 0);
    }

    // Test quotes
    // function testGetQuoteToNGT() public view {
    //     uint256 amountIn = 100 * 10**6;
    //     (uint256 amountOut, uint256 fee) = bridge.getQuoteToNGT(address(usdc), amountIn);
    //     uint256 expectedBase = (amountIn * EXCHANGE_RATE) / 10000;
    //     expectedBase = (expectedBase * 10**(18 - 6)) / 10**6;
    //     uint256 expectedFee = (expectedBase * 30) / 10000;
    //     uint256 expectedOut = expectedBase - expectedFee;
    //     assertEq(amountOut, expectedOut);
    //     assertEq(fee, expectedFee);
    // }

    // function testGetQuoteFromNGT() public view {
    //     uint256 amountIn = 100 * 10**18;
    //     (uint256 amountOut, uint256 fee) = bridge.getQuoteFromNGT(address(usdc), amountIn);
    //     uint256 expectedBase = (amountIn * 10000) / EXCHANGE_RATE;
    //     expectedBase = (expectedBase * 10**6) / 10**18;
    //     uint256 expectedFee = (expectedBase * 30) / 10000;
    //     uint256 expectedOut = expectedBase - expectedFee;
    //     assertEq(amountOut, expectedOut);
    //     assertEq(fee, expectedFee);
    // }

    // Test updateExchangeRate
    function testUpdateExchangeRate() public {
        vm.warp(block.timestamp + 5 minutes);
        vm.prank(oracle);
        bridge.updateExchangeRate(address(usdc), 15100000); // New rate
        assertEq(bridge.getTokenConfig(address(usdc)).exchangeRate, 15100000);
    }

    function testUpdateExchangeRateReverts() public {
        // Non-oracle
        vm.expectRevert();
        bridge.updateExchangeRate(address(usdc), 15100000);

        // Disabled token
        ERC20Mock newToken = new ERC20Mock();
        vm.prank(admin);
        bridge.configureToken(address(newToken), false, EXCHANGE_RATE, 1, 1000, 10000);
        vm.prank(oracle);
        vm.expectRevert();
        bridge.updateExchangeRate(address(newToken), 15100000);

        // Too soon
        vm.warp(block.timestamp + 1 minutes);
        vm.prank(oracle);
        vm.expectRevert();
        bridge.updateExchangeRate(address(usdc), 15100001);
    }

    function testConfigureToken() public {
        ERC20Mock newToken = new ERC20Mock();
        vm.prank(admin);
        bridge.configureToken(address(newToken), true, 10000000, 1, 1000, 10000);
        TokenBridge.TokenConfig memory config = bridge.getTokenConfig(address(newToken));
        assertEq(config.tokenAddress, address(newToken));
        assertTrue(config.enabled);
        assertEq(config.exchangeRate, 10000000);
        assertEq(config.minSwapAmount, 1);
        assertEq(config.maxSwapAmount, 1000);
        assertEq(config.dailySwapLimit, 10000);
    }

    // Test liquidity management
    function testAddLiquidity() public {
        vm.startPrank(admin);
        usdc.approve(address(bridge), 100 * 10**6);
        bridge.addLiquidity(address(usdc), 100 * 10**6);
        vm.stopPrank();
    }

    function testRemoveLiquidity() public {
        address recipient = makeAddr("recipient");

        vm.startPrank(admin);
        usdc.approve(address(bridge), 100 * 10**6);
        bridge.addLiquidity(address(usdc), 100 * 10**6);
        bridge.removeLiquidity(address(usdc), 5 * 10**6, recipient);
        assertEq(bridge.getTokenConfig(address(usdc)).liquidityBalance, 95 * 10**6);
        assertEq(usdc.balanceOf(recipient), 5 * 10**6);
        vm.stopPrank();
    }

    // Test admin functions
    function testSetSwapFee() public {
        vm.prank(admin);
        bridge.setSwapFee(50);
        assertEq(bridge.swapFeeBps(), 50);
    }

    function testPauseUnpause() public {
        vm.prank(admin);
        bridge.pause();
        assertTrue(bridge.paused());

        vm.prank(admin);
        bridge.unpause();
        assertFalse(bridge.paused());
    }

    // Test view functions
    function testGetSupportedTokens() public view {
        address[] memory tokens = bridge.getSupportedTokens();
        assertEq(tokens.length, 1);
        assertEq(tokens[0], address(usdc));
    }

    function testGetUserSwapHistory() public {
        vm.startPrank(user);
        usdc.approve(address(bridge), 100 * 10**6);
        bridge.swapToNGT(address(usdc), 100 * 10**6);
        vm.stopPrank();

        uint256[] memory history = bridge.getUserSwapHistory(user);
        assertEq(history.length, 1);
        TokenBridge.SwapRecord memory record = bridge.getSwap(history[0]);
        assertEq(record.user, user);
        assertEq(record.tokenIn, address(usdc));
        assertEq(record.tokenOut, address(ngToken));
        assertEq(record.amountIn, 100 * 10**6);
    }
}
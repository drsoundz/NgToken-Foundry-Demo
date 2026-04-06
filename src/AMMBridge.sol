// SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/**
 * @title AMMBridge
 * @notice Automated Market Maker bridge for NGT ↔ Stablecoin swaps
 * @dev Uses constant product formula (x * y = k) like Uniswap V2
*/

contract AMMBridge is AccessControl, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using Math for uint256;

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    address public immutable ngToken;
    address public immutable stablecoin;
    uint256 public ngtReserve;
    uint256 public stablecoinReserve;
    uint256 public totalLiquidity;
    mapping(address => uint256) public liquidity;
    uint256 public constant FEE_BPS = 30; // 0.3% fee
    uint256 private constant BPS_DENOMINATOR = 10000;
    uint256 public constant MINIMUM_LIQUIDITY = 1000; // Minimum liquidity to prevent division by zero

    /*//////////////////////////////////////////////////////////////
                                EVENTS
    //////////////////////////////////////////////////////////////*/
    event LiquidityAdded(address indexed provider, uint256 ngtAmount, uint256 stablecoinAmount, uint256 lptokens);
    event LiquidityRemoved(address indexed provider, uint256 ngtAmount, uint256 stablecoinAmount, uint256 lptokens);
    event Swapped(address indexed user, address indexed tokenIn, address indexed tokenOut, uint256 amountIn, uint256 amountOut);

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor(address _ngToken, address _stableCoin, address admin) {
        require(_ngToken != address(0) && _stableCoin != address(0), "Invalid token addresses");
        ngToken = _ngToken;
        stablecoin = _stableCoin;
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
    }

    /*//////////////////////////////////////////////////////////////
                            LIQUIDITY MANAGEMENT
    //////////////////////////////////////////////////////////////*/
    /**
    * @notice Add liquidity to the pool
    * @param ngtAmount Amount of NGT tokens to add
    * @param stablecoinAmount Amount of stablecoins to add
    * @return liquidityMinted Amount of liquidity tokens minted to the provider
    */
    function addLiquidity(uint256 ngtAmount, uint256 stablecoinAmount) external nonReentrant returns (uint256 liquidityMinted) {
        require(ngtAmount > 0 && stablecoinAmount > 0, "AMMBridge: amounts must be > 0");
        if (totalLiquidity == 0) {
            // Initial liquidity provision
            liquidityMinted = Math.sqrt(ngtAmount * stablecoinAmount) - MINIMUM_LIQUIDITY;
            totalLiquidity = MINIMUM_LIQUIDITY; // Lock minimum liquidity
        } else {
            // Subsequent liquidity provision
            uint256 ngtLiquidity = (ngtAmount * totalLiquidity) / ngtReserve;
            uint256 stablecoinLiquidity = (stablecoinAmount * totalLiquidity) / stablecoinReserve;
            liquidityMinted = ngtLiquidity < stablecoinLiquidity ? ngtLiquidity : stablecoinLiquidity;
            require(liquidityMinted > 0, "AMMBridge: insufficient liquidity minted");
        }

        IERC20(ngToken).safeTransferFrom(msg.sender, address(this), ngtAmount);
        IERC20(stablecoin).safeTransferFrom(msg.sender, address(this), stablecoinAmount);
        ngtReserve += ngtAmount;
        stablecoinReserve += stablecoinAmount;
        liquidity[msg.sender] += liquidityMinted;
        totalLiquidity += liquidityMinted;
        emit LiquidityAdded(msg.sender, ngtAmount, stablecoinAmount, liquidityMinted);
    }

    /**
    * @notice Remove liquidity from the pool
    * @param liquidityAmount Amount of liquidity tokens to remove
    * @return ngtAmount Amount of NGT tokens removed
    * @return stablecoinAmount Amount of stablecoins removed
    */
    function removeLiquidity(uint256 liquidityAmount) external nonReentrant returns (uint256 ngtAmount, uint256 stablecoinAmount) {
        require(liquidityAmount > 0, "AMMBridge: amount must be > 0");
        require(liquidity[msg.sender] >= liquidityAmount, "AMMBridge: insufficient liquidity");

        ngtAmount = (liquidityAmount * ngtReserve) / totalLiquidity;
        stablecoinAmount = (liquidityAmount * stablecoinReserve) / totalLiquidity;

        require(ngtAmount > 0 && stablecoinAmount > 0, "AMMBridge: insufficient reserves");

        liquidity[msg.sender] -= liquidityAmount;
        totalLiquidity -= liquidityAmount;
        ngtReserve -= ngtAmount;
        stablecoinReserve -= stablecoinAmount;

        IERC20(ngToken).safeTransfer(msg.sender, ngtAmount);
        IERC20(stablecoin).safeTransfer(msg.sender, stablecoinAmount);

        emit LiquidityRemoved(msg.sender, ngtAmount, stablecoinAmount, liquidityAmount);
    }

    /*//////////////////////////////////////////////////////////////
                                SWAP LOGIC
    //////////////////////////////////////////////////////////////*/
    /**
    * @notice swap stablecoin for NGT tokens
    * @param stablecoinAmount Amount of stablecoins to swap
    * @param minNgtOut Minimum amount of NGT tokens expected (slippage protection)
    * @return ngtOut NGT received
    */
    function swapStablecoinForNGT(uint256 stablecoinAmount, uint256 minNgtOut) external nonReentrant returns (uint256 ngtOut) {
        require(stablecoinAmount > 0, "AMMBridge: amount must be > 0");
        ngtOut = getAmountOut(stablecoinAmount, stablecoinReserve, ngtReserve);
        require(ngtOut >= minNgtOut, "AMMBridge: slippage too high");

        IERC20(stablecoin).safeTransferFrom(msg.sender, address(this), stablecoinAmount);
        stablecoinReserve += stablecoinAmount;
        ngtReserve -= ngtOut;
        IERC20(ngToken).safeTransfer(msg.sender, ngtOut);

        emit Swapped(msg.sender, stablecoin, ngToken, stablecoinAmount, ngtOut);
    }

    /**
    * @notice swap NGT tokens for stablecoin
    * @param ngtAmount Amount of NGT tokens to swap
    * @param minStablecoinOut Minimum amount of stablecoins expected (slippage protection)
    * @return stablecoinOut Stablecoins received
    */
    function swapNGTForStablecoin(uint256 ngtAmount, uint256 minStablecoinOut) external nonReentrant returns (uint256 stablecoinOut) {
        require(ngtAmount > 0, "AMMBridge: amount must be > 0");
        stablecoinOut = getAmountOut(ngtAmount, ngtReserve, stablecoinReserve);
        require(stablecoinOut >= minStablecoinOut, "AMMBridge: slippage too high");
        IERC20(ngToken).safeTransferFrom(msg.sender, address(this), ngtAmount);
        ngtReserve += ngtAmount;
        stablecoinReserve -= stablecoinOut;
        IERC20(stablecoin).safeTransfer(msg.sender, stablecoinOut);
        emit Swapped(msg.sender, ngToken, stablecoin, ngtAmount, stablecoinOut);
    }

    /*//////////////////////////////////////////////////////////////
                        VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
    * @notice Calculate output amount for a swap(with fee)
    * @param amountIn Amount of input token
    * @param reserveIn Reserve of input token
    * @param reserveOut Reserve of output token
    * @return amountOut Amount of output token received
    */
    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256 amountOut) {
        require(amountIn > 0, "AMMBridge: amount must be > 0");
        require(reserveIn > 0 && reserveOut > 0, "AMMBridge: insufficient liquidity");

        uint256 amountInWithFee = (amountIn * (BPS_DENOMINATOR - FEE_BPS)) / BPS_DENOMINATOR;
        amountOut = (amountInWithFee * reserveOut) / (reserveIn + amountInWithFee);
    }

    function getExchangeRate() external view returns(uint256){
        if(stablecoinReserve == 0 || ngtReserve == 0){
            return 0;
        }
        return (ngtReserve * 1e18) / stablecoinReserve; // Price of 1 stablecoin in NGT (scaled by 1e18 for precision)
    }

    function getUserShare(address user) external view returns(uint256 ngt, uint256 stable, uint256 percentage){
        if(totalLiquidity == 0){
            return (0, 0, 0);
        }
        uint256 userLiquidity = liquidity[user];
        ngt = (userLiquidity * ngtReserve) / totalLiquidity;
        stable = (userLiquidity * stablecoinReserve) / totalLiquidity;
        percentage = (userLiquidity * 10000) / totalLiquidity; // User's share of the pool (scaled by 1e18 for precision)
    }
}
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {INgToken} from "./interfaces/INgToken.sol";

/**
 * @title TokenBridge
 * @author Eze Blessed.C
 * @notice Facilitates cross-chain transfers of the NgToken stablecoin. This contract allows users to lock their NgTokens on the source chain and mint corresponding tokens on the destination chain, and vice versa. It ensures secure and efficient token transfers while maintaining the integrity of the NgToken ecosystem across multiple blockchains.
 * @dev This is a simplified implementation for demonstration purposes.
 */
contract TokenBridge is AccessControl, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;

    /*//////////////////////////////////////////////////////////////
                            ROLE DEFINITIONS
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant ORACLE_ROLE = keccak256("ORACLE_ROLE");
    bytes32 public constant LIQUIDITY_MANAGER_ROLE = keccak256("LIQUIDITY_MANAGER_ROLE");

    /*//////////////////////////////////////////////////////////////
                            STRUCTS
    //////////////////////////////////////////////////////////////*/
    struct TokenConfig {
        address tokenAddress;       // ERC20 token address
        bool enabled;              // Is this token enabled for bridging
        uint256 exchangeRate;          // Exchange rate in basis points
        uint256 minSwapAmount;         // Minimum amount allowed for swapping
        uint256 maxSwapAmount;         // Maximum amount allowed for swapping
        uint256 dailySwapLimit;        // Daily swap limit for this token
        uint256 liquidityBalance;       // Current liquidity balance for this token
        uint256 lastRateUpdate;        // When rate was last updated
    }

    struct SwapRecord {
        address user;
        address tokenIn;    //Token user gave
        address tokenOut;  //Token user receives
        uint256 amountIn;
        uint256 amountOut;
        uint256 exchangeRate; // rate used for this swap
        uint256 timestamp;
        bool isToNGT; // true if swapping to NGT, false if swapping from NGT
    }

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    address public immutable ngToken;
    address[] public supportedTokens; 
    SwapRecord[] public swapHistory;
    address public feeCollector;

    uint256 public swapFeeBps;
    uint256 public constant MIN_RATE_UPDATE_INTERVAL = 5 minutes;
    uint256 public maxRateChangeBps;

    uint256 private constant BPS_DENOMINATOR = 10000;
    uint256 private constant RATE_PRECISION = 10000;

    mapping(address => TokenConfig) public tokenConfigs; 
    mapping(address => uint256[]) public userSwaps;
    mapping(address => mapping(uint256 => uint256)) public dailyVolume;
    
    SwapRecord[] public swapRecords;

    /*//////////////////////////////////////////////////////////////
                              EVENTS
    //////////////////////////////////////////////////////////////*/
    event TokenSwapped(
        address indexed user,
        address indexed tokenIn,
        address indexed tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        uint256 exchangeRate,
        uint256 fee,
        uint256 timestamp
    );
    
    event ExchangeRateUpdated(
        address indexed token,
        uint256 oldRate,
        uint256 newRate,
        uint256 timestamp
    );
    
    event TokenConfigured(
        address indexed token,
        bool enabled,
        uint256 minSwap,
        uint256 maxSwap,
        uint256 dailyLimit
    );
    
    event LiquidityAdded(
        address indexed token,
        uint256 amount,
        address indexed provider
    );
    
    event LiquidityRemoved(
        address indexed token,
        uint256 amount,
        address indexed recipient
    );

    /*//////////////////////////////////////////////////////////////
                            CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor(address _admin, address _ngToken, address _feeCollector){
        require(_admin != address(0), "Admin address cannot be zero");
        require(_ngToken != address(0), "NgToken address cannot be zero");
        require(_feeCollector != address(0), "Fee collector address cannot be zero");

        ngToken = _ngToken;
        feeCollector = _feeCollector;

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(ORACLE_ROLE, _admin);
        _grantRole(LIQUIDITY_MANAGER_ROLE, _admin);

        swapFeeBps = 30; // Default swap fee of 0.3%
        maxRateChangeBps = 1000; // Default max rate change of 5% per update
    }
    /*//////////////////////////////////////////////////////////////
                        SWAP FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @dev Swaps ERC20 token to NGT
     * @param tokenIn The token being swapped in
     * @param amountIn The amount of tokenIn being swapped
     * @return amountOut The amount of NGT received after swap
     */
    function swapToNGT(address tokenIn, uint256 amountIn) external whenNotPaused nonReentrant returns (uint256 amountOut) {
        TokenConfig storage config = tokenConfigs[tokenIn];
        require(config.enabled, "Token not supported for swapping");
        require(amountIn >= config.minSwapAmount, "Amount below minimum swap limit");
        require(amountIn <= config.maxSwapAmount, "Amount above maximum swap limit");

        uint256 today = block.timestamp / 1 days;
        require(dailyVolume[tokenIn][today] + amountIn <= config.dailySwapLimit, "Daily swap limit exceeded for this token");

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        uint256 baseAmount = (amountIn * config.exchangeRate) / RATE_PRECISION;
        baseAmount = _adjustedDecimals(baseAmount, IERC20Metadata(tokenIn).decimals(), 18); // Convert to 18 decimals for NGT
        uint256 fee = (baseAmount * swapFeeBps) / BPS_DENOMINATOR;
        amountOut = baseAmount - fee;

        config.liquidityBalance += amountIn;
        dailyVolume[tokenIn][today] += amountIn;

        INgToken(ngToken).mint(msg.sender, amountOut);

        if(fee > 0) {
            INgToken(ngToken).mint(feeCollector, fee);
        }

        _recordSwap(msg.sender, tokenIn, ngToken, amountIn, amountOut, config.exchangeRate, true);
        emit TokenSwapped(msg.sender, tokenIn, ngToken, amountIn, amountOut, config.exchangeRate, fee, block.timestamp);
    }

    function swapFromNGT(address tokenOut, uint256 amountIn) external whenNotPaused nonReentrant returns(uint256 amountOut){
        TokenConfig storage config = tokenConfigs[tokenOut];
        require(config.enabled, "TokenBridge: token not supported");

        uint256 baseAmount = (amountIn * RATE_PRECISION) / config.exchangeRate;
        baseAmount = _adjustedDecimals(baseAmount, 18, IERC20Metadata(tokenOut).decimals());

        require(baseAmount >= config.minSwapAmount, "TokenBridge: below minimum");
        require(baseAmount <= config.maxSwapAmount, "TokenBridge: above maximum");

        uint256 today = block.timestamp / 1 days;
        require(
            dailyVolume[tokenOut][today] + baseAmount <= config.dailySwapLimit,
            "TokenBridge: daily limit exceeded"
        );
        uint256 fee = (baseAmount * swapFeeBps) / BPS_DENOMINATOR;
        amountOut = baseAmount - fee;
        require(config.liquidityBalance >= amountOut, "TokenBridge: insufficient liquidity");
        INgToken(ngToken). burnFrom(msg.sender, amountIn);

        config.liquidityBalance -= amountOut;
        dailyVolume[tokenOut][today] += amountOut;
        IERC20(tokenOut).safeTransfer(msg.sender, amountOut);

        if(fee > 0) {
            IERC20(tokenOut).safeTransfer(feeCollector, fee);
            config.liquidityBalance -= fee;
        }
        _recordSwap(msg.sender, ngToken, tokenOut, amountIn, amountOut, config.exchangeRate, false);
        emit TokenSwapped(msg.sender, ngToken, tokenOut, amountIn, amountOut, config.exchangeRate, fee, block.timestamp);
    }

    function getQuoteToNGT(address tokenIn, uint256 amountIn) external view returns (uint256 amountOut, uint256 fee){
        TokenConfig memory config = tokenConfigs[tokenIn];
        require (config.enabled);
        uint256 baseAmount = (amountIn * config.exchangeRate) / RATE_PRECISION;
        baseAmount = _adjustedDecimals(baseAmount, IERC20Metadata(tokenIn).decimals(), 18);
        fee = (baseAmount * swapFeeBps) / BPS_DENOMINATOR;
        amountOut = baseAmount - fee;
    }

    function getQuoteFromNGT(address tokenOut, uint256 amountIn) external view returns(uint256 amountOut, uint256 fee){
        TokenConfig memory config = tokenConfigs[tokenOut];
        require(config.enabled);
        uint256 baseAmount = (amountIn * RATE_PRECISION) / config.exchangeRate;
        baseAmount = _adjustedDecimals(baseAmount, 18, IERC20Metadata(tokenOut).decimals());

        fee = (baseAmount * swapFeeBps) / BPS_DENOMINATOR;
        amountOut = baseAmount - fee;
    }


    /*//////////////////////////////////////////////////////////////
                        ORACLE FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice Update exchange rates for a token
     * @param token Token address
     * @param newRate new exchange rate (in basis point x 1000)
     */
    function updateExchangeRate(address token, uint256 newRate) external onlyRole(ORACLE_ROLE){
        TokenConfig storage config = tokenConfigs[token];
        require(config.enabled);
        require(newRate > 0);
        require(block.timestamp >= config.lastRateUpdate + MIN_RATE_UPDATE_INTERVAL);

        if (config.exchangeRate > 0) {
            uint256 change = newRate > config.exchangeRate
                ? newRate - config.exchangeRate
                : config.exchangeRate - newRate;
            uint256 changePercent = (change * BPS_DENOMINATOR) / config.exchangeRate;
            require(changePercent <= maxRateChangeBps, "TokenBridge: rate change too large");
        }

        uint256 oldRate = config.exchangeRate;
        config.exchangeRate = newRate;
        config.lastRateUpdate = block.timestamp;

        emit ExchangeRateUpdated(token, oldRate, newRate, block.timestamp);
    }



    /*//////////////////////////////////////////////////////////////
                    TOKEN CONFIGURATION FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function configureToken(address token, bool enabled, uint256 exchangeRate, uint256 minSwap, uint256 maxSwap, uint256 dailySwapLimit) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(token != address(0));
        require(token != ngToken);

        TokenConfig storage config = tokenConfigs[token];

        if(config.tokenAddress == address(0)){
            supportedTokens.push(token);
            config.tokenAddress = token;
        }

        config.enabled = enabled;
        config.exchangeRate = exchangeRate;
        config.minSwapAmount = minSwap;
        config.maxSwapAmount = maxSwap;
        config.dailySwapLimit = dailySwapLimit;
        config.lastRateUpdate = block.timestamp;

        emit TokenConfigured(token, enabled, minSwap, maxSwap, dailySwapLimit);
    }

    /*//////////////////////////////////////////////////////////////
                    LIQUIDITY MANAGEMENT FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function addLiquidity(address token, uint256 amount) external onlyRole(LIQUIDITY_MANAGER_ROLE) {
        TokenConfig storage config = tokenConfigs[token];
        require(config.enabled);

        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        config.liquidityBalance += amount;

        emit LiquidityAdded(token, amount, msg.sender);
    }

    function removeLiquidity(address token, uint256 amount, address recipient) external onlyRole(LIQUIDITY_MANAGER_ROLE){
        TokenConfig storage config = tokenConfigs[token];
        require(amount <= config.liquidityBalance);

        config.liquidityBalance -= amount;
        IERC20(token).safeTransfer(recipient, amount);

        emit LiquidityRemoved(token, amount, recipient);
    }


    /*//////////////////////////////////////////////////////////////
                        ADMIN FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function setSwapFee(uint256 _feeBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(_feeBps <= 500, "TokenBridge: fee too high"); // Max 5%
        swapFeeBps = _feeBps;
    }

    function setMaxRateChange(uint256 _maxChangeBps) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(_maxChangeBps <= 5000, "TokenBridge: max change too high"); // Max 50%
        maxRateChangeBps = _maxChangeBps;
    }

    function setFeeCollector(address _feeCollector) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(_feeCollector != address(0), "TokenBridge: invalid address");
        feeCollector = _feeCollector;
    }

    function pause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(DEFAULT_ADMIN_ROLE) {
        _unpause();
    }

    /*//////////////////////////////////////////////////////////////
                        INTERNAL HELPERS
    //////////////////////////////////////////////////////////////*/
    function _adjustedDecimals(uint256 amount, uint8 fromDecimals, uint8 toDecimals) internal pure returns (uint256) {
        if (fromDecimals == toDecimals) {
            return amount;
        } else if (fromDecimals < toDecimals) {
            return amount * (10 ** (toDecimals - fromDecimals));
        } else {
            return amount / (10 ** (fromDecimals - toDecimals));
        }
    }

    function _recordSwap(address user, address tokenIn, address tokenOut, uint256 amountIn, uint256 amountOut, uint256 rate, bool isToNGT) internal {
        uint256 swapId = swapHistory.length;

        swapHistory.push(SwapRecord({
            user: user,
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            amountIn: amountIn,
            amountOut: amountOut,
            exchangeRate: rate,
            timestamp: block.timestamp,
            isToNGT: isToNGT
        }));
        userSwaps[user].push(swapId);
    }


    /*//////////////////////////////////////////////////////////////
                        VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function getSupportedTokens() external view returns (address[] memory) {
        return supportedTokens;
    }

    function getTokenConfig(address token) external view returns (TokenConfig memory) {
        return tokenConfigs[token];
    }

    function getUserSwapHistory(address user) external view returns (uint256[] memory) {
        return userSwaps[user];
    }

    function getSwap(uint256 index) external view returns (SwapRecord memory) {
        return swapHistory[index];
    }
}
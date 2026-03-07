//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {IReserveManager} from "./interfaces/IReserveManager.sol";

/**
 * @title NgToken - Nigerian Naira Stablecoin
 * @dev Eze Blessed.C
 * @notice A simple ERC20 token representing the Nigerian Naira, pegged 1:1 to the Naira. This contract is for demonstration purposes and should not be used in production without proper security audits and regulatory compliance.
 * @dev Take note of current milestone reached from readme.md file.
 */

contract NgToken is ERC20, AccessControl, Pausable {
    /*//////////////////////////////////////////////////////////////
                                 ERRORS
    //////////////////////////////////////////////////////////////*/
    error NgToken__NotAdmin();
    error NgToken__AmountMustBeGreaterThanZero();
    error NgToken__BurnAmountExceedsBalance();
    error NgToken__ReserveManagerCannotBeAddressZero();

    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/
    event TokensMinted(address indexed to, uint256 amount, uint256 timestamp);
    event TokensBurned(address indexed from, uint256 amount, uint256 timestamp);
    event ReserveManagerUpdated(address indexed oldManager, address indexed newManager);
    event TokensMintedWithReserveRatio(address indexed to, uint256 amount, uint256 reserveRatio, uint256 timestamp);

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    address public reserveManager;


    /*//////////////////////////////////////////////////////////////
                            ROLE DEFINITIONS
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");
    
    /*//////////////////////////////////////////////////////////////
                              CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor(address admin) ERC20("Naira Token", "NGT"){
        if (admin == address(0)){
            revert NgToken__NotAdmin();
        }
        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(MINTER_ROLE, admin);
        _grantRole(PAUSER_ROLE, admin);
    }

    /*//////////////////////////////////////////////////////////////
                             ADMIN FUNCTION
    //////////////////////////////////////////////////////////////*/
    function updateReserveManager(address newReserveManager) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (newReserveManager == address(0)){
            revert NgToken__ReserveManagerCannotBeAddressZero();
        }
        address oldManager = reserveManager;
        reserveManager = newReserveManager;
        emit ReserveManagerUpdated(oldManager, newReserveManager);
    }
    /*//////////////////////////////////////////////////////////////
                           EXTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice Mints new Naira tokens to a specified address. Only accounts with the MINTER_ROLE can call this function.
     * @param to The address to receive the minted tokens.
     * @param amount The amount of tokens to mint (in smallest unit, e.g.,
     */
    function mint(address to, uint256 amount) external onlyRole(MINTER_ROLE) whenNotPaused{
        require(to != address(0));
        require(amount > 0);
        if (reserveManager != address(0)){
            (bool allowed, string memory reason) = IReserveManager(reserveManager).canMint(amount);
            require(allowed, string(abi.encodePacked("Minting not allowed: ", reason)));
        }
            
        _mint(to, amount);

        uint256 reserveRatio = 0;
        if (reserveManager != address(0)){
            reserveRatio = IReserveManager(reserveManager).getReserveRatio();
        }
        emit TokensMintedWithReserveRatio(to, amount, reserveRatio, block.timestamp);
    }

    function burn(uint256 amount) external whenNotPaused{
        require(amount > 0, "Amount must be greater than zero");
        if (balanceOf(msg.sender) < amount) {
            revert NgToken__BurnAmountExceedsBalance();
        }
        _burn(msg.sender, amount);
        emit TokensBurned(msg.sender, amount, block.timestamp);
    }

    function burnFrom(address from, uint256 amount) external whenNotPaused{
        if (amount <= 0) {
            revert NgToken__AmountMustBeGreaterThanZero();
        }
        if (balanceOf(from) < amount) {
            revert NgToken__BurnAmountExceedsBalance();
        }
        _spendAllowance(from, msg.sender, amount);
        _burn(from, amount);
        emit TokensBurned(from, amount, block.timestamp);
    }

    /**
     * @notice Pauses all token transfers (emergency use only)
     * 
     * WHEN TO USE:
     * - Critical bug discovered
     * - Suspicious activity detected
     * - Coordinated attack in progress
     * - Regulatory requirement
     * 
     * WHAT IT DOES:
     * - Blocks all transfers, mints, and burns
     * - Does NOT freeze individual balances (those remain visible)
     * - Reversible via unpause()
     * 
     * @dev Only PAUSER_ROLE can call this
     * 
     */
    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    /**
     * @notice Unpauses token transfers
     * 
     * REQUIREMENTS BEFORE UNPAUSING:
     * - Issue that caused pause must be resolved
     * - Security team has approved
     * - Communication sent to users
     * 
     * @dev Only PAUSER_ROLE can call this
     */
    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
    }
    /*//////////////////////////////////////////////////////////////
                            GETTER FUNCTION
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice checks how much can be minted 
     * @return maxMintable The maximum amount of Naira tokens that can be minted based on current reserves
     */
    function getMaxMintableAmount() external view returns (uint256 maxMintable) {
        if (reserveManager == address(0)) {
            return type(uint256).max; // No reserve manager means no limit
        }
        IReserveManager manager = IReserveManager(reserveManager);
        uint256 reserve = manager.getTotalReserve();
        uint256 minRatio = manager.getMinimumReserveRatio();
        uint256 currentSupply = totalSupply();

        uint256 maxSupply = (reserve * 10000) / minRatio; // Calculate max supply based on minimum reserve ratio

        if (currentSupply >= maxSupply) {
            return 0;
        }

        maxMintable = maxSupply - currentSupply;
        return maxMintable;
    }

    function getReserveRatio() external view returns (uint256 reserveRatio) {
        if (reserveManager == address(0)) {
            return 0; // No reserve manager means no ratio
        }
        IReserveManager manager = IReserveManager(reserveManager);
        return manager.getReserveRatio();
    }
}
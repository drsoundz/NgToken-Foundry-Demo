//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {IReserveManager} from "./interfaces/IReserveManager.sol";

/**
 * @title ReserveManager
 * @author Eze Blessed.C
 * @notice Manages NGN reserves backing the NgToken stablecoin. This contract is responsible for tracking the total reserves, allowing authorized entities to update the reserve balance, and ensuring that the NgToken is fully backed by reserves at all times.
 * @dev This is a simplified implementation for demonstration purposes.
 */

contract ReserveManager is IReserveManager, AccessControl {
    /*//////////////////////////////////////////////////////////////
                            ROLE DEFINITION
    //////////////////////////////////////////////////////////////*/
    bytes32 public constant ATTESTOR_ROLE = keccak256("ATTESTOR_ROLE");
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    /*//////////////////////////////////////////////////////////////
                            STATE VARIABLES
    //////////////////////////////////////////////////////////////*/
    address public immutable ngTokenAddress;
    uint256 public totalReserve;
    uint256 public minimumReserveRatio;
    uint256 public lastUpdatedTimestamp;
    bool public paused;

    uint256 private constant BASIS_POINT = 10000;
    uint256 private constant MAX_UPDATE_INTERVAL = 24 hours;

    /*//////////////////////////////////////////////////////////////
                              CONSTRUCTOR
    //////////////////////////////////////////////////////////////*/
    constructor (address _admin, address _ngTokenAddress, uint256 _minimumReserveRatio){
        require(_admin != address(0));
        require(_ngTokenAddress != address(0));
        require(_minimumReserveRatio >= BASIS_POINT);
        require(_minimumReserveRatio <= 20000);

        ngTokenAddress = _ngTokenAddress;
        minimumReserveRatio = _minimumReserveRatio;

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(ATTESTOR_ROLE, _admin);
        _grantRole(PAUSER_ROLE, _admin);

        totalReserve = 0;
        lastUpdatedTimestamp = block.timestamp;
        paused = false;
    }

    /*//////////////////////////////////////////////////////////////
                            PUBLIC FUNCTION
    //////////////////////////////////////////////////////////////*/
    /**
     * @notice checks if minting the specified amount would be allowed
     * @param amount The amount of NgTokens to be minted
     * @return allowed True if reserve is sufficient
     */
    function canMint(uint256 amount) external view returns (bool allowed, string memory reason) {
        if (paused) {
            return (false, "Reserve updates paused");
        }
        if (block.timestamp > lastUpdatedTimestamp + MAX_UPDATE_INTERVAL) {
            return (false, "Reserve data stale (>24h)");
        }
        uint256 currentSupply = _getTokenSupply();
        uint256 newSupply = currentSupply + amount;
        uint256 requiredReserve = (newSupply * minimumReserveRatio) / BASIS_POINT;

        if (totalReserve < requiredReserve) {
            uint256 deficit = requiredReserve - totalReserve;
            return (false, string(abi.encodePacked("Insufficient reserves. Need ", _toString(deficit), " more NGT")));
        }
        return (true, "");
    }




    function updateReserves(uint256 newReserveAmount) external onlyRole(ATTESTOR_ROLE) {
        require(!paused, "paused");

        uint256 oldReserveAmount = totalReserve;

        // update state
        totalReserve = newReserveAmount;
        lastUpdatedTimestamp = block.timestamp;

        uint256 supply = _getTokenSupply();
        uint256 newRatio = supply == 0
            ? type(uint256).max
            : (newReserveAmount * BASIS_POINT) / supply;

        // emit interface-compatible event
        emit ReservesUpdated(newReserveAmount, oldReserveAmount, newRatio, msg.sender, block.timestamp);
    }

    function setMinimumReserveRatio(uint256 newRatio) external onlyRole(DEFAULT_ADMIN_ROLE){
        require(
            newRatio >= BASIS_POINT
        );
        require(
            newRatio <= 20000
        );
        
        minimumReserveRatio = newRatio;
    }

    function pause() external onlyRole(PAUSER_ROLE) {
        paused = true;
    }

    function unpause() external onlyRole(PAUSER_ROLE){
        paused = false;
    }

    
    /*//////////////////////////////////////////////////////////////
                            HELPER/GETTER FUNCTION
    //////////////////////////////////////////////////////////////*/
    function _getTokenSupply() internal view returns (uint256 supply){
        (bool success, bytes memory data) = ngTokenAddress.staticcall(abi.encodeWithSignature("totalSupply()"));
        require(success, "ReserveManager: failed to get token supply");
        supply = abi.decode(data, (uint256));
    }

    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) {
            return "0";
        }
        
        uint256 temp = value;
        uint256 digits;
        
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        
        bytes memory buffer = new bytes(digits);
        
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + uint256(value % 10)));
            value /= 10;
        }
        
        return string(buffer);
    }

    function getReserveRatio() external view returns (uint256 ratio) {
        uint256 supply = _getTokenSupply();
        if (supply == 0) {
            return type(uint256).max;
        }
        ratio = (totalReserve * BASIS_POINT) / supply;
    }

    function getTotalReserve() external view returns (uint256 total) {
        return totalReserve;
    }

    function getMinimumReserveRatio() external view returns (uint256 ratio) {
        return minimumReserveRatio;
    }

    function getTokenAddress() external view returns (address token) {
        return ngTokenAddress;
    }

    function getTimeSinceLastUpdate() external view returns (uint256 secondsSinceUpdate) {
        return (block.timestamp - lastUpdatedTimestamp);
    }
}
//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

interface IReserveManager {
    /*//////////////////////////////////////////////////////////////
                                 EVENTS
    //////////////////////////////////////////////////////////////*/
    event ReservesUpdated(
        uint256 indexed newReserveAmount,
        uint256 oldReserveAmount,
        uint256 reserveRatio,
        address indexed attestor,
        uint256 timestamp
    );
    event MinimumReserveRatioUpdated(uint256 newRatio, uint256 oldRatio);
    event MintBlockedInsufficientReserves(
        uint256 attemptedAmount,
        uint256 requiredReserves,
        uint256 actualReserves
    );
    /*//////////////////////////////////////////////////////////////
                            FUNCTIONS
    //////////////////////////////////////////////////////////////*/
    function canMint(uint256 amount) external view returns (bool allowed, string memory reason);
    function getReserveRatio() external view returns (uint256 ratio);
    function getTotalReserve() external view returns (uint256 total);
    function getMinimumReserveRatio() external view returns (uint256 ratio);
    function getTokenAddress() external view returns (address token);
    function updateReserves(uint256 newReserveAmount) external;
    function setMinimumReserveRatio(uint256 newRatio) external; 
}
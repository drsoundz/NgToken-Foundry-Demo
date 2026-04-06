// SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

interface IKYCRegistry {
    function isVerified(address user) external view returns (bool);
    function checkDepositLimit(address user, uint256 amount) external view returns (bool);
    function checkWithdrawalLimit(address user, uint256 amount) external view returns (bool);
    function recordDeposit(address user, uint256 amount) external;
    function recordWithdrawal(address user, uint256 amount) external;
}
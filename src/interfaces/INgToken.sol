//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

interface INgToken {
    function mint(address to, uint256 amount) external;
    function burnFrom(address from, uint256 amount) external;
}
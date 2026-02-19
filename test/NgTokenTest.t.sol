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
}
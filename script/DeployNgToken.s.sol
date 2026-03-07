//SPDX-License-Identifier: MIT
pragma solidity ^0.8.16;

import {Script, console} from "forge-std/Script.sol";
import {NgToken} from "../src/NgToken.sol";
import {ReserveManager} from "../src/ReserveManager.sol";
import {ReserveAttestation} from "../src/ReserveAttestation.sol";

contract DeployNgToken is Script {
    function run() external {
        address admin = vm.envAddress("ADMIN_ADDRESS");
        uint256 minRatio = vm.envOr("MINIMUM_RESERVE_RATIO", uint256(10500)); // default to 105% if not set
        address existingToken = vm.envOr("EXISTING_NGT_ADDRESS", address(0));

        console.log("Admin Address:", admin);
        console.log("Minimum Reserve Ratio (in basis points):", minRatio);

        if (existingToken != address(0)) {
            console.log("Using existing NgToken at address:", existingToken);
        } else {
            console.log("Mode: FRESH deployment");
        }

        vm.startBroadcast();
        NgToken ngToken;
        if (existingToken != address(0)) {
            ngToken = NgToken(existingToken);
        } else {
            ngToken = new NgToken(admin);
            console.log("NgToken deployed at:", address(ngToken));
        }
        ReserveAttestation reserveAttestation = new ReserveAttestation(admin);
        console.log("ReserveAttestation deployed at:", address(reserveAttestation));
        ReserveManager reserveManager = new ReserveManager(admin, address(ngToken), minRatio);
        console.log("ReserveManager deployed at:", address(reserveManager));
        ngToken.updateReserveManager(address(reserveManager));
        vm.stopBroadcast();
    }
}
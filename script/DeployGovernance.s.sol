// SPDX-License-Identifier: MIT
pragma solidity 0.8.27;

import {Script, console} from "forge-std/Script.sol";
import {GovernanceContract} from "../src/GovernanceContract.sol";
import {Upgrades} from "@openzeppelin-foundry-upgrades/Upgrades.sol";

contract DeployGovernance is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address votingToken = vm.envAddress("VOTING_TOKEN");
        address admin = vm.envAddress("ADMIN_ADDRESS");

        vm.startBroadcast(deployerPrivateKey);

        console.log("Deploying GovernanceContract...");
        console.log("Voting Token:", votingToken);
        console.log("Admin Address:", admin);

        // Deploy as upgradeable proxy
        address payable proxyAddress = payable(Upgrades.deployTransparentProxy(
            "GovernanceContract.sol",
            admin,
            abi.encodeCall(
                GovernanceContract.initialize,
                (votingToken, admin)
            )
        ));

        console.log("GovernanceContract deployed at:", proxyAddress);

        vm.stopBroadcast();
    }
}

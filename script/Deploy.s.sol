// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {FramedSubscriptionNFT} from "../src/FramedSubscriptionNFT.sol";
import {FramedPaymentSplitter} from "../src/FramedPaymentSplitter.sol";

contract DeployScript is Script {
    // Base Mainnet USDC
    address constant USDC_BASE_MAINNET = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;
    // Base Sepolia USDC
    address constant USDC_BASE_SEPOLIA = 0x036CbD53842c5426634e7929541eC2318f3dCF7e;

    function run() public {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address platformAddress = vm.envAddress("PLATFORM_ADDRESS");
        address usdcAddress = vm.envOr("USDC_ADDRESS", USDC_BASE_SEPOLIA);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy PaymentSplitter first
        FramedPaymentSplitter splitter = new FramedPaymentSplitter(usdcAddress, platformAddress);
        console.log("FramedPaymentSplitter deployed at:", address(splitter));

        // Deploy SubscriptionNFT
        FramedSubscriptionNFT nft = new FramedSubscriptionNFT(usdcAddress, address(splitter));
        console.log("FramedSubscriptionNFT deployed at:", address(nft));

        // Authorize NFT contract to call distribute on splitter
        splitter.setAuthorizedCaller(address(nft), true);
        console.log("NFT authorized as caller on splitter");

        vm.stopBroadcast();

        console.log("\nDeployment complete!");
        console.log("USDC:", usdcAddress);
        console.log("Platform:", platformAddress);
    }
}

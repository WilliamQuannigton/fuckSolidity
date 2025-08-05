// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "forge-std/Script.sol";
import "../src/task3/NftAuction.sol";
import "../src/task3/NftAuctionFactory.sol";

contract DeployNftAuctionSimpleScript is Script {
    function run() external {
        string memory privateKeyString = vm.envString("PRIVATE_KEY");
        uint256 deployerPrivateKey;
        
        // 处理私钥格式（支持带或不带0x前缀）
        if (bytes(privateKeyString).length == 64) {
            // 64位十六进制字符，需要添加0x前缀
            deployerPrivateKey = vm.parseUint(string.concat("0x", privateKeyString));
        } else if (bytes(privateKeyString).length == 66 && bytes(privateKeyString)[0] == 0x30 && bytes(privateKeyString)[1] == 0x78) {
            // 已经带0x前缀
            deployerPrivateKey = vm.parseUint(privateKeyString);
        } else {
            revert("Invalid private key format. Expected 64 hex characters with or without 0x prefix");
        }
        
        address deployer = vm.addr(deployerPrivateKey);
        
        console.log("Deploying contracts to Sepolia testnet...");
        console.log("Deployer address:", deployer);
        
        vm.startBroadcast(deployerPrivateKey);

        // Sepolia测试网地址
        address ccipRouter = 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59;
        address linkToken = 0x779877A7B0D9E8603169DdbD7836e478b4624789;
        
        // 1. 部署NftAuction合约
        console.log("Deploying NftAuction contract...");
        NftAuction nftAuction = new NftAuction(ccipRouter, linkToken);
        console.log("NftAuction deployed at:", address(nftAuction));
        
        // 2. 部署NftAuctionFactory合约
        console.log("Deploying NftAuctionFactory contract...");
        NftAuctionFactory factory = new NftAuctionFactory(address(nftAuction), ccipRouter, linkToken);
        console.log("NftAuctionFactory deployed at:", address(factory));
        
        // 3. 基本配置
        console.log("Configuring contracts...");
        
        // 设置手续费收集者
        nftAuction.setFeeCollector(deployer);
        
        // 设置ETH价格预言机 (Sepolia)
        address ethPriceFeed = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
        nftAuction.setPriceFeed(address(0), ethPriceFeed);
        
        // 设置允许的链
        uint64 sepoliaChainSelector = 16015286601757825753;
        nftAuction.allowlistSourceChain(sepoliaChainSelector, true);
        nftAuction.allowlistDestinationChain(sepoliaChainSelector, true);
        nftAuction.setChainName(sepoliaChainSelector, "Ethereum Sepolia");
        
        // 授权Factory
        nftAuction.authorizeFactoryTransfer(address(factory), address(0), 0);
        
        vm.stopBroadcast();
        
        console.log("\n=== Deployment Summary ===");
        console.log("NftAuction:", address(nftAuction));
        console.log("NftAuctionFactory:", address(factory));
        console.log("Fee Collector:", deployer);
        console.log("CCIP Router:", ccipRouter);
        console.log("LINK Token:", linkToken);
        console.log("ETH Price Feed:", ethPriceFeed);
        console.log("\nDeployment completed successfully!");
    }
} 
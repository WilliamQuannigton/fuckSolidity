// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "forge-std/Script.sol";
import "../src/task3/NftAuction.sol";
import "../src/task3/NftAuctionFactory.sol";

contract DeployNftAuctionScript is Script {
    // Sepolia测试网配置
    address public constant SEPOLIA_CCIP_ROUTER = 0x0BF3dE8c5D3e8A2B34D2BEeB17ABfCeBaf363A59;
    address public constant SEPOLIA_LINK_TOKEN = 0x779877A7B0D9E8603169DdbD7836e478b4624789;
    
    // 价格预言机地址 (Sepolia测试网)
    address public constant ETH_USD_PRICE_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306; // ETH/USD
    address public constant USDC_USD_PRICE_FEED = 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E; // 需要替换为实际的USDC/USD价格预言机
    
    // 手续费收集者地址 (可以设置为部署者地址)
    address public feeCollector;
    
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
        
        // 设置手续费收集者为部署者
        feeCollector = deployer;
        
        console.log("Deploying contracts to Sepolia testnet...");
        console.log("Deployer address:", deployer);
        console.log("Fee collector:", feeCollector);
        
        vm.startBroadcast(deployerPrivateKey);

        // 1. 部署NftAuction合约
        console.log("Deploying NftAuction contract...");
        NftAuction nftAuction = new NftAuction(SEPOLIA_CCIP_ROUTER, SEPOLIA_LINK_TOKEN);
        console.log("NftAuction deployed at:", address(nftAuction));
        
        // 2. 部署NftAuctionFactory合约
        console.log("Deploying NftAuctionFactory contract...");
        NftAuctionFactory factory = new NftAuctionFactory(address(nftAuction), SEPOLIA_CCIP_ROUTER, SEPOLIA_LINK_TOKEN);
        console.log("NftAuctionFactory deployed at:", address(factory));
        
        // 3. 配置NftAuction合约
        console.log("Configuring NftAuction contract...");
        
        // 设置手续费收集者
        nftAuction.setFeeCollector(feeCollector);
        console.log("Fee collector set to:", feeCollector);
        
        // 设置价格预言机
        nftAuction.setPriceFeed(address(0), ETH_USD_PRICE_FEED); // ETH
        console.log("ETH price feed set to:", ETH_USD_PRICE_FEED);
        
        // 设置USDC价格预言机 (如果有的话)
        // nftAuction.setPriceFeed(USDC_ADDRESS, USDC_USD_PRICE_FEED);
        // console.log("USDC price feed set to:", USDC_USD_PRICE_FEED);
        
        // 设置允许的源链和目标链 (示例)
        nftAuction.allowlistSourceChain(16015286601757825753, true); // Ethereum Sepolia
        nftAuction.allowlistDestinationChain(16015286601757825753, true); // Ethereum Sepolia
        console.log("Chain allowlists configured");
        
        // 设置链名称
        nftAuction.setChainName(16015286601757825753, "Ethereum Sepolia");
        console.log("Chain names configured");
        
        // 4. 授权Factory合约可以转移NFT (暂时跳过，因为需要具体的NFT合约地址)
        // nftAuction.authorizeFactoryTransfer(address(factory), address(0), 0); // 授权所有NFT合约
        console.log("Factory transfer authorization skipped (requires specific NFT contract)");
        
        vm.stopBroadcast();
        
        console.log("\n=== Deployment Summary ===");
        console.log("NftAuction:", address(nftAuction));
        console.log("NftAuctionFactory:", address(factory));
        console.log("Fee Collector:", feeCollector);
        console.log("CCIP Router:", SEPOLIA_CCIP_ROUTER);
        console.log("LINK Token:", SEPOLIA_LINK_TOKEN);
        console.log("ETH Price Feed:", ETH_USD_PRICE_FEED);
        console.log("\nDeployment completed successfully!");
    }
} 
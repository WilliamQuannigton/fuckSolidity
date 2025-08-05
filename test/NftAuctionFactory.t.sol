// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "forge-std/Test.sol";
import "../src/task3/NftAuctionFactory.sol";
import "./MockNFT.sol";
import "./MockERC20.sol";
import "./MockPriceFeed.sol";

contract NftAuctionFactoryTest is Test {
    NftAuctionFactory public factory;
    MockNFT public nft;
    MockERC20 public token;
    MockPriceFeed public priceFeed;
    
    address public owner = address(1);
    address public seller = address(2);
    address public bidder1 = address(3);
    address public bidder2 = address(4);
    
    // Mock CCIP addresses
    address public ccipRouter = address(0x100);
    address public linkToken = address(0x200);
    
    uint256 public tokenId = 0;
    uint256 public startingPrice = 1000;
    uint256 public duration = 1 hours;
    uint64 public sourceChainSelector = 16015286601757825753; // Ethereum Sepolia

    event AuctionCreated(
        uint256 indexed auctionId, 
        address indexed seller, 
        address indexed nftContract, 
        uint256 tokenId, 
        uint256 startingPrice, 
        uint256 duration, 
        address tokenAddress,
        address auctionAddress
    );

    function setUp() public {
        vm.startPrank(owner);
        
        // 部署合约
        factory = new NftAuctionFactory(owner, ccipRouter, linkToken);
        nft = new MockNFT();
        token = new MockERC20("MockToken", "MTK");
        priceFeed = new MockPriceFeed(100000000, 8); // $1.00 with 8 decimals
        
        // 铸造NFT给卖家
        nft.mint(seller);
        
        // 铸造代币给竞拍者
        token.mint(bidder1, 10000);
        token.mint(bidder2, 10000);
        
        vm.stopPrank();
    }

    // ============ 构造函数测试 ============
    function testConstructor() public view {
        assertEq(factory.owner(), owner);
        assertEq(factory.ccipRouter(), ccipRouter);
        assertEq(factory.linkToken(), linkToken);
        assertEq(factory.getAuctionCount(), 0);
    }

    // ============ 创建拍卖测试 ============
    function testCreateAuction() public {
        vm.startPrank(seller);
        
        // 授权NFT转移
        nft.approve(address(factory), tokenId);
        
        // 创建拍卖
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0), // ETH
            sourceChainSelector
        );
        
        // 验证拍卖信息
        address[] memory auctions = factory.getAuctions();
        assertEq(auctions.length, 1);
        
        address auctionAddress = factory.getAuction(0);
        assertEq(auctionAddress, auctions[0]);
        
        address auctionByNFT = factory.getAuctionByNFT(address(nft), tokenId);
        assertEq(auctionByNFT, auctionAddress);
        
        // 验证NFT已转移到拍卖合约
        assertEq(nft.ownerOf(tokenId), auctionAddress);
        
        // 验证拍卖记录状态
        assertTrue(factory.hasActiveAuction(address(nft), tokenId));
        
        vm.stopPrank();
    }

    function testCreateAuctionWithToken() public {
        vm.startPrank(seller);
        
        // 授权NFT转移
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(token),
            sourceChainSelector
        );
        
        // 验证拍卖信息
        address auctionAddress = factory.getAuction(0);
        assertEq(auctionAddress, factory.getAuctionByNFT(address(nft), tokenId));
        
        vm.stopPrank();
    }

    function testCreateAuctionInvalidNFTContract() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        vm.expectRevert("Invalid NFT contract");
        factory.createAuction(
            address(0), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        vm.stopPrank();
    }

    function testCreateAuctionInvalidPrice() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        vm.expectRevert("Starting price must be greater than 0");
        factory.createAuction(
            address(nft), 
            tokenId, 
            0, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        vm.stopPrank();
    }

    function testCreateAuctionInvalidDuration() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        vm.expectRevert("Duration must be greater than 10 minutes");
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            5 minutes, 
            address(0),
            sourceChainSelector
        );
        
        vm.stopPrank();
    }

    function testCreateAuctionNFTAlreadyHasAuction() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        // 创建第一个拍卖
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        // 尝试为同一个NFT创建第二个拍卖
        vm.expectRevert("NFT already has an auction");
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        vm.stopPrank();
    }

    function testCreateAuctionNotNFTOwner() public {
        vm.startPrank(bidder1);
        
        // bidder1 不是NFT的所有者
        vm.expectRevert("Not the owner of NFT");
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        vm.stopPrank();
    }

    // ============ 查询功能测试 ============
    function testGetAuctions() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        address[] memory auctions = factory.getAuctions();
        assertEq(auctions.length, 1);
        assertEq(auctions[0], factory.getAuction(0));
        
        vm.stopPrank();
    }

    function testGetAuction() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        address auctionAddress = factory.getAuction(0);
        assertEq(auctionAddress, factory.getAuctions()[0]);
        
        vm.stopPrank();
    }

    function testGetAuctionInvalidId() public {
        vm.expectRevert("Auction does not exist");
        factory.getAuction(0);
    }

    function testGetAuctionByNFT() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        address auctionAddress = factory.getAuctionByNFT(address(nft), tokenId);
        assertEq(auctionAddress, factory.getAuction(0));
        
        // 测试不存在的NFT
        assertEq(factory.getAuctionByNFT(address(nft), 999), address(0));
        
        vm.stopPrank();
    }

    function testGetAuctionCount() public view {
        assertEq(factory.getAuctionCount(), 0);
    }

    function testGetAuctionCountAfterCreation() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        assertEq(factory.getAuctionCount(), 1);
        
        vm.stopPrank();
    }

    function testHasActiveAuction() public {
        // 初始状态没有拍卖
        assertFalse(factory.hasActiveAuction(address(nft), tokenId));
        
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        // 创建后有活跃拍卖
        assertTrue(factory.hasActiveAuction(address(nft), tokenId));
        
        vm.stopPrank();
    }

    // ============ 管理功能测试 ============
    function testRemoveFinishedAuction() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        assertTrue(factory.hasActiveAuction(address(nft), tokenId));
        vm.stopPrank();
        
        // 只有所有者可以移除
        vm.startPrank(owner);
        factory.removeFinishedAuction(address(nft), tokenId);
        
        assertFalse(factory.hasActiveAuction(address(nft), tokenId));
        assertEq(factory.getAuctionByNFT(address(nft), tokenId), address(0));
        
        vm.stopPrank();
    }

    function testRemoveFinishedAuctionOnlyOwner() public {
        vm.startPrank(seller);
        nft.approve(address(factory), tokenId);
        
        factory.createAuction(
            address(nft), 
            tokenId, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        vm.stopPrank();
        
        // 非所有者无法移除
        vm.startPrank(seller);
        vm.expectRevert();
        factory.removeFinishedAuction(address(nft), tokenId);
        vm.stopPrank();
    }

    function testRemoveFinishedAuctionNotExists() public {
        vm.startPrank(owner);
        vm.expectRevert("No auction exists for this NFT");
        factory.removeFinishedAuction(address(nft), tokenId);
        vm.stopPrank();
    }

    // ============ 边界情况测试 ============
    function testMultipleAuctions() public {
        // 创建多个NFT
        vm.startPrank(owner);
        nft.mint(seller);
        nft.mint(seller);
        vm.stopPrank();
        
        vm.startPrank(seller);
        nft.approve(address(factory), 0);
        nft.approve(address(factory), 1);
        nft.approve(address(factory), 2);
        
        factory.createAuction(
            address(nft), 
            0, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector
        );
        factory.createAuction(
            address(nft), 
            1, 
            startingPrice * 2, 
            duration, 
            address(token),
            sourceChainSelector
        );
        factory.createAuction(
            address(nft), 
            2, 
            startingPrice * 3, 
            duration, 
            address(0),
            sourceChainSelector
        );
        
        assertEq(factory.getAuctionCount(), 3);
        
        address[] memory auctions = factory.getAuctions();
        assertEq(auctions.length, 3);
        
        assertEq(factory.getAuction(0), auctions[0]);
        assertEq(factory.getAuction(1), auctions[1]);
        assertEq(factory.getAuction(2), auctions[2]);
        
        assertEq(factory.getAuctionByNFT(address(nft), 0), auctions[0]);
        assertEq(factory.getAuctionByNFT(address(nft), 1), auctions[1]);
        assertEq(factory.getAuctionByNFT(address(nft), 2), auctions[2]);
        
        assertTrue(factory.hasActiveAuction(address(nft), 0));
        assertTrue(factory.hasActiveAuction(address(nft), 1));
        assertTrue(factory.hasActiveAuction(address(nft), 2));
        
        vm.stopPrank();
    }

    function testDifferentChainSelectors() public {
        uint64 polygonChainSelector = 12532609583862916517;
        uint64 avalancheChainSelector = 14767482510784806043;
        
        vm.startPrank(owner);
        nft.mint(seller);
        nft.mint(seller);
        vm.stopPrank();
        
        vm.startPrank(seller);
        nft.approve(address(factory), 0);
        nft.approve(address(factory), 1);
        nft.approve(address(factory), 2);
        
        // 使用不同的链选择器创建拍卖
        factory.createAuction(
            address(nft), 
            0, 
            startingPrice, 
            duration, 
            address(0),
            sourceChainSelector // Ethereum Sepolia
        );
        factory.createAuction(
            address(nft), 
            1, 
            startingPrice, 
            duration, 
            address(0),
            polygonChainSelector // Polygon Mumbai
        );
        factory.createAuction(
            address(nft), 
            2, 
            startingPrice, 
            duration, 
            address(0),
            avalancheChainSelector // Avalanche Fuji
        );
        
        assertEq(factory.getAuctionCount(), 3);
        
        vm.stopPrank();
    }
}
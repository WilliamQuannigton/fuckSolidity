// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "forge-std/Test.sol";
import "../src/task3/NftAuction.sol";
import "./MockNFT.sol";
import "./MockERC20.sol";
import "./MockPriceFeed.sol";

contract NftAuctionTest is Test {
    NftAuction public auction;
    MockNFT public nft;
    MockERC20 public token;
    MockPriceFeed public priceFeed;
    
    address public owner = address(1);
    address public seller = address(2);
    address public bidder1 = address(3);
    address public bidder2 = address(4);
    address public feeCollector = address(5);
    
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
        address tokenAddress
    );
    
    event BidPlaced(
        uint256 indexed auctionId, 
        address indexed bidder, 
        address indexed tokenAddress, 
        uint256 amount
    );
    
    event AuctionEnded(
        uint256 indexed auctionId, 
        address indexed winner, 
        address indexed tokenAddress, 
        uint256 amount,
        uint256 fee
    );

    event FeeTierAdded(uint256 minAmount, uint256 maxAmount, uint256 feePercentage);
    event FeeTierUpdated(uint256 tierIndex, uint256 minAmount, uint256 maxAmount, uint256 feePercentage);
    event FeeTierRemoved(uint256 tierIndex);
    event FeeCollectorUpdated(address indexed oldCollector, address indexed newCollector);
    
    // CCIP事件
    event CrossChainBidPlaced(uint256 indexed auctionId, address indexed bidder, uint256 amount, uint64 sourceChainSelector, string sourceChainName, uint256 timestamp, address bidTokenAddress);
    event MessageSent(
        bytes32 indexed messageId,
        uint64 indexed destinationChainSelector,
        address receiver,
        uint256 auctionId,
        address bidder,
        uint256 amount,
        uint256 fees
    );
    event MessageReceived(
        bytes32 indexed messageId,
        uint64 indexed sourceChainSelector,
        address sender,
        uint256 auctionId,
        address bidder,
        uint256 amount
    );

    function setUp() public {
        vm.startPrank(owner);
        
        // 部署合约
        auction = new NftAuction(ccipRouter, linkToken);
        nft = new MockNFT();
        token = new MockERC20("MockToken", "MTK");
        priceFeed = new MockPriceFeed(100000000, 8); // $1.00 with 8 decimals
        
        // 设置价格预言机
        auction.setPriceFeed(address(token), address(priceFeed));
        
        // 设置ETH的价格预言机 (address(0) 代表ETH)
        auction.setPriceFeed(address(0), address(priceFeed));
        
        // 设置手续费收集者
        auction.setFeeCollector(feeCollector);
        
        // 铸造NFT给卖家
        nft.mint(seller);
        
        // 铸造代币给竞拍者
        token.mint(bidder1, 10000);
        token.mint(bidder2, 10000);
        
        vm.stopPrank();
    }

    // ============ 构造函数测试 ============
    function testConstructor() public {
        NftAuction newAuction = new NftAuction(ccipRouter, linkToken);
        assertEq(newAuction.owner(), address(this));
        assertEq(newAuction.getFeeTierCount(), 4); // 默认4个等级
        assertEq(newAuction.getRouter(), ccipRouter);
    }

    // ============ 手续费等级测试 ============
    function testInitialFeeTiers() public view {
        assertEq(auction.getFeeTierCount(), 4);
        
        (uint256 min1, uint256 max1, uint256 fee1) = auction.getFeeTier(0);
        assertEq(min1, 0);
        assertEq(max1, 1000);
        assertEq(fee1, 500); // 5%
        
        (uint256 min2, uint256 max2, uint256 fee2) = auction.getFeeTier(1);
        assertEq(min2, 1001);
        assertEq(max2, 10000);
        assertEq(fee2, 300); // 3%
        
        (uint256 min3, uint256 max3, uint256 fee3) = auction.getFeeTier(2);
        assertEq(min3, 10001);
        assertEq(max3, 100000);
        assertEq(fee3, 200); // 2%
        
        (uint256 min4, uint256 max4, uint256 fee4) = auction.getFeeTier(3);
        assertEq(min4, 100001);
        assertEq(max4, type(uint256).max);
        assertEq(fee4, 100); // 1%
    }

    function testAddFeeTier() public {
        vm.startPrank(owner);
        
        vm.expectEmit();
        emit FeeTierAdded(200000, 500000, 75);
        
        auction.addFeeTier(200000, 500000, 75);
        
        assertEq(auction.getFeeTierCount(), 5);
        
        (uint256 min, uint256 max, uint256 fee) = auction.getFeeTier(4);
        assertEq(min, 200000);
        assertEq(max, 500000);
        assertEq(fee, 75);
        
        vm.stopPrank();
    }

    function testAddFeeTierOnlyOwner() public {
        vm.startPrank(seller);
        vm.expectRevert();
        auction.addFeeTier(200000, 500000, 75);
        vm.stopPrank();
    }

    function testAddFeeTierInvalidRange() public {
        vm.startPrank(owner);
        vm.expectRevert("Invalid amount range");
        auction.addFeeTier(500000, 200000, 75); // min > max
        vm.stopPrank();
    }

    function testAddFeeTierInvalidFeePercentage() public {
        vm.startPrank(owner);
        
        vm.expectRevert("Invalid fee percentage");
        auction.addFeeTier(200000, 500000, 25); // < 0.5%
        
        vm.expectRevert("Invalid fee percentage");
        auction.addFeeTier(200000, 500000, 600); // > 5%
        
        vm.stopPrank();
    }

    function testUpdateFeeTier() public {
        vm.startPrank(owner);
        
        vm.expectEmit();
        emit FeeTierUpdated(0, 0, 2000, 400);
        
        auction.updateFeeTier(0, 0, 2000, 400);
        
        (uint256 min, uint256 max, uint256 fee) = auction.getFeeTier(0);
        assertEq(min, 0);
        assertEq(max, 2000);
        assertEq(fee, 400);
        
        vm.stopPrank();
    }

    function testUpdateFeeTierOnlyOwner() public {
        vm.startPrank(seller);
        vm.expectRevert();
        auction.updateFeeTier(0, 0, 2000, 400);
        vm.stopPrank();
    }

    function testUpdateFeeTierInvalidIndex() public {
        vm.startPrank(owner);
        vm.expectRevert("Invalid tier index");
        auction.updateFeeTier(10, 0, 2000, 400);
        vm.stopPrank();
    }

    function testRemoveFeeTier() public {
        vm.startPrank(owner);
        
        // 先添加一个等级，确保有足够的等级可以删除
        auction.addFeeTier(200000, 500000, 75);
        assertEq(auction.getFeeTierCount(), 5);
        
        vm.expectEmit();
        emit FeeTierRemoved(4);
        
        auction.removeFeeTier(4);
        
        assertEq(auction.getFeeTierCount(), 4);
        
        vm.stopPrank();
    }

    function testRemoveFeeTierOnlyOwner() public {
        vm.startPrank(seller);
        vm.expectRevert();
        auction.removeFeeTier(0);
        vm.stopPrank();
    }

    function testRemoveFeeTierCannotRemoveLast() public {
        vm.startPrank(owner);
        
        // 移除到只剩一个等级
        auction.removeFeeTier(3);
        auction.removeFeeTier(2);
        auction.removeFeeTier(1);
        
        // 不能移除最后一个等级
        vm.expectRevert("Cannot remove last tier");
        auction.removeFeeTier(0);
        
        vm.stopPrank();
    }

    function testCalculateFee() public view {
        assertEq(auction.calculateFee(500), 25); // 500 * 5% = 25
        assertEq(auction.calculateFee(5000), 150); // 5000 * 3% = 150
        assertEq(auction.calculateFee(50000), 1000); // 50000 * 2% = 1000
        assertEq(auction.calculateFee(500000), 5000); // 500000 * 1% = 5000
    }

    function testSetFeeCollector() public {
        vm.startPrank(owner);
        
        address newCollector = address(0x999);
        
        vm.expectEmit(true, true, false, false);
        emit FeeCollectorUpdated(feeCollector, newCollector);
        
        auction.setFeeCollector(newCollector);
        
        vm.stopPrank();
    }

    function testSetFeeCollectorOnlyOwner() public {
        vm.startPrank(seller);
        vm.expectRevert();
        auction.setFeeCollector(address(0x999));
        vm.stopPrank();
    }

    function testSetFeeCollectorInvalidAddress() public {
        vm.startPrank(owner);
        vm.expectRevert("Invalid fee collector");
        auction.setFeeCollector(address(0));
        vm.stopPrank();
    }

    // ============ 拍卖创建测试 ============
    function testCreateAuction() public {
        vm.startPrank(seller);
        
        // 授权NFT转移给拍卖合约
        nft.approve(address(auction), tokenId);
        
        vm.expectEmit(true, true, true, false);
        emit AuctionCreated(0, seller, address(nft), tokenId, startingPrice, duration, address(0));
        
        // seller调用createAuction，msg.sender = seller
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        
        // 验证拍卖信息
        (
            address auctionSeller,
            uint256 auctionStartingPrice,
            uint256 auctionStartTime,
            uint256 auctionEndTime,
            uint256 auctionHighestBid,
            address auctionHighestBidder,
            bool auctionEnded,
            uint256 auctionDuration,
            address auctionNftContract,
            uint256 auctionTokenId,
            address auctionTokenAddress
        ) = auction.getAuction(0);
        
        // seller应该是msg.sender（即seller地址）
        assertEq(auctionSeller, seller);
        assertEq(auctionStartingPrice, startingPrice);
        assertEq(auctionStartTime, block.timestamp);
        assertEq(auctionEndTime, block.timestamp + duration);
        assertEq(auctionHighestBid, 0);
        assertEq(auctionHighestBidder, address(0));
        assertFalse(auctionEnded);
        assertEq(auctionDuration, duration);
        assertEq(auctionNftContract, address(nft));
        assertEq(auctionTokenId, tokenId);
        assertEq(auctionTokenAddress, address(0));
        
        // 验证NFT已经转移到拍卖合约
        assertEq(nft.ownerOf(tokenId), address(auction));
        
        vm.stopPrank();
    }

    function testCreateAuctionInvalidPrice() public {
        vm.startPrank(address(auction));
        vm.expectRevert("Starting price must be greater than 0");
        auction.createAuction(address(nft), tokenId, 0, duration, address(0), sourceChainSelector);
        vm.stopPrank();
    }

    function testCreateAuctionInvalidDuration() public {
        vm.startPrank(address(auction));
        vm.expectRevert("Duration must be greater than 10 minutes");
        auction.createAuction(address(nft), tokenId, startingPrice, 5 minutes, address(0), sourceChainSelector);
        vm.stopPrank();
    }

    // ============ 出价测试 ============
    function testPlaceBidETH() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.transferFrom(seller, address(auction), tokenId);
        vm.stopPrank();
        
        vm.startPrank(address(auction));
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        vm.stopPrank();
        
        // 出价
        vm.startPrank(bidder1);
        vm.deal(bidder1, 2 ether);
        
        vm.expectEmit(true, true, true, false);
        emit BidPlaced(0, bidder1, address(0), 1500);
        
        auction.placeBid{value: 1500}(0, address(0), 1500);
        
        // 验证出价信息
        (, , , , uint256 highestBid, address highestBidder, , , , , ) = auction.getAuction(0);
        assertEq(highestBid, 1500);
        assertEq(highestBidder, bidder1);
        
        vm.stopPrank();
    }

    function testPlaceBidToken() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.transferFrom(seller, address(auction), tokenId);
        vm.stopPrank();
        
        vm.startPrank(address(auction));
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(token), sourceChainSelector);
        vm.stopPrank();
        
        // 出价
        vm.startPrank(bidder1);
        token.approve(address(auction), 1500);
        
        vm.expectEmit(true, true, true, false);
        emit BidPlaced(0, bidder1, address(token), 1500);
        
        auction.placeBid(0, address(token), 1500);
        
        // 验证出价信息
        (, , , , uint256 highestBid, address highestBidder, , , , , ) = auction.getAuction(0);
        assertEq(highestBid, 1500);
        assertEq(highestBidder, bidder1);
        
        vm.stopPrank();
    }

    function testPlaceBidTooLow() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        vm.stopPrank();
        
        // 出价过低
        vm.startPrank(bidder1);
        vm.deal(bidder1, 1 ether);
        
        vm.expectRevert("Bid is too low");
        auction.placeBid{value: 500}(0, address(0), 500);
        
        vm.stopPrank();
    }

    function testPlaceBidRefundPrevious() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        vm.stopPrank();
        
        // 第一次出价
        vm.startPrank(bidder1);
        vm.deal(bidder1, 2 ether);
        auction.placeBid{value: 1200}(0, address(0), 1200);
        uint256 bidder1BalanceAfterBid = bidder1.balance;
        vm.stopPrank();
        
        // 第二次出价
        vm.startPrank(bidder2);
        vm.deal(bidder2, 2 ether);
        auction.placeBid{value: 1500}(0, address(0), 1500);
        vm.stopPrank();
        
        // 验证第一个出价者收到退款
        assertEq(bidder1.balance, bidder1BalanceAfterBid + 1200);
        
        // 验证当前最高出价
        (, , , , uint256 highestBid, address highestBidder, , , , , ) = auction.getAuction(0);
        assertEq(highestBid, 1500);
        assertEq(highestBidder, bidder2);
    }

    // ============ 拍卖结束测试 ============
    function testWithdrawBid() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        vm.stopPrank();
        
        // 出价
        vm.startPrank(bidder1);
        vm.deal(bidder1, 2 ether);
        auction.placeBid{value: 1500}(0, address(0), 1500);
        vm.stopPrank();
        
        // 等待拍卖结束
        vm.warp(block.timestamp + duration + 1);
        
        // 提取出价
        uint256 feeCollectorBalanceBefore = feeCollector.balance;
        uint256 sellerBalanceBefore = seller.balance;
        
        vm.startPrank(owner);
        
        vm.expectEmit(true, true, true, false);
        emit AuctionEnded(0, bidder1, address(0), 1500, 45); // 3% of 1500 = 45
        
        auction.withdrawBid(0);
        
        vm.stopPrank();
        
        // 验证NFT转移给获胜者
        assertEq(nft.ownerOf(tokenId), bidder1);
        
        // 验证手续费收取
        assertEq(feeCollector.balance, feeCollectorBalanceBefore + 45);
        
        // 验证卖家收到剩余金额
        assertEq(seller.balance, sellerBalanceBefore + 1455); // 1500 - 45 = 1455
        
        // 验证拍卖状态
        (, , , , , , bool ended, , , , ) = auction.getAuction(0);
        assertTrue(ended);
    }

    function testSellerWithdrawNFT() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);

        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);

        assertEq(nft.ownerOf(tokenId), address(auction));
        
        // 等待拍卖结束但没有出价
        vm.warp(block.timestamp + duration + 1);
        vm.expectEmit(true, true, true, false);
        emit AuctionEnded(0, address(0), address(0), 0, 0);
        
        auction.sellerWithdrawNFT(0);
        
        vm.stopPrank();
        
        // 验证NFT归还给卖家
        assertEq(nft.ownerOf(tokenId), seller);
        
        // 验证拍卖状态
        (, , , , , , bool ended, , , , ) = auction.getAuction(0);
        assertTrue(ended);
    }

    function testSellerWithdrawNFTOnlySeller() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        vm.stopPrank();
        
        // 等待拍卖结束但没有出价
        vm.warp(block.timestamp + duration + 1);
        
        // 非卖家无法取回NFT
        vm.startPrank(bidder1);
        vm.expectRevert("Only seller can withdraw");
        auction.sellerWithdrawNFT(0);
        vm.stopPrank();
    }

    function testSellerWithdrawNFTHasBids() public {
        // 创建拍卖
        vm.startPrank(seller);
        nft.approve(address(auction), tokenId);
        auction.createAuction(address(nft), tokenId, startingPrice, duration, address(0), sourceChainSelector);
        vm.stopPrank();
        
        // 出价
        vm.startPrank(bidder1);
        vm.deal(bidder1, 2 ether);
        auction.placeBid{value: 1500}(0, address(0), 1500);
        vm.stopPrank();
        
        // 等待拍卖结束
        vm.warp(block.timestamp + duration + 1);
        
        // 有出价时卖家无法取回NFT
        vm.startPrank(seller);
        vm.expectRevert("Auction has bids");
        auction.sellerWithdrawNFT(0);
        vm.stopPrank();
    }

    // ============ CCIP管理测试 ============
    function testAllowlistDestinationChain() public {
        uint64 newChainSelector = 99999999999999999;
        
        vm.startPrank(owner);
        auction.allowlistDestinationChain(newChainSelector, true);
        vm.stopPrank();
        
    }

    function testAllowlistSourceChain() public {
        uint64 newChainSelector = 99999999999999999;
        
        vm.startPrank(owner);
        auction.allowlistSourceChain(newChainSelector, true);
        vm.stopPrank();
        
        // 这里我们无法直接验证映射值，但可以通过后续操作验证
    }

    function testSetChainName() public {
        uint64 newChainSelector = 99999999999999999;
        string memory chainName = "Test Chain";
        
        vm.startPrank(owner);
        auction.setChainName(newChainSelector, chainName);
        vm.stopPrank();
        
        // 这里我们无法直接验证映射值，但可以通过后续操作验证
    }

    // ============ 价格预言机测试 ============
    function testSetPriceFeed() public {
        address newToken = address(0x123);
        
        // 创建一个新的MockPriceFeed实例
        MockPriceFeed newPriceFeed = new MockPriceFeed(200000000, 8); // $2.00 with 8 decimals
        
        vm.startPrank(owner);
        auction.setPriceFeed(newToken, address(newPriceFeed));
        vm.stopPrank();
        
        // 测试获取新设置的价格
        int256 price = auction.getLatestPrice(newToken);
        assertEq(price, 200000000); // 新priceFeed返回的价格
    }

    function testSetPriceFeedOnlyOwner() public {
        // 创建一个新的MockPriceFeed实例用于测试
        MockPriceFeed newPriceFeed = new MockPriceFeed(200000000, 8);
        
        vm.startPrank(seller);
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("OwnableUnauthorizedAccount(address)")), seller));
        auction.setPriceFeed(address(0x123), address(newPriceFeed));
        vm.stopPrank();
    }

    function testGetLatestPrice() public view {
        int256 price = auction.getLatestPrice(address(token));
        assertEq(price, 100000000); // $1.00 with 8 decimals
    }

    // ============ 权限管理测试 ============
    function testWithdrawOnlyOwner() public {
        vm.deal(address(auction), 1 ether);
        
        vm.startPrank(seller);
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("OwnableUnauthorizedAccount(address)")), seller));
        auction.withdraw(seller);
        vm.stopPrank();
    }

    function testWithdrawTokenOnlyOwner() public {
        vm.startPrank(seller);
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("OwnableUnauthorizedAccount(address)")), seller));
        auction.withdrawToken(seller, address(token));
        vm.stopPrank();
    }

    function testAuthorizeFactoryTransferOnlyOwner() public {
        vm.startPrank(seller);
        vm.expectRevert(abi.encodeWithSelector(bytes4(keccak256("OwnableUnauthorizedAccount(address)")), seller));
        auction.authorizeFactoryTransfer(address(0x123), address(nft), tokenId);
        vm.stopPrank();
    }
}
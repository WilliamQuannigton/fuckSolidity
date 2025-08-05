// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import "./NftAuction.sol";
import "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";

/**
 * @title NftAuctionFactory
 * @dev 简化的拍卖工厂合约，只负责创建和管理拍卖合约
 */
contract NftAuctionFactory is UUPSUpgradeable, Ownable {
    address[] public auctions;
    mapping(uint256 => address) public auctionMap;
    mapping(address => mapping(uint256 => address)) public nftToAuction; // nftContract => tokenId => auctionAddress
    
    // CCIP配置 - 用于创建拍卖合约
    address public immutable ccipRouter;
    address public immutable linkToken;
    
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

    constructor(
        address initialOwner, 
        address _ccipRouter, 
        address _linkToken
    ) Ownable(initialOwner) {
        ccipRouter = _ccipRouter;
        linkToken = _linkToken;
    }

    /**
     * @dev 创建拍卖
     * @param _nftContract NFT合约地址
     * @param _tokenId NFT tokenId
     * @param _startingPrice 起始价格
     * @param _duration 拍卖持续时间
     * @param _tokenAddress 出价代币地址（address(0)为ETH）
     * @param _sourceChainSelector 源链选择器
     */
    function createAuction(
        address _nftContract, 
        uint256 _tokenId, 
        uint256 _startingPrice, 
        uint256 _duration, 
        address _tokenAddress,
        uint64 _sourceChainSelector
    ) external {
        require(_nftContract != address(0), "Invalid NFT contract");
        require(_startingPrice > 0, "Starting price must be greater than 0");
        require(_duration > 10 minutes, "Duration must be greater than 10 minutes");
        
        // 检查NFT是否已经存在拍卖
        require(nftToAuction[_nftContract][_tokenId] == address(0), "NFT already has an auction");
        
        // 检查用户是否拥有该NFT
        IERC721 nftContract = IERC721(_nftContract);
        require(nftContract.ownerOf(_tokenId) == msg.sender, "Not the owner of NFT");
        
        // 创建拍卖合约
        NftAuction auction = new NftAuction(ccipRouter, linkToken);
        address auctionAddress = address(auction);
        
        // 转移NFT到拍卖合约
        nftContract.transferFrom(msg.sender, auctionAddress, _tokenId);
        
        // 创建拍卖
        auction.createAuction(
            _nftContract, 
            _tokenId, 
            _startingPrice, 
            _duration, 
            _tokenAddress, 
            _sourceChainSelector
        );
        
        // 记录拍卖信息
        auctions.push(auctionAddress);
        uint256 auctionId = auctions.length - 1;
        auctionMap[auctionId] = auctionAddress;
        nftToAuction[_nftContract][_tokenId] = auctionAddress;
        
        emit AuctionCreated(
            auctionId, 
            msg.sender, 
            _nftContract, 
            _tokenId, 
            _startingPrice, 
            _duration, 
            _tokenAddress,
            auctionAddress
        );
    }

    // ============ 查询功能 ============

    /**
     * @dev 获取所有拍卖合约地址
     */
    function getAuctions() external view returns (address[] memory) {
        return auctions;
    }

    /**
     * @dev 根据拍卖ID获取拍卖地址
     */
    function getAuction(uint256 _auctionId) external view returns (address) {
        require(_auctionId < auctions.length, "Auction does not exist");
        return auctionMap[_auctionId];
    }

    /**
     * @dev 根据NFT合约和tokenId获取拍卖地址
     */
    function getAuctionByNFT(address _nftContract, uint256 _tokenId) external view returns (address) {
        return nftToAuction[_nftContract][_tokenId];
    }

    /**
     * @dev 获取拍卖总数
     */
    function getAuctionCount() external view returns (uint256) {
        return auctions.length;
    }

    /**
     * @dev 检查NFT是否有活跃的拍卖
     */
    function hasActiveAuction(address _nftContract, uint256 _tokenId) external view returns (bool) {
        return nftToAuction[_nftContract][_tokenId] != address(0);
    }

    // ============ 管理功能 ============

    /**
     * @dev 移除已结束的拍卖记录（仅合约所有者）
     * @param _nftContract NFT合约地址
     * @param _tokenId NFT tokenId
     */
    function removeFinishedAuction(address _nftContract, uint256 _tokenId) external onlyOwner {
        address auctionAddress = nftToAuction[_nftContract][_tokenId];
        require(auctionAddress != address(0), "No auction exists for this NFT");
        
        // 清除映射记录（简化逻辑，由管理员判断是否应该移除）
        delete nftToAuction[_nftContract][_tokenId];
    }

    /**
     * @dev 升级合约实现
     */
    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}
}